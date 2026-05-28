FactoryBot.define do
  factory :conversation do
    association :organization
    # Use a transient to allow callers to pass either an explicit customer
    # OR let the factory create one in the same org. Without this, the
    # default would create a Customer in a NEW org, failing the same-org
    # validation.
    transient do
      customer_for { nil }
    end

    after(:build) do |conv, evaluator|
      conv.customer ||= evaluator.customer_for || TenantScoped.with_tenant(conv.organization) {
        FactoryBot.create(:customer, organization: conv.organization)
      }
    end

    channel    { :widget }
    status     { :active }
    started_at { Time.current }

    trait :closed do
      status    { :closed }
      closed_at { 1.hour.ago }
    end

    trait :snoozed do
      status { :snoozed }
    end

    trait :assigned do
      transient do
        agent { nil }
      end

      after(:build) do |conv, evaluator|
        conv.assigned_user = evaluator.agent || TenantScoped.with_tenant(conv.organization) {
          FactoryBot.create(:user, organization: conv.organization)
        }
      end
    end

    trait :email_channel do
      channel { :email }
    end

    trait :with_last_message do
      last_message_at { 5.minutes.ago }
    end
  end
end
