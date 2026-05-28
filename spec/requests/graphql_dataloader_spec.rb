# frozen_string_literal: true

require "rails_helper"

# Phase 6.6 — Dataloader N+1 prevention.
#
# The 6.1-6.5 specs assert "the schema returns the right data." This
# file asserts "the schema returns the right data WITHOUT issuing a
# query per row." It's an adversarial spec — the failure mode it
# catches is silent: query counts that scale linearly with row count.
# Without this spec, a future refactor that accidentally removes a
# `dataloader.with(...).load(id)` call wouldn't fail any existing
# spec; the schema would still produce correct results, just slowly.
#
# Methodology: subscribe to `sql.active_record` notifications during
# the GraphQL request, filter out internal `SCHEMA` and transaction
# pings, count what's left.
#
# Threshold strategy: assert `<= N` for small N, NOT exact equality.
# Devise's `sign_in` issues a couple of queries; Rails' schema-cache
# warm-up shifts between test runs. Pinning exact counts is brittle;
# pinning a tight upper bound is robust AND catches the regression
# (any unbatched belongs_to would push the count past the bound).

RSpec.describe "GraphQL — Dataloader N+1 prevention (Phase 6.6)", type: :request do
  let!(:acme)       { create(:organization, slug: "dload-#{SecureRandom.hex(3)}", name: "Acme", plan: :pro) }
  let!(:acme_admin) { create(:user, organization: acme, role: :org_admin, name: "Admin", email: "dload@test.dev", password: "password123") }
  let!(:agent1)     { create(:user, organization: acme, role: :agent, name: "Agent 1", email: "ag1@dload.dev", password: "password123") }
  let!(:agent2)     { create(:user, organization: acme, role: :agent, name: "Agent 2", email: "ag2@dload.dev", password: "password123") }

  # Build 10 conversations × 10 tickets × varied assignment + customers,
  # so the query graph has real fan-out to measure batching against.
  let!(:tickets) do
    TenantScoped.with_tenant(acme) do
      Array.new(10) do |i|
        customer = create(:customer, organization: acme, name: "Cust #{i}", email: "c#{i}@dl.dev")
        conv     = create(:conversation, organization: acme, customer: customer, channel: :widget)
        agent    = i.even? ? agent1 : agent2
        create(:ticket, :assigned, organization: acme, conversation: conv, subject: "Subj #{i}", agent: agent)
      end
    end
  end

  # Helper that returns the array of SQL strings issued during `&block`.
  # Filters out:
  #   * Internal SCHEMA queries (Rails introspection)
  #   * Transaction boundaries (BEGIN / COMMIT / ROLLBACK / SAVEPOINT)
  #   * Devise's session-touch UPDATE on users (counts as noise here —
  #     it's not part of the GraphQL resolution graph)
  def sql_during
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql].to_s
      next if payload[:name].to_s == "SCHEMA"
      next if sql =~ /\A(BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE)/i
      queries << sql
    end
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      yield
    end
    queries
  end

  def gql_post(query, signed_in: acme_admin)
    sign_in signed_in
    post "/graphql",
         params:  { query: query }.to_json,
         headers: { "Content-Type" => "application/json" }
    JSON.parse(response.body)
  end

  describe "tickets(first: 10) traversal" do
    let(:query) do
      <<~GQL
        {
          tickets(first: 10) {
            edges {
              node {
                id status priority
                assignedUser { id name }
                conversation { id channel customer { id name } }
              }
            }
          }
        }
      GQL
    end

    it "issues a bounded number of SELECTs regardless of row count" do
      # Warm Devise first so its session-load query doesn't land inside
      # the measured block.
      sign_in acme_admin
      get "/" rescue nil

      json = nil
      queries = sql_during do
        json = gql_post(query)
      end

      # Sanity: the response actually contains the 10 tickets with
      # nested assignedUser + conversation.customer fields.
      edges = json.dig("data", "tickets", "edges")
      expect(edges.size).to eq(10)
      first_node = edges.first["node"]
      expect(first_node.dig("assignedUser", "name")).to match(/Agent/)
      expect(first_node.dig("conversation", "customer", "name")).to match(/\ACust /)

      # Adversarial assertion:
      #   * Without batching, a 10-ticket × 3-association query would
      #     fire ~31 SELECTs (1 tickets + 10 users + 10 conversations +
      #     10 customers).
      #   * With batching, we expect ~5-8 SELECTs total (the count
      #     varies slightly by Devise auth queries and the GraphQL
      #     policy_scope sub-query).
      #
      # The bound is set at 12 — generous enough for auth noise, tight
      # enough that any un-batched belongs_to (which would add +10)
      # would blow past it.
      select_count = queries.count { |q| q =~ /\ASELECT/i }
      expect(select_count).to be <= 12,
        "expected ≤ 12 SELECTs, got #{select_count}:\n#{queries.join("\n")}"
    end
  end

  describe "the IN-list batching shape" do
    it "issues exactly one SELECT against users with multiple ids in the IN list" do
      sign_in acme_admin
      get "/" rescue nil

      query = <<~GQL
        {
          tickets(first: 10) {
            edges { node { assignedUser { name } } }
          }
        }
      GQL

      queries = sql_during { gql_post(query) }

      user_selects = queries.grep(/SELECT.+FROM "users"/i)

      # Two assertions about the SHAPE of the users query:
      #   (a) only ONE such query fires (batching collapsed the 10
      #       requests into one).
      #   (b) it's an IN-list query, not 10 separate equality lookups.
      expect(user_selects.size).to eq(1),
        "expected ONE users query, got #{user_selects.size}:\n#{user_selects.join("\n")}"
      expect(user_selects.first).to match(/IN \(/i),
        "expected an IN-list query, got equality lookup:\n#{user_selects.first}"
    end
  end

  describe "deep nesting — users { organization }" do
    it "shares the org lookup across all users (identity-map savings)" do
      sign_in acme_admin
      get "/" rescue nil

      query = <<~GQL
        {
          users { id name organization { id name } }
        }
      GQL

      queries = sql_during { gql_post(query) }
      org_selects = queries.grep(/SELECT.+FROM "organizations"/i)

      # All 3 acme users share the same organization. The dataloader's
      # `index_by(&:id)` dedupes the request — 1 organizations query,
      # not 3. (Phase 6.3's `users` resolver returns User.where(org_id),
      # the policy_scope filter; that's the only org-scoping. The
      # `organization` field on each user batches via dataloader.)
      expect(org_selects.size).to eq(1),
        "expected ONE organizations query, got #{org_selects.size}:\n#{org_selects.join("\n")}"
    end
  end
end
