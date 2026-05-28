FactoryBot.define do
  factory :organization do
    sequence(:name) { |n| "Acme Corp #{n}" }
    sequence(:slug) { |n| "acme-#{n}" }
    plan       { :free }
    status     { :active }
    platform   { false }
    chat_model { "gpt-4o-mini" } # Phase 4.2 — matches AI::DEFAULT_CHAT_MODEL

    trait :platform do
      name     { "SupportMind Platform" }
      slug     { "platform" }
      platform { true }
    end

    trait :pro do
      plan { :pro }
    end

    trait :enterprise do
      plan { :enterprise }
    end

    trait :suspended do
      status { :suspended }
    end

    trait :on_trial do
      trial_ends_at { 14.days.from_now }
    end
  end
end
