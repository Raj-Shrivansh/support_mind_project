# Real-time subscription for an organization's tickets index.
#
# Different shape from ConversationChannel (Phase 3.3):
#   - Conversations: one stream PER conversation (single-thread chat)
#   - Tickets:       one stream PER organization (list-level events —
#                    new ticket arrived, status changed, assignee changed)
#
# Stream naming follows the same tenant-baked convention:
#
#     "org_#{org_id}_tickets"
#
# Subscribe contract:
#   identifier: { channel: "OrganizationTicketsChannel", id: <org_id> }
#   On success: streams from the tenant-scoped name.
#   On any failure (wrong org, visitor identity, blank id): `reject`.
#
# Why visitors are rejected: tickets are agent-facing workflow state.
# Customers don't have a "tickets" UI — the equivalent for them is
# the conversation thread itself.
class OrganizationTicketsChannel < ApplicationCable::Channel
  def subscribed
    org = find_authorized_organization
    return reject if org.nil?

    stream_from self.class.stream_name_for(org)
  end

  def self.stream_name_for(organization)
    "org_#{organization.id}_tickets"
  end

  private

  def find_authorized_organization
    requested_id = params[:id].to_s
    return nil if requested_id.blank?

    case current_identity
    when User
      find_for_agent(requested_id)
    end
    # WidgetVisitor and any other identity → nil → reject
  end

  # Normal agents may only subscribe to their own org's stream.
  # Super-admins may subscribe to any org's stream (matches the policy
  # scope pattern from Phase 1.6 / 3.3).
  def find_for_agent(requested_id)
    if current_identity.role_super_admin?
      Organization.find_by(id: requested_id)
    elsif current_identity.organization_id.to_s == requested_id
      current_identity.organization
    end
  end
end
