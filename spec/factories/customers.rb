FactoryBot.define do
  factory :customer do
    association :organization
    visitor_uuid { SecureRandom.uuid }
    # email + name nil by default — i.e. the factory creates ANONYMOUS
    # customers. Use the :known trait for ones with a profile.

    trait :known do
      sequence(:email) { |n| "customer#{n}@example.test" }
      name             { "Test Customer" }
    end

    trait :with_metadata do
      metadata { { "referrer" => "twitter.com", "plan_tier" => "pro" } }
    end
  end
end
