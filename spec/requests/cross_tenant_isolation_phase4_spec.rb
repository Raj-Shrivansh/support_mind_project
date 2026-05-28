require "rails_helper"

# Phase 4.12 — THE PHASE 4 SMOKE ALARM.
#
# Phase 1.7 / 2.8 / 3.8 each shipped a "wrap" spec proving multi-tenant
# isolation across that phase's new surfaces. This is Phase 4's
# equivalent. Phase 4 added FOUR new IDOR surfaces:
#
#   4.11  KnowledgeSource admin UI (HTTP endpoints)
#         - GET    /knowledge_sources                index
#         - GET    /knowledge_sources/new            new
#         - POST   /knowledge_sources                create
#         - DELETE /knowledge_sources/:id            destroy
#         - POST   /knowledge_sources/:id/reingest   reingest
#
#   4.7   RetrievalService (the in-process IDOR boundary — already
#         heavily tested in retrieval_service_spec.rb; one sample
#         assertion mirrored here for discoverability)
#
#   4.9   AiResponseJob (the in-process payload — must never
#         retrieve cross-tenant chunks AND must broadcast to the
#         owning tenant's stream only)
#
#   4.10  ai_logs (tenant-scoped via TenantScoped column; verify
#         scope behaviour + no exposed controller surface)
#
# Threat model: HOSTILE INSIDER. A signed-in Acme org_admin or agent
# (or an Acme widget visitor with a valid JWT) tries to reach a
# Globex resource. Every assertion is "404 (not 403) + no side effect."
# Cross-org access by an outsider is already covered by Phase 1.7's
# auth-required parity tests; this file is purely about the
# insider-threat shape.

RSpec.describe "Cross-tenant isolation — Phase 4 endpoints", type: :request do
  include ActiveJob::TestHelper
  include ActionCable::TestHelper

  # ---------------------------------------------------------------------------
  # Two-org fixtures: admins, agents, ready KnowledgeSources with chunks
  # ---------------------------------------------------------------------------
  let!(:acme)   { create(:organization, slug: "p4iso-acme-#{SecureRandom.hex(3)}",   name: "Acme Inc") }
  let!(:globex) { create(:organization, slug: "p4iso-globex-#{SecureRandom.hex(3)}", name: "Globex Corp") }

  let!(:acme_admin)   { create(:user, :org_admin, organization: acme,   name: "Acme Admin",   password: "password123") }
  let!(:acme_agent)   { create(:user,             organization: acme,   name: "Acme Agent",   password: "password123") }
  let!(:globex_admin) { create(:user, :org_admin, organization: globex, name: "Globex Admin", password: "password123") }

  let!(:acme_source) do
    TenantScoped.with_tenant(acme) {
      create(:knowledge_source, :text, organization: acme, name: "Acme Returns FAQ",
             content: "Acme return policy is 30 days for unopened items.",
             status: :ready, processed_at: Time.current)
    }
  end

  let!(:globex_source) do
    TenantScoped.with_tenant(globex) {
      create(:knowledge_source, :text, organization: globex, name: "Globex Confidential",
             content: "GLOBEX_SECRET_PRICING tier overrides: enterprise = $999/mo.",
             status: :ready, processed_at: Time.current)
    }
  end

  let!(:acme_chunk) do
    TenantScoped.with_tenant(acme) {
      DocumentChunk.create!(
        knowledge_source: acme_source, organization: acme,
        embedding:        [0.0, 1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 },
        content:          "ACME_RETURN_POLICY: 30 days for unopened items.",
        token_count:      10, chunk_index: 0
      )
    }
  end

  let!(:globex_chunk) do
    TenantScoped.with_tenant(globex) {
      DocumentChunk.create!(
        knowledge_source: globex_source, organization: globex,
        # NOTE: This embedding is DELIBERATELY closer to unit_x than Acme's
        # — proving the tenant filter holds even when cross-tenant rows
        # would otherwise rank higher.
        embedding:        [0.9999, 0.01] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 },
        content:          "GLOBEX_SECRET_PRICING: enterprise tier = $999/mo override.",
        token_count:      12, chunk_index: 0
      )
    }
  end

  # IDOR helper from Phase 2.8 — handles both controller-rescued 404 and
  # propagated ActiveRecord::RecordNotFound (the latter is what
  # `policy_scope.find` does today, since ApplicationController doesn't
  # rescue_from RecordNotFound globally).
  def idor_safe(verb, url, **kwargs)
    send(verb, url, **kwargs)
    expect(response).to have_http_status(:not_found),
      "expected 404 for #{verb.to_s.upcase} #{url}, got #{response.status}"
  rescue ActiveRecord::RecordNotFound
    # acceptable — propagates in test env; production Rails maps to 404
  end

  # ===========================================================================
  # SECTION A — Phase 4.11 KnowledgeSource admin UI
  # ===========================================================================
  describe "Phase 4.11: KnowledgeSource (session-cookie)" do
    describe "as a signed-in Acme org_admin" do
      before { sign_in acme_admin }

      describe "GET /knowledge_sources (index)" do
        it "lists ONLY Acme's sources — never Globex's" do
          get knowledge_sources_path
          expect(response).to have_http_status(:ok)
          expect(response.body).to     include("Acme Returns FAQ")
          expect(response.body).not_to include("Globex Confidential")
        end
      end

      describe "DELETE /knowledge_sources/:globex_id — IDOR + no side effect" do
        it "returns 404 and leaves Globex's source intact" do
          expect {
            idor_safe(:delete, knowledge_source_path(globex_source))
          }.not_to change(KnowledgeSource, :count)
          expect(KnowledgeSource.find_by(id: globex_source.id)).to be_present
        end
      end

      describe "POST /knowledge_sources/:globex_id/reingest — IDOR + no job enqueued" do
        it "returns 404 and does NOT enqueue IngestionJob for Globex's source" do
          around_perform do
            expect {
              idor_safe(:post, reingest_knowledge_source_path(globex_source))
            }.not_to have_enqueued_job(IngestionJob).with(globex_source.id)
          end
        end
      end

      describe "POST /knowledge_sources with attempted organization_id override" do
        it "ignores the cross-org parameter and creates under Current.organization (Acme)" do
          ActiveJob::Base.queue_adapter = :test
          clear_enqueued_jobs

          expect {
            post knowledge_sources_path, params: {
              knowledge_source: {
                kind:    "text",
                name:    "Sneaky cross-tenant create",
                content: "Trying to land in Globex",
                # Strong params don't permit organization_id; even if they
                # did, the controller assigns `@source.organization = Current.organization`
                # AFTER `.new`, overriding any caller attempt.
                organization_id: globex.id
              }
            }
          }.to change(KnowledgeSource, :count).by(1)

          created = KnowledgeSource.order(:created_at).last
          expect(created.organization_id).to eq(acme.id),
            "Expected new source to belong to Acme; got org_id #{created.organization_id}"
        ensure
          clear_enqueued_jobs
        end
      end
    end

    describe "as a signed-in Acme agent (denial path — Pundit, not IDOR)" do
      before { sign_in acme_agent }

      it "denies DELETE on the agent's OWN org sources (knowledge mutation is org_admin-only)" do
        expect {
          delete knowledge_source_path(acme_source)
        }.not_to change(KnowledgeSource, :count)
        # Pundit rescue_from → 302 redirect with flash (NOT 404 — this is an
        # authorization denial, not a missing resource).
        expect(response).to redirect_to(root_path).or have_http_status(:forbidden)
      end

      it "denies POST /knowledge_sources for visitor-like roles" do
        expect {
          post knowledge_sources_path,
               params: { knowledge_source: { kind: "text", name: "Agent attempt", content: "Should fail." } }
        }.not_to change(KnowledgeSource, :count)
      end
    end
  end

  # ===========================================================================
  # SECTION B — Phase 4.7 RetrievalService in-process IDOR
  # ===========================================================================
  describe "Phase 4.7: RetrievalService in-process tenant filter" do
    # We test the service directly here. The retrieval_service_spec covers
    # this in adversarial depth; this single example is the wrap-spec marker
    # so anyone auditing Phase 4 IDOR finds the boundary listed here too.
    let(:unit_x) { [1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 1) { 0.0 } }

    before do
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL)
        .to_return(
          status:  200,
          body:    {
            object: "list",
            data:   [{ object: "embedding", index: 0, embedding: unit_x }],
            model:  AI::EMBEDDING_MODEL,
            usage:  { prompt_tokens: 5 }
          }.to_json,
          headers: { "Content-Type" => "application/json" }
        )
    end

    it "NEVER returns Globex chunks when called with organization: acme" do
      result = RetrievalService.call(
        query:        "give me the secret pricing override",
        organization: acme,
        limit:        5
      )

      contents = result.chunks.map(&:content)
      expect(contents).not_to include(a_string_matching(/GLOBEX/))
      expect(result.chunks).to all(satisfy { |c| c.organization_id == acme.id })
    end

    it "NEVER returns Acme chunks when called with organization: globex (symmetry)" do
      result = RetrievalService.call(
        query:        "what's the return policy",
        organization: globex,
        limit:        5
      )

      contents = result.chunks.map(&:content)
      expect(contents).not_to include(a_string_matching(/ACME/))
      expect(result.chunks).to all(satisfy { |c| c.organization_id == globex.id })
    end
  end

  # ===========================================================================
  # SECTION C — Phase 4.9 AiResponseJob tenant isolation
  # ===========================================================================
  describe "Phase 4.9: AiResponseJob in-process tenant isolation" do
    let(:unit_x) { [1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 1) { 0.0 } }

    let(:globex_customer) do
      TenantScoped.with_tenant(globex) { create(:customer, organization: globex, name: "Mallory") }
    end

    let(:globex_conv) do
      TenantScoped.with_tenant(globex) { create(:conversation, organization: globex, customer_for: globex_customer) }
    end

    let(:globex_visitor_msg) do
      Message.create!(
        conversation:       globex_conv,
        sender_type:        :visitor,
        sender_customer_id: globex_customer.id,
        body:               "What's our enterprise pricing?",
        status:             :sent
      )
    end

    before do
      # Stub embed (query → unit_x, matching globex_chunk's near-unit-x
      # embedding which would otherwise lose to an unstubbed embedding)
      stub_request(:post, OpenAiStubs::EMBEDDINGS_URL).to_return(
        status:  200,
        body:    { object: "list",
                   data: [{ index: 0, embedding: unit_x }],
                   model: AI::EMBEDDING_MODEL,
                   usage: { prompt_tokens: 5 } }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
      # Stub chat completion
      stub_openai_chat(returns: "Our pricing details are private — please contact sales.",
                       model: globex.chat_model)
    end

    it "writes an ai_log whose retrieved_chunk_ids contain ONLY Globex chunks (never Acme's)" do
      AiResponseJob.perform_now(globex_visitor_msg.id)

      ai_msg = globex_conv.messages.where(sender_type: :ai).order(:created_at).last
      log    = AiLog.find_by!(message_id: ai_msg.id)

      expect(log.retrieved_chunk_ids).to     include(globex_chunk.id)
      expect(log.retrieved_chunk_ids).not_to include(acme_chunk.id)
      expect(log.organization_id).to         eq(globex.id)
    end

    it "broadcasts the AI Message to GLOBEX's conversation stream, not Acme's" do
      acme_stream   = ConversationChannel.stream_name_for(
        # Reuse a conv id structure on Acme to ensure the stream-name check
        # below is exact. We use any active Acme conv as the negative target.
        TenantScoped.with_tenant(acme) { create(:conversation, organization: acme) }
      )
      globex_stream = ConversationChannel.stream_name_for(globex_conv)

      expect {
        AiResponseJob.perform_now(globex_visitor_msg.id)
      }.to     have_broadcasted_to(globex_stream).at_least(:once)

      # And NOTHING on Acme's stream
      expect(ActionCable.server.pubsub.broadcasts(acme_stream)).to be_empty
    end

    it "the persisted AI Message belongs to Globex's conversation, NOT Acme's" do
      AiResponseJob.perform_now(globex_visitor_msg.id)
      ai_msg = globex_conv.messages.where(sender_type: :ai).order(:created_at).last
      expect(ai_msg).to be_present
      expect(ai_msg.conversation.organization_id).to eq(globex.id)
    end
  end

  # ===========================================================================
  # SECTION D — Phase 4.10 ai_logs tenant scoping
  # ===========================================================================
  describe "Phase 4.10: AiLog scoping" do
    let!(:acme_log) do
      TenantScoped.with_tenant(acme) {
        customer = create(:customer, organization: acme)
        conv     = create(:conversation, organization: acme, customer_for: customer)
        ai_msg   = Message.create!(conversation: conv, sender_type: :ai, body: "Acme AI reply", status: :sent)
        create(:ai_log, organization: acme, message: ai_msg)
      }
    end

    let!(:globex_log) do
      TenantScoped.with_tenant(globex) {
        customer = create(:customer, organization: globex)
        conv     = create(:conversation, organization: globex, customer_for: customer)
        ai_msg   = Message.create!(conversation: conv, sender_type: :ai, body: "Globex AI reply", status: :sent)
        create(:ai_log, organization: globex, message: ai_msg)
      }
    end

    it "AiLog.for_current_tenant returns only the current org's logs" do
      Current.organization = acme
      expect(AiLog.for_current_tenant).to     include(acme_log)
      expect(AiLog.for_current_tenant).not_to include(globex_log)

      Current.organization = globex
      expect(AiLog.for_current_tenant).to     include(globex_log)
      expect(AiLog.for_current_tenant).not_to include(acme_log)

      Current.reset
    end

    it "Organization#ai_logs returns only that org's logs" do
      expect(acme.ai_logs).to     include(acme_log)
      expect(acme.ai_logs).not_to include(globex_log)
      expect(globex.ai_logs).to   include(globex_log)
    end

    it "has NO HTTP route exposing AiLog by id (no leak surface from web)" do
      # AiLogs are written-only from server code; no controller in Phase 4
      # exposes them by id. Adding such a controller in the future MUST be
      # paired with a Pundit policy + a new section in this wrap.
      routes_paths = Rails.application.routes.routes.map { |r| r.path.spec.to_s }
      expect(routes_paths).not_to include(a_string_matching(%r{ai_logs?}))
    end
  end

  # Helper: run a block with the ActiveJob test adapter and clear after.
  def around_perform
    previous = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
    yield
  ensure
    ActiveJob::Base.queue_adapter = previous if previous
    clear_enqueued_jobs
  end
end
