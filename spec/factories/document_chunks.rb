FactoryBot.define do
  factory :document_chunk do
    # Default factory builds a single chunk under a fresh KnowledgeSource
    # (which in turn builds a fresh Organization). Callers should pass
    # either `:knowledge_source` (preferred — keeps the graph tight) or
    # `:organization` + a separately-built source.
    transient do
      # Optional caller-supplied embedding; if nil, we generate a
      # deterministic 1536-d float array. We don't randomize here
      # because a flaky retrieval spec is the worst kind of flake.
      embedding_vec { nil }
    end

    after(:build) do |chunk, evaluator|
      if chunk.knowledge_source.nil?
        org = chunk.organization || FactoryBot.create(:organization, slug: "dc-#{SecureRandom.hex(3)}")
        chunk.organization ||= org
        chunk.knowledge_source = TenantScoped.with_tenant(org) {
          FactoryBot.create(:knowledge_source, :text, organization: org)
        }
      else
        chunk.organization ||= chunk.knowledge_source.organization
      end

      # Provide a default embedding only if the caller didn't.
      chunk.embedding ||= evaluator.embedding_vec || Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 }
    end

    sequence(:chunk_index) { |n| n - 1 } # 0, 1, 2, ...
    content                { "Sample chunk content for retrieval testing." }
    token_count            { 12 }
    metadata               { {} }

    # ---------------------------------------------------------------------
    # Embedding traits — for tests that need vectors with known direction
    # ---------------------------------------------------------------------
    trait :unit_x do
      # First-axis unit vector: [1, 0, 0, ...]. Useful for cosine-distance
      # tests where you want a known pairwise relationship.
      embedding_vec { [1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 1) { 0.0 } }
    end

    trait :unit_y do
      embedding_vec { [0.0, 1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 } }
    end

    trait :wrong_dimensions do
      # For specs that assert the 1536-d validator catches drift.
      embedding_vec { Array.new(AI::EMBEDDING_DIMENSIONS - 1) { 0.0 } }
    end
  end
end
