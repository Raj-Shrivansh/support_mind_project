FactoryBot.define do
  factory :user do
    association :organization
    sequence(:email) { |n| "user#{n}@example.test" }
    name             { "Test User" }
    role             { :agent }
    password              { "password123" }
    password_confirmation { "password123" }
    confirmed_at          { Time.current }  # auto-confirm so factory users can sign in

    trait :unconfirmed do
      confirmed_at { nil }
    end

    trait :org_admin do
      role { :org_admin }
    end

    trait :super_admin do
      role { :super_admin }
      association :organization, factory: %i[organization platform]
    end
  end
end
