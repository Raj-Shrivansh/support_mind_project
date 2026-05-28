# frozen_string_literal: true

require "rails_helper"

RSpec.describe TicketListStats do
  let!(:org)       { create(:organization, slug: "acme-tls") }
  let!(:other_org) { create(:organization, slug: "globex-tls") }
  let!(:user)      { create(:user, organization: org) }
  let!(:other_user) { create(:user, organization: org) }

  before { Rails.cache.clear }

  describe ".call" do
    it "raises ArgumentError when organization is nil" do
      expect { described_class.call(organization: nil, user: user) }
        .to raise_error(ArgumentError, /organization required/)
    end

    it "raises ArgumentError when user is nil (Mine count is per-user)" do
      expect { described_class.call(organization: org, user: nil) }
        .to raise_error(ArgumentError, /user required/)
    end

    it "returns a Result struct with every documented filter bucket" do
      expected = %i[all open in_progress waiting resolved closed mine unassigned]
      expect(described_class.call(organization: org, user: user).members.sort)
        .to eq(expected.sort)
    end
  end

  describe "filter math on a fresh org" do
    subject(:result) { described_class.call(organization: org, user: user) }

    it { expect(result.all).to eq(0) }
    it { expect(result.open).to eq(0) }
    it { expect(result.mine).to eq(0) }
    it { expect(result.unassigned).to eq(0) }
  end

  describe "filter math with mixed tickets" do
    before do
      # 3 open / 2 in_progress / 1 resolved → 6 total in `org`.
      3.times { create_ticket(org, status: :open) }
      2.times { create_ticket(org, status: :in_progress) }
      create_ticket(org, status: :resolved)

      # 2 assigned to `user` (one of the open ones, one in_progress).
      Ticket.where(organization_id: org.id, status: :open).first.update_column(:assigned_user_id, user.id)
      Ticket.where(organization_id: org.id, status: :in_progress).first.update_column(:assigned_user_id, user.id)

      # 1 assigned to a different user.
      Ticket.where(organization_id: org.id, status: :open).second.update_column(:assigned_user_id, other_user.id)

      # Cross-org noise — must NOT count.
      10.times { create_ticket(other_org, status: :open) }
    end

    subject(:result) { described_class.call(organization: org, user: user) }

    it "counts all tickets in this org" do
      expect(result.all).to eq(6)
    end

    it "counts by status correctly" do
      expect(result.open).to eq(3)
      expect(result.in_progress).to eq(2)
      expect(result.resolved).to eq(1)
      expect(result.waiting).to eq(0)
      expect(result.closed).to eq(0)
    end

    it "counts 'mine' as tickets assigned to the user passed in" do
      expect(result.mine).to eq(2)
    end

    it "counts 'unassigned' correctly (all 6 minus the 3 assigned)" do
      expect(result.unassigned).to eq(3)
    end

    it "returns different mine counts for different users (per-user is real)" do
      other = described_class.call(organization: org, user: other_user)
      expect(other.mine).to eq(1)
    end
  end

  describe "cross-org isolation" do
    it "an org's stats never include another org's tickets" do
      5.times { create_ticket(other_org, status: :open) }
      create_ticket(org, status: :open)
      expect(described_class.call(organization: org, user: user).all).to eq(1)
    end
  end

  describe ".cache_key" do
    it "includes the org id and user id (so different users get different cached mine counts)" do
      key = described_class.cache_key(org, user)
      expect(key[1]).to eq(org.id)
      expect(key[2]).to eq(user.id)
    end

    it "changes when a new ticket is created in the org" do
      key1 = described_class.cache_key(org, user)
      create_ticket(org, status: :open)
      expect(described_class.cache_key(org, user)).not_to eq(key1)
    end
  end

  def create_ticket(organization, status:)
    TenantScoped.with_tenant(organization) do
      create(:ticket, organization: organization, status: status)
    end
  end
end
