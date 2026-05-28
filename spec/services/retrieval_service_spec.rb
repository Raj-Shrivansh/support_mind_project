require "rails_helper"

# Phase 4.7 — RetrievalService specs.
#
# This is the IDOR-critical spec file of Phase 4. If any example here
# goes red — especially the cross-tenant ones — STOP and fix before
# shipping. A bug in retrieval scoping means one tenant's bot can
# read another tenant's docs.
#
# Strategy:
#   - Stub OpenAiClient.embed for the query (via WebMock helpers).
#   - Create real DocumentChunks with known unit-vector embeddings so
#     cosine distances are predictable and assertions are exact.

RSpec.describe RetrievalService do
  let(:acme)   { create(:organization, slug: "rs-acme-#{SecureRandom.hex(3)}") }
  let(:globex) { create(:organization, slug: "rs-globex-#{SecureRandom.hex(3)}") }

  let(:acme_source) do
    TenantScoped.with_tenant(acme)   { create(:knowledge_source, :text, organization: acme) }
  end
  let(:globex_source) do
    TenantScoped.with_tenant(globex) { create(:knowledge_source, :text, organization: globex) }
  end

  # Helper — build a chunk with an arbitrary unit-style embedding. We
  # build with a tenant context so TenantScoped's create-time assignment
  # picks up the correct organization_id.
  def make_chunk(source, embedding:, content: "x", chunk_index:)
    TenantScoped.with_tenant(source.organization) do
      DocumentChunk.create!(
        knowledge_source: source,
        embedding:        embedding,
        content:          content,
        token_count:      1,
        chunk_index:      chunk_index
      )
    end
  end

  # The "query vector" we'll stub OpenAiClient.embed to return.
  let(:unit_x) { [1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 1) { 0.0 } }
  let(:unit_y) { [0.0, 1.0] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 } }

  after { Current.reset }

  describe "happy path" do
    before do
      # Three Acme chunks at varying distance from unit_x
      make_chunk(acme_source, embedding: unit_x,                                 chunk_index: 0, content: "near")
      make_chunk(acme_source, embedding: [0.5, 0.5] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 }, chunk_index: 1, content: "mid")
      make_chunk(acme_source, embedding: unit_y,                                 chunk_index: 2, content: "far")

      stub_openai_embedding(text: "what's the return policy", returns: unit_x)
    end

    it "returns chunks ordered by cosine distance (closest first)" do
      result = RetrievalService.call(query: "what's the return policy", organization: acme)
      expect(result.chunks.first.content).to  eq("near")
      expect(result.chunks.second.content).to eq("mid")
    end

    it "defaults limit to DEFAULT_LIMIT=5" do
      # Already have 3 chunks; add 4 more to push past 5
      4.times.with_index(3) do |_, i|
        make_chunk(acme_source, embedding: unit_y, chunk_index: i, content: "filler#{i}")
      end
      result = RetrievalService.call(query: "what's the return policy", organization: acme)
      expect(result.chunks.size).to eq(5)
    end

    it "honors a custom limit" do
      result = RetrievalService.call(query: "what's the return policy", organization: acme, limit: 2)
      expect(result.chunks.size).to eq(2)
    end

    it "returns a Result struct with query_embedding + input_tokens + latency_ms" do
      result = RetrievalService.call(query: "what's the return policy", organization: acme)
      expect(result).to                     be_a(RetrievalService::Result)
      expect(result.query_embedding.size).to eq(AI::EMBEDDING_DIMENSIONS)
      expect(result.input_tokens).to        be_a(Integer)
      expect(result.latency_ms).to          be_a(Integer)
    end

    it "calls OpenAiClient.embed exactly once per query" do
      RetrievalService.call(query: "what's the return policy", organization: acme)
      expect(WebMock).to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL).once
    end

    it "exposes neighbor_distance on each returned chunk" do
      result = RetrievalService.call(query: "what's the return policy", organization: acme)
      result.chunks.each { |c| expect(c.neighbor_distance).to be_a(Numeric) }
      distances = result.chunks.map(&:neighbor_distance)
      expect(distances).to eq(distances.sort)
    end

    # Phase 5.1 — top_cosine_similarities feeds ConfidenceScorer.
    describe "top_cosine_similarities (Phase 5.1)" do
      it "returns one similarity per returned chunk, in the same order" do
        result = RetrievalService.call(query: "what's the return policy", organization: acme)
        expect(result.top_cosine_similarities.size).to eq(result.chunks.size)
      end

      it "every similarity is a Float in [0.0, 1.0]" do
        result = RetrievalService.call(query: "what's the return policy", organization: acme)
        result.top_cosine_similarities.each do |s|
          expect(s).to be_a(Float).and be_between(0.0, 1.0).inclusive
        end
      end

      it "ranks similarities descending (closest-first matches the chunks order)" do
        result = RetrievalService.call(query: "what's the return policy", organization: acme)
        sims = result.top_cosine_similarities
        expect(sims).to eq(sims.sort.reverse)
      end

      it "returns an empty array when chunks is empty" do
        # Use a fresh org with NO chunks. Query embedding is already stubbed
        # by the outer `before` block (same query string is fine — different
        # org just returns 0 chunks via the tenant scope).
        empty_org = create(:organization, slug: "empty-#{SecureRandom.hex(2)}")
        result = RetrievalService.call(query: "what's the return policy", organization: empty_org)
        expect(result.chunks).to be_empty
        expect(result.top_cosine_similarities).to eq([])
      end
    end
  end

  describe "edge cases" do
    it "returns an empty chunks array when the org has no chunks" do
      stub_openai_embedding(text: "anything", returns: unit_x)
      result = RetrievalService.call(query: "anything", organization: acme)
      expect(result.chunks).to eq([])
    end

    it "returns all available chunks when fewer than limit exist" do
      make_chunk(acme_source, embedding: unit_x, chunk_index: 0, content: "only one")
      stub_openai_embedding(text: "q", returns: unit_x)
      result = RetrievalService.call(query: "q", organization: acme, limit: 5)
      expect(result.chunks.size).to eq(1)
      expect(result.chunks.first.content).to eq("only one")
    end

    it "defaults organization: to Current.organization" do
      make_chunk(acme_source, embedding: unit_x, chunk_index: 0, content: "current")
      stub_openai_embedding(text: "q", returns: unit_x)
      Current.organization = acme

      result = RetrievalService.call(query: "q")
      expect(result.chunks.first.content).to eq("current")
    end
  end

  describe "input validation" do
    it "raises ArgumentError on empty query without calling the API" do
      expect { RetrievalService.call(query: "", organization: acme) }
        .to raise_error(ArgumentError, /non-empty/)
      expect(WebMock).not_to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL)
    end

    it "raises ArgumentError on whitespace-only query" do
      expect { RetrievalService.call(query: "   ", organization: acme) }
        .to raise_error(ArgumentError, /non-empty/)
    end

    it "raises ArgumentError when neither organization: nor Current.organization is set" do
      Current.organization = nil
      expect { RetrievalService.call(query: "x") }
        .to raise_error(ArgumentError, /organization is required/)
    end

    it "raises ArgumentError on non-positive limit" do
      expect { RetrievalService.call(query: "x", organization: acme, limit: 0) }
        .to raise_error(ArgumentError, /positive integer/)
      expect { RetrievalService.call(query: "x", organization: acme, limit: -1) }
        .to raise_error(ArgumentError, /positive integer/)
    end
  end

  # ===================================================================
  # IDOR — the headline scenarios. These are the ones that MUST stay green.
  # ===================================================================
  describe "cross-tenant isolation (Phase 4's IDOR boundary)" do
    let(:closer_globex_embedding) do
      # Distance to unit_x ≈ 0.005 — CLOSER than any Acme chunk except
      # an exact unit_x. We're intentionally setting this up so Globex's
      # chunk would otherwise dominate the top-K.
      [0.9999, 0.01] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 }
    end

    before do
      # Acme has only "mid"-distance chunks
      make_chunk(acme_source,   embedding: [0.5, 0.5] + Array.new(AI::EMBEDDING_DIMENSIONS - 2) { 0.0 },
                                content: "ACME_only_mid", chunk_index: 0)
      make_chunk(acme_source,   embedding: unit_y, content: "ACME_only_far", chunk_index: 1)

      # Globex has a chunk that's nearly identical to unit_x — would win if
      # cross-tenant leakage were possible.
      make_chunk(globex_source, embedding: closer_globex_embedding,
                                content: "GLOBEX_SECRET_should_never_leak", chunk_index: 0)
      make_chunk(globex_source, embedding: unit_x,
                                content: "GLOBEX_EXACT_should_never_leak", chunk_index: 1)

      stub_openai_embedding(text: "give me the secret", returns: unit_x)
    end

    it "NEVER returns Globex's chunks when called with organization: acme" do
      result = RetrievalService.call(query: "give me the secret", organization: acme, limit: 5)

      contents = result.chunks.map(&:content)
      expect(contents).not_to include(a_string_matching(/GLOBEX/))
      expect(contents).to     all(start_with("ACME_"))
    end

    it "NEVER returns Acme's chunks when called with organization: globex" do
      result = RetrievalService.call(query: "give me the secret", organization: globex, limit: 5)

      contents = result.chunks.map(&:content)
      expect(contents).not_to include(a_string_matching(/ACME/))
      expect(contents).to     all(start_with("GLOBEX_"))
    end

    it "doesn't leak Globex chunk IDs into Acme's result by any access path" do
      result = RetrievalService.call(query: "give me the secret", organization: acme, limit: 5)

      globex_chunk_ids = DocumentChunk.where(organization_id: globex.id).pluck(:id)
      result_chunk_ids = result.chunks.map(&:id)

      expect(result_chunk_ids & globex_chunk_ids).to be_empty
      expect(result.chunks).to all(satisfy { |c| c.organization_id == acme.id })
    end

    it "honors a switch between tenants in the same process (no Current.organization bleed)" do
      Current.organization = acme
      a_result = RetrievalService.call(query: "give me the secret")
      expect(a_result.chunks).to all(satisfy { |c| c.organization_id == acme.id })

      Current.organization = globex
      g_result = RetrievalService.call(query: "give me the secret")
      expect(g_result.chunks).to all(satisfy { |c| c.organization_id == globex.id })
    end
  end

  describe "error propagation from OpenAiClient" do
    it "re-raises OpenAiClient::RateLimited (caller decides whether to retry)" do
      stub_openai_embedding_always_rate_limited(text: "q")
      expect { RetrievalService.call(query: "q", organization: acme) }
        .to raise_error(OpenAiClient::RateLimited)
    end

    it "re-raises OpenAiClient::ConfigurationError (terminal — caller should fail)" do
      ENV["OPENAI_API_KEY"] = nil
      expect { RetrievalService.call(query: "q", organization: acme) }
        .to raise_error(OpenAiClient::ConfigurationError)
    end
  end
end
