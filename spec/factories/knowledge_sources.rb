FactoryBot.define do
  factory :knowledge_source do
    # Default factory ships a PENDING URL source — the simplest valid
    # shape for most specs. Override `kind` (via traits) to test the
    # other payload columns.
    transient do
      # Specs that need the source to belong to a specific org can pass
      # `organization: org`; otherwise we build a fresh one.
    end

    after(:build) do |source, _evaluator|
      source.organization ||= FactoryBot.create(:organization, slug: "ks-#{SecureRandom.hex(3)}")
    end

    sequence(:name) { |n| "Help Center FAQ #{n}" }
    kind            { :url }
    status          { :pending }
    source_url      { "https://example.com/faq" }
    metadata        { {} }

    # ---------------------------------------------------------------------
    # Kind traits — pick the payload column for the chosen kind
    # ---------------------------------------------------------------------
    trait :url do
      kind       { :url }
      source_url { "https://example.com/faq" }
      content    { nil }
    end

    trait :text do
      kind       { :text }
      source_url { nil }
      content    { "Our return policy is 30 days, no questions asked." }
    end

    trait :pdf do
      # 4.11 will add `has_one_attached :file`; until then a bare pdf
      # row is structurally valid (it'll just have nothing to extract).
      kind       { :pdf }
      source_url { nil }
      content    { nil }
    end

    # ---------------------------------------------------------------------
    # Status traits — drive the lifecycle in specs that test transitions
    # ---------------------------------------------------------------------
    trait :pending do
      status { :pending }
    end

    trait :processing do
      status { :processing }
    end

    trait :ready do
      status       { :ready }
      processed_at { 1.hour.ago }
    end

    trait :failed do
      status        { :failed }
      error_message { "Fetch returned 502 Bad Gateway" }
    end
  end
end
