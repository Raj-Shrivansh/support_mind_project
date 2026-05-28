# GET  /api/v1/users          — list users the requester is allowed to see
# GET  /api/v1/users/:id      — fetch one user by id, scoped to the requester
#
# This is the first real tenant-scoped read surface in the app. Phase 2 will
# add Tickets / Conversations / Messages with the same pattern, but we ship
# Users here in Phase 1.7 so the cross-tenant isolation request spec has
# something to attack.
#
# Two layers of protection on `show`:
#
#   1. `policy_scope(User).find(...)` — narrows the lookup to the requester's
#      visible set BEFORE the id lookup. A cross-tenant id raises
#      RecordNotFound (mapped to 404 by Api::BaseController). The attacker
#      can't even confirm the row exists.
#
#   2. `authorize @user` — Pundit double-check. If layer 1 ever has a bug,
#      this catches it.
#
# IDOR (Insecure Direct Object Reference) bugs happen exactly when one of
# these is missing. Both is the standard pattern.
class Api::V1::UsersController < Api::BaseController
  def index
    users = policy_scope(User).order(:id)
    render json: { users: users.map { |u| serialize(u) } }
  end

  def show
    user = policy_scope(User).find(params[:id])
    authorize user
    render json: { user: serialize(user) }
  end

  private

  def serialize(user)
    {
      id:              user.id,
      email:           user.email,
      name:            user.name,
      role:            user.role,
      organization_id: user.organization_id
    }
  end
end
