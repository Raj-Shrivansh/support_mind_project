require "rails_helper"

# Phase 3.5 — Ticket broadcasts on create + status/assignment update.
RSpec.describe "Ticket broadcasts", type: :model do
  include ActionCable::TestHelper

  let(:org)         { create(:organization) }
  let(:agent)       { TenantScoped.with_tenant(org) { create(:user, organization: org) } }
  let(:conversation) do
    TenantScoped.with_tenant(org) { create(:conversation, organization: org) }
  end
  let(:stream_name) { OrganizationTicketsChannel.stream_name_for(org) }

  def last_payload_for(stream)
    raw = broadcasts(stream).last
    raw && JSON.parse(raw)
  end

  # ---------------------------------------------------------------------------
  # CREATE → prepend
  # ---------------------------------------------------------------------------

  describe "after_create_commit" do
    it "broadcasts a prepend to the org's tickets stream" do
      expect {
        TenantScoped.with_tenant(org) {
          Ticket.create!(organization: org, conversation: conversation, subject: "Help!")
        }
      }.to have_broadcasted_to(stream_name).exactly(:once)
    end

    it "renders a <turbo-stream action=\"prepend\"> targeting the org's tickets <ul>" do
      ticket = TenantScoped.with_tenant(org) {
        Ticket.create!(organization: org, conversation: conversation, subject: "Help!")
      }
      payload = last_payload_for(stream_name)

      expect(payload).to include(%(<turbo-stream action="prepend"))
      expect(payload).to include(%(target="org_#{org.id}_tickets_list"))
      expect(payload).to include(%(id="ticket_row_#{ticket.id}"))
      expect(payload).to include("Help!")
    end

    it "reuses the tickets/_row partial (no duplicate template)" do
      ticket = TenantScoped.with_tenant(org) {
        create(:ticket, :urgent, organization: org, conversation: conversation)
      }
      payload = last_payload_for(stream_name)

      # Priority badge text from _priority_badge would only appear if the
      # partial actually rendered. (Asserting on visible content rather
      # than DOM classes keeps the spec stable against Tailwind tweaks.)
      expect(payload).to match(/urgent/i)
      expect(payload).to include("Where is my order")  # default subject
    end
  end

  # ---------------------------------------------------------------------------
  # UPDATE → replace (only on list-visible attribute changes)
  # ---------------------------------------------------------------------------

  describe "after_update_commit" do
    let!(:ticket) do
      TenantScoped.with_tenant(org) {
        create(:ticket, organization: org, conversation: conversation)
      }
    end

    before { clear_messages(stream_name) }

    it "broadcasts a replace when status changes" do
      expect {
        ticket.transition_to!(:in_progress)
      }.to have_broadcasted_to(stream_name).exactly(:once)

      payload = last_payload_for(stream_name)
      expect(payload).to include(%(<turbo-stream action="replace"))
      expect(payload).to include(%(target="ticket_row_#{ticket.id}"))
    end

    it "broadcasts a replace when assigned_user_id changes" do
      expect {
        ticket.assign_to!(agent)
      }.to have_broadcasted_to(stream_name).exactly(:once)

      payload = last_payload_for(stream_name)
      expect(payload).to include(%(target="ticket_row_#{ticket.id}"))
      # The row renders the assignee's FIRST name only (Phase 4.5 compact row).
      expect(payload).to include(agent.name.split(" ").first)
    end

    it "broadcasts on unassign as well" do
      ticket.assign_to!(agent)
      clear_messages(stream_name)

      expect {
        ticket.unassign!
      }.to have_broadcasted_to(stream_name).exactly(:once)
    end

    it "does NOT broadcast on irrelevant attribute changes (e.g. priority)" do
      expect {
        ticket.update!(priority: :urgent)
      }.not_to have_broadcasted_to(stream_name)
    end

    it "does NOT broadcast on subject edits" do
      expect {
        ticket.update!(subject: "Updated subject")
      }.not_to have_broadcasted_to(stream_name)
    end
  end

  # ---------------------------------------------------------------------------
  # Tenant isolation
  # ---------------------------------------------------------------------------

  describe "tenant isolation" do
    it "broadcasts to THIS org's stream, not another org's" do
      other_org = create(:organization)
      other_conversation = TenantScoped.with_tenant(other_org) {
        create(:conversation, organization: other_org)
      }
      other_stream = OrganizationTicketsChannel.stream_name_for(other_org)

      TenantScoped.with_tenant(org) {
        Ticket.create!(organization: org, conversation: conversation, subject: "ours")
      }

      expect(broadcasts(stream_name).size).to  eq(1)
      expect(broadcasts(other_stream).size).to eq(0)
    end
  end
end
