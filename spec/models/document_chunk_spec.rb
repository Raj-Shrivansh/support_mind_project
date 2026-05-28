require "rails_helper"

# Phase 4.3 — DocumentChunk model specs.
#
# Structural-only per the locked decision (4.3 plan): we assert the
# column types, the index existence, validations, embedding round-trip,
# and TenantScoped guarantees. ANN behavior (top-K accuracy, cosine
# distance correctness) lives in 4.7's RetrievalService spec where
# it belongs.
RSpec.describe DocumentChunk, type: :model do
  let(:org)    { create(:organization, slug: "dc-acme-#{SecureRandom.hex(3)}") }
  let(:source) { TenantScoped.with_tenant(org) { create(:knowledge_source, :text, organization: org) } }

  after { Current.reset }

  describe "associations" do
    it "belongs to organization and knowledge_source" do
      expect(DocumentChunk.reflect_on_association(:organization).macro).to     eq(:belongs_to)
      expect(DocumentChunk.reflect_on_association(:knowledge_source).macro).to eq(:belongs_to)
    end
  end

  describe "schema" do
    it "stores embedding as a 1536-dim pgvector column" do
      column = DocumentChunk.columns_hash.fetch("embedding")
      expect(column.sql_type).to eq("vector(1536)")
    end

    it "has an HNSW index on embedding using vector_cosine_ops" do
      indexes = ActiveRecord::Base.connection.select_all(<<~SQL).to_a
        SELECT indexname, indexdef FROM pg_indexes
        WHERE tablename = 'document_chunks'
      SQL
      hnsw = indexes.find { |i| i["indexname"] == "index_document_chunks_embedding_hnsw" }
      expect(hnsw).to be_present
      expect(hnsw["indexdef"]).to include("USING hnsw")
      expect(hnsw["indexdef"]).to include("vector_cosine_ops")
    end

    it "has a unique index on (knowledge_source_id, chunk_index)" do
      indexes = ActiveRecord::Base.connection.indexes("document_chunks")
      target  = indexes.find { |i| i.name == "index_document_chunks_on_source_and_index" }
      expect(target).to be_present
      expect(target.unique).to be(true)
      expect(target.columns).to eq(%w[knowledge_source_id chunk_index])
    end
  end

  describe "validations" do
    it "requires an embedding" do
      Current.organization = org
      chunk = build(:document_chunk, knowledge_source: source, embedding_vec: [])
      chunk.embedding = nil
      expect(chunk).not_to be_valid
      expect(chunk.errors[:embedding]).to be_present
    end

    it "rejects embeddings with the wrong number of dimensions" do
      Current.organization = org
      chunk = build(:document_chunk, :wrong_dimensions, knowledge_source: source)
      expect(chunk).not_to be_valid
      expect(chunk.errors[:embedding].join).to include("dimensions")
    end

    it "requires non-empty content" do
      Current.organization = org
      chunk = build(:document_chunk, knowledge_source: source, content: nil)
      expect(chunk).not_to be_valid
      expect(chunk.errors[:content]).to be_present
    end

    it "requires positive token_count" do
      Current.organization = org
      chunk = build(:document_chunk, knowledge_source: source, token_count: 0)
      expect(chunk).not_to be_valid
      expect(chunk.errors[:token_count]).to be_present
    end

    it "requires chunk_index >= 0" do
      Current.organization = org
      chunk = build(:document_chunk, knowledge_source: source, chunk_index: -1)
      expect(chunk).not_to be_valid
      expect(chunk.errors[:chunk_index]).to be_present
    end
  end

  describe "embedding round-trip" do
    it "persists and reads back a 1536-dim float array" do
      Current.organization = org
      vec = Array.new(AI::EMBEDDING_DIMENSIONS) { |i| (i % 7).to_f / 10 }
      chunk = create(:document_chunk, knowledge_source: source, embedding_vec: vec)
      reloaded = DocumentChunk.find(chunk.id)
      expect(reloaded.embedding.size).to eq(AI::EMBEDDING_DIMENSIONS)
      expect(reloaded.embedding.first(3)).to eq(vec.first(3))
    end
  end

  describe "TenantScoped guarantees (inherited from §1.5)" do
    it "auto-fills organization_id from Current.organization on create" do
      Current.organization = org
      chunk = DocumentChunk.new(
        knowledge_source: source,
        embedding:        Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 },
        content:          "x",
        token_count:      1,
        chunk_index:      0
      )
      chunk.save!
      expect(chunk.organization_id).to eq(org.id)
    end

    it "raises CrossTenantWrite when saving with mismatched organization_id" do
      other        = create(:organization, slug: "dc-other-#{SecureRandom.hex(3)}")
      other_source = TenantScoped.with_tenant(other) { create(:knowledge_source, :text, organization: other) }
      Current.organization = org
      chunk = build(:document_chunk, knowledge_source: other_source, organization: other)
      expect { chunk.save! }.to raise_error(TenantScoped::CrossTenantWrite)
    end
  end

  describe "FK cascade on KnowledgeSource destroy" do
    it "drops chunks when their parent KnowledgeSource is deleted (Postgres-side)" do
      Current.organization = org
      chunks = TenantScoped.with_tenant(org) do
        3.times.map { |i| create(:document_chunk, knowledge_source: source, chunk_index: i) }
      end
      expect(DocumentChunk.where(id: chunks.map(&:id)).count).to eq(3)

      source.destroy!

      expect(DocumentChunk.where(id: chunks.map(&:id)).count).to eq(0)
    end
  end
end
