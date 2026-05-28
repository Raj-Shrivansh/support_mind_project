require "rails_helper"

# ApplicationPolicy is the base — every action defaults to false. This is the
# "secure by default" contract every concrete policy inherits from. If this
# spec ever passes for `true`, somebody has loosened the default and may
# have accidentally widened authorization across the whole app.
RSpec.describe ApplicationPolicy do
  let(:user)   { instance_double("User") }
  let(:record) { Object.new }
  subject(:policy) { described_class.new(user, record) }

  describe "default action permissions" do
    it "denies index?"   do; expect(policy.index?).to   be(false); end
    it "denies show?"    do; expect(policy.show?).to    be(false); end
    it "denies create?"  do; expect(policy.create?).to  be(false); end
    it "denies new?"     do; expect(policy.new?).to     be(false); end
    it "denies update?"  do; expect(policy.update?).to  be(false); end
    it "denies edit?"    do; expect(policy.edit?).to    be(false); end
    it "denies destroy?" do; expect(policy.destroy?).to be(false); end
  end

  describe "Scope" do
    it "raises NoMethodError on resolve — subclasses must override" do
      scope = ApplicationPolicy::Scope.new(user, Object)
      expect { scope.resolve }.to raise_error(NoMethodError, /must define #resolve/)
    end
  end
end
