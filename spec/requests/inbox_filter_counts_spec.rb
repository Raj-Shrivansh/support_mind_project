# frozen_string_literal: true

require "rails_helper"

# Phase 4.5.6 — Filter chip counts on the Tickets and Conversations
# inbox index pages. Pre-4.5.6, the Tickets chips referenced
# `@ticket_counts[:all] rescue ""` which silently rendered empty parens
# (the rescue swallowed a NoMethodError). The Conversations chips
# rendered with no counts at all.
#
# This spec proves the chips now render real counts.
RSpec.describe "Inbox filter chip counts (Phase 4.5.6)", type: :request do
  let!(:org)  { create(:organization, slug: "acme-inbox") }
  let!(:user) { create(:user, organization: org) }

  before { sign_in user; Rails.cache.clear }

  describe "GET /tickets" do
    context "fresh org (no tickets)" do
      before { get tickets_path }

      it "responds 200" do
        expect(response).to have_http_status(:ok)
      end

      it "shows the ticket filter chips container" do
        expect(response.body).to include('data-testid="ticket-filter-chips"')
      end

      it "renders every chip with a '0' badge (no silently-empty rescue noise)" do
        chips_slice = response.body[/data-testid="ticket-filter-chips"[\s\S]{0,3000}/, 0]
        # 4 chips × 1 count badge each = 4 zero badges.
        zero_badges = chips_slice.scan(/tabular-nums">\s*0\s*</).size
        expect(zero_badges).to eq(4)
      end

      it "does NOT have the silent `rescue` pattern anymore" do
        # The pre-4.5.6 broken markup rendered an empty span. We're not
        # testing the inverse explicitly (hard to assert "no empty span"
        # without false positives), but the previous "renders 0 badges"
        # assertion is the indirect proof.
        expect(response.body).not_to include("rescue")
      end
    end

    context "with real tickets" do
      before do
        TenantScoped.with_tenant(org) do
          3.times { create(:ticket, organization: org, status: :open) }
          create(:ticket, organization: org, status: :open, assigned_user_id: user.id)
          create(:ticket, organization: org, status: :in_progress, assigned_user_id: user.id)
          create(:ticket, organization: org, status: :resolved)
        end
        Rails.cache.clear
        get tickets_path
      end

      it "shows the 'All' chip with count = total tickets" do
        chips_slice = response.body[/data-testid="ticket-filter-chips"[\s\S]{0,3000}/, 0]
        # 6 total tickets created.
        expect(chips_slice).to match(/All\s*<span[^>]*>6</)
      end

      it "shows the 'Open' chip with count = 4 (3 open + 1 open-assigned)" do
        chips_slice = response.body[/data-testid="ticket-filter-chips"[\s\S]{0,3000}/, 0]
        expect(chips_slice).to match(/Open\s*<span[^>]*>4</)
      end

      it "shows the 'Active' (in_progress) chip with count = 1" do
        chips_slice = response.body[/data-testid="ticket-filter-chips"[\s\S]{0,3000}/, 0]
        expect(chips_slice).to match(/Active\s*<span[^>]*>1</)
      end

      it "shows the 'Mine' chip with count = 2 (one open + one in_progress assigned to me)" do
        chips_slice = response.body[/data-testid="ticket-filter-chips"[\s\S]{0,3000}/, 0]
        expect(chips_slice).to match(/Mine\s*<span[^>]*>2</)
      end
    end
  end

  describe "GET /conversations" do
    context "fresh org (no conversations)" do
      before { get conversations_path }

      it "responds 200" do
        expect(response).to have_http_status(:ok)
      end

      it "shows both filter chip groups (status + assignment)" do
        expect(response.body).to include('data-testid="conversation-status-filters"')
        expect(response.body).to include('data-testid="conversation-assignment-filters"')
      end

      it "renders zero counts in the status filter (All/Active/Snoozed/Closed all 0)" do
        # Lazy match from the status-filters testid up to the next testid
        # (assignment-filters). Without this, a generous {0,N} slice
        # would bleed into the assignment-filters block.
        slice = response.body[/data-testid="conversation-status-filters"[\s\S]*?data-testid="conversation-assignment-filters"/, 0]
        zero_badges = slice.scan(/tabular-nums">\s*0\s*</).size
        expect(zero_badges).to eq(4)
      end

      it "renders the Mine + Unassigned counts in the assignment filter (no count on 'All' there — that'd duplicate the status row)" do
        slice = response.body[/data-testid="conversation-assignment-filters"[\s\S]{0,2000}/, 0]
        zero_badges = slice.scan(/tabular-nums">\s*0\s*</).size
        expect(zero_badges).to eq(2)
      end
    end

    context "with real conversations" do
      before do
        TenantScoped.with_tenant(org) do
          2.times { create(:conversation, organization: org, status: :active) }
          create(:conversation, organization: org, status: :active, assigned_user_id: user.id)
          create(:conversation, organization: org, status: :snoozed)
          create(:conversation, organization: org, status: :closed)
        end
        Rails.cache.clear
        get conversations_path
      end

      it "shows 'All' chip with 5" do
        slice = response.body[/data-testid="conversation-status-filters"[\s\S]{0,2000}/, 0]
        expect(slice).to match(/All\s*<span[^>]*>5</)
      end

      it "shows 'Active' chip with 3" do
        slice = response.body[/data-testid="conversation-status-filters"[\s\S]{0,2000}/, 0]
        expect(slice).to match(/Active\s*<span[^>]*>3</)
      end

      it "shows 'Snoozed' chip with 1" do
        slice = response.body[/data-testid="conversation-status-filters"[\s\S]{0,2000}/, 0]
        expect(slice).to match(/Snoozed\s*<span[^>]*>1</)
      end

      it "shows 'Mine' chip with 1 (only the assigned-active one)" do
        slice = response.body[/data-testid="conversation-assignment-filters"[\s\S]{0,2000}/, 0]
        expect(slice).to match(/Mine\s*<span[^>]*>1</)
      end

      it "shows 'Unassigned' chip with 4" do
        slice = response.body[/data-testid="conversation-assignment-filters"[\s\S]{0,2000}/, 0]
        expect(slice).to match(/Unassigned\s*<span[^>]*>4</)
      end
    end
  end

  describe "cross-org isolation" do
    let!(:other_org) { create(:organization, slug: "globex-inbox") }

    before do
      TenantScoped.with_tenant(other_org) do
        # 10 noisy tickets in the OTHER org — should not affect this user's counts.
        10.times { create(:ticket, organization: other_org, status: :open) }
        10.times { create(:conversation, organization: other_org, status: :active) }
      end
      Rails.cache.clear
    end

    it "tickets index shows 0 across all chips (other org's 10 tickets never counted)" do
      get tickets_path
      chips_slice = response.body[/data-testid="ticket-filter-chips"[\s\S]{0,3000}/, 0]
      expect(chips_slice.scan(/tabular-nums">\s*0\s*</).size).to eq(4)
    end

    it "conversations index shows 0 across all chips (other org's 10 convos never counted)" do
      get conversations_path
      slice = response.body[/data-testid="conversation-status-filters"[\s\S]*?data-testid="conversation-assignment-filters"/, 0]
      expect(slice.scan(/tabular-nums">\s*0\s*</).size).to eq(4)
    end
  end
end
