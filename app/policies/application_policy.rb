# Base class for every Pundit policy. Two principles encoded here:
#
# 1. SECURE BY DEFAULT — every action method returns false. Subclasses MUST
#    explicitly override to permit. Forgetting an action method = action is
#    denied, not allowed. This is the most important property of Pundit.
#
# 2. NIL-SAFE USER — `user` may be nil for anonymous endpoints. We don't
#    crash; we just deny. Endpoints that intend to be public are expected to
#    bypass Pundit (e.g. health checks) rather than rely on policies.
#
# Pundit's convention: policy methods end in `?`. The controller's
# `authorize @record` call dispatches to `<action_name>?` on the policy
# matching the record's class.
class ApplicationPolicy
  attr_reader :user, :record

  def initialize(user, record)
    @user   = user
    @record = record
  end

  def index?;   false; end
  def show?;    false; end
  def create?;  false; end
  def new?;     create?; end
  def update?;  false; end
  def edit?;    update?; end
  def destroy?; false; end

  # Inner Scope class — used by `policy_scope(Model)` in controllers. Returns
  # the subset of `scope` (an ActiveRecord relation) the user can see for
  # index-style actions. Default: nothing.
  #
  # Subclasses override `resolve` to widen access; the base returns
  # `scope.none` rather than `[]` so callers can still chain ActiveRecord
  # methods (`.where`, `.order`, `.includes`) without crashing.
  class Scope
    attr_reader :user, :scope

    def initialize(user, scope)
      @user  = user
      @scope = scope
    end

    def resolve
      raise NoMethodError, "You must define #resolve in #{self.class}"
    end
  end
end
