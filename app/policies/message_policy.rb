# Authorization for Message.
#
# Message inherits ApplicationPolicy (not TenantPolicy), because Message
# itself doesn't include the TenantScoped concern — it tenants through its
# parent Conversation. This policy reflects that by delegating most of its
# logic to ConversationPolicy: "if you can see/update the conversation, you
# can read/write its messages."
#
# Why delegate instead of re-implementing the role rules:
#   - One source of truth for "who can read this conversation". A future
#     change to ConversationPolicy.show? automatically propagates here.
#   - DRY: avoids drift between MessagePolicy and ConversationPolicy.
#
# Updates and destroys are MORE restricted than the conversation-level rule.
# Editing or deleting a message is rare, audit-sensitive, and almost always
# a mistake — we restrict to super_admin (always) and org_admin (own org).
# Phase 2 agents can't edit/destroy their own messages.
class MessagePolicy < ApplicationPolicy
  def index?
    user.present?
  end

  def show?
    return false if user.nil? || record.nil?
    ConversationPolicy.new(user, record.conversation).show?
  end

  # Creating a message in a conversation = updating that conversation.
  # If you can update the conversation, you can post to it.
  def create?
    return false if user.nil? || record.nil?
    ConversationPolicy.new(user, record.conversation).update?
  end

  # Message edits and deletes are unusual. Agents can't edit their own
  # messages — corrections happen by posting a follow-up. Only admins.
  def update?
    return false if user.nil?
    user.role_super_admin? ||
      (user.role_org_admin? && record.conversation.organization_id == user.organization_id)
  end

  def destroy?
    update?  # same gate
  end

  # Scope joins :conversation to filter by the user's org. The Pundit
  # docs call this the "implicit join" pattern — when your model doesn't
  # have organization_id directly, join through the parent that does.
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none if user.nil?
      return scope.all  if user.role_super_admin?
      scope.joins(:conversation).where(conversations: { organization_id: user.organization_id })
    end
  end
end
