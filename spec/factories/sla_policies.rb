# frozen_string_literal: true

FactoryBot.define do
  factory :sla_policy do
    association :organization
    priority { :normal }
    first_response_target_minutes { 240 }  # 4h — matches DEFAULT_TARGETS[:normal]

    trait :low    do
      priority { :low    }
      first_response_target_minutes { 1440 }
    end
    trait :normal do
      priority { :normal }
      first_response_target_minutes { 240 }
    end
    trait :high   do
      priority { :high   }
      first_response_target_minutes { 60 }
    end
    trait :urgent do
      priority { :urgent }
      first_response_target_minutes { 15 }
    end
  end
end
