FactoryBot.define do
  factory :ticket do
    # The default factory creates an OPEN ticket in a fresh conversation in
    # a fresh org. Callers can override by passing `conversation:` and/or
    # `organization:` — but most tests should pass an explicit conversation
    # to keep the graph tight.
    transient do
      # If neither conversation nor organization is given, build a fresh
      # org+conversation; both live in the same tenant.
    end

    after(:build) do |ticket, _evaluator|
      if ticket.conversation.nil?
        org = ticket.organization || FactoryBot.create(:organization, slug: "tkt-#{SecureRandom.hex(3)}")
        ticket.organization ||= org
        ticket.conversation = TenantScoped.with_tenant(org) {
          FactoryBot.create(:conversation, organization: org)
        }
      else
        ticket.organization ||= ticket.conversation.organization
      end
    end

    subject      { "Where is my order?" }
    status       { :open }
    priority     { :normal }
    escalated_at { Time.current }

    trait :in_progress do
      status { :in_progress }
    end

    trait :waiting do
      status { :waiting }
    end

    trait :resolved do
      status      { :resolved }
      resolved_at { 1.hour.ago }
    end

    trait :closed do
      status      { :closed }
      resolved_at { 2.hours.ago }
      closed_at   { 1.hour.ago }
    end

    trait :urgent do
      priority { :urgent }
    end

    trait :assigned do
      transient do
        agent { nil }
      end
      after(:build) do |t, evaluator|
        t.assigned_user = evaluator.agent || TenantScoped.with_tenant(t.organization) {
          FactoryBot.create(:user, organization: t.organization)
        }
      end
    end
  end
end
