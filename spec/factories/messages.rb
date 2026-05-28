FactoryBot.define do
  # Default factory creates an AGENT message (sender_type=1, sender_user set).
  # Use traits :from_visitor / :from_ai for the other sender kinds.
  factory :message do
    transient do
      organization { nil }
    end

    # Default: build a conversation in the same org as the message's
    # eventual sender. Callers can override via `conversation:`.
    after(:build) do |msg, evaluator|
      if msg.conversation.nil?
        org = evaluator.organization || msg.sender_user&.organization || msg.sender_customer&.organization
        org ||= FactoryBot.create(:organization, slug: "msg-#{SecureRandom.hex(3)}")
        msg.conversation = TenantScoped.with_tenant(org) {
          FactoryBot.create(:conversation, organization: org)
        }
      end

      # If sender_type is still nil, default to AGENT and create a user.
      if msg.sender_type.nil?
        msg.sender_type    = :agent
        msg.sender_user ||= FactoryBot.create(:user, organization: msg.conversation.organization)
      end
    end

    body   { "Hello from a test message." }
    status { :sent }

    trait :from_visitor do
      sender_type { :visitor }
      after(:build) do |msg|
        msg.sender_user     = nil
        msg.sender_customer ||= TenantScoped.with_tenant(msg.conversation.organization) {
          FactoryBot.create(:customer, organization: msg.conversation.organization)
        }
      end
    end

    trait :from_agent do
      sender_type { :agent }
      after(:build) do |msg|
        msg.sender_customer = nil
        msg.sender_user   ||= FactoryBot.create(:user, organization: msg.conversation.organization)
      end
    end

    trait :from_ai do
      sender_type { :ai }
      after(:build) do |msg|
        msg.sender_user     = nil
        msg.sender_customer = nil
      end
    end

    trait :pending do
      status { :pending }
    end

    trait :failed do
      status { :failed }
    end
  end
end
