# frozen_string_literal: true

require "rails_helper"

RSpec.describe ConversationListStats do
  let!(:org)        { create(:organization, slug: "acme-cls") }
  let!(:other_org)  { create(:organization, slug: "globex-cls") }
  let!(:user)       { create(:user, organization: org) }
  let!(:other_user) { create(:user, organization: org) }

  before { Rails.cache.clear }

  describe ".call" do
    it "raises ArgumentError when organization is nil" do
      expect { described_class.call(organization: nil, user: user) }
        .to raise_error(ArgumentError, /organization required/)
    end

    it "raises ArgumentError when user is nil" do
      expect { described_class.call(organization: org, user: nil) }
        .to raise_error(ArgumentError, /user required/)
    end

    it "returns a Result struct with every documented filter bucket" do
      expected = %i[all active snoozed closed mine unassigned]
      expect(described_class.call(organization: org, user: user).members.sort)
        .to eq(expected.sort)
    end
  end

  describe "filter math on a fresh org" do
    subject(:result) { described_class.call(organization: org, user: user) }

    it { expect(result.all).to eq(0) }
    it { expect(result.active).to eq(0) }
    it { expect(result.mine).to eq(0) }
    it { expect(result.unassigned).to eq(0) }
  end

  describe "filter math with mixed conversations" do
    before do
      4.times { create_conv(org, status: :active) }
      2.times { create_conv(org, status: :snoozed) }
      create_conv(org, status: :closed)

      Conversation.where(organization_id: org.id).status_active.first.update_column(:assigned_user_id, user.id)
      Conversation.where(organization_id: org.id).status_active.second.update_column(:assigned_user_id, other_user.id)

      # Cross-org noise.
      10.times { create_conv(other_org, status: :active) }
    end

    subject(:result) { described_class.call(organization: org, user: user) }

    it "counts all conversations in this org" do
      expect(result.all).to eq(7)
    end

    it "counts by status" do
      expect(result.active).to eq(4)
      expect(result.snoozed).to eq(2)
      expect(result.closed).to eq(1)
    end

    it "counts 'mine'" do
      expect(result.mine).to eq(1)
    end

    it "counts 'unassigned' (5: 4-snoozed-1 + 2-snoozed + 1-closed - wait let me recount)" do
      # Setup: 7 total. 2 of them are assigned (one to user, one to other_user).
      # → 5 unassigned.
      expect(result.unassigned).to eq(5)
    end
  end

  describe "cross-org isolation" do
    it "an org's stats never include another org's conversations" do
      5.times { create_conv(other_org, status: :active) }
      create_conv(org, status: :active)
      expect(described_class.call(organization: org, user: user).all).to eq(1)
    end
  end

  describe ".cache_key" do
    it "includes the org id and user id" do
      key = described_class.cache_key(org, user)
      expect(key[1]).to eq(org.id)
      expect(key[2]).to eq(user.id)
    end

    it "changes when a new conversation is created" do
      key1 = described_class.cache_key(org, user)
      create_conv(org, status: :active)
      expect(described_class.cache_key(org, user)).not_to eq(key1)
    end
  end

  def create_conv(organization, status:)
    TenantScoped.with_tenant(organization) do
      create(:conversation, organization: organization, status: status)
    end
  end
end
