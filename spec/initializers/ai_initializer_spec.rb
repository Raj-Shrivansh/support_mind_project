require "rails_helper"

# Phase 4.1 smoke spec — guards the AI configuration boot path.
#
# Mirrors spec/channels/action_cable_setup_spec.rb (Phase 3.1): no
# domain code is asserted here, only that the *infrastructure* every
# later sub-phase relies on is loaded with the locked values.
#
# If this spec ever goes red, STOP before continuing Phase 4 — something
# has tampered with the AI pipeline's foundation. Likely culprits:
#   - someone removed ruby-openai from the Gemfile
#   - someone edited config/initializers/ai.rb to drift the constants
#   - the OpenAI gem published a breaking rename of OpenAI::Client
RSpec.describe "AI infrastructure (Phase 4 scaffolding)" do
  describe "ruby-openai gem" do
    it "is loaded and exposes OpenAI::Client as a class" do
      expect(defined?(OpenAI::Client)).to eq("constant")
      expect(OpenAI::Client).to be_a(Class)
    end
  end

  describe "AI module constants" do
    it "locks the embedding model + dimensions as a matched pair" do
      # The pair is load-bearing: pgvector's `vector(N)` column type
      # in 4.3 takes EMBEDDING_DIMENSIONS at migration time, and the
      # API call in 4.4 takes EMBEDDING_MODEL. Drift between them =
      # 100% retrieval failures with no obvious error.
      expect(AI::EMBEDDING_MODEL).to      eq("text-embedding-3-small")
      expect(AI::EMBEDDING_DIMENSIONS).to eq(1536)
    end

    it "defaults the chat model to gpt-4o-mini (per-org override comes in 4.2+)" do
      expect(AI::DEFAULT_CHAT_MODEL).to eq("gpt-4o-mini")
    end

    it "freezes the string constants so a typo at a call site can't mutate them" do
      # Without `frozen_string_literal: true` at the top of ai.rb,
      # `AI::EMBEDDING_MODEL << "-foo"` would silently corrupt the
      # constant for every future caller in that process. The magic
      # comment makes this a FrozenError instead — fail loud, fail fast.
      expect(AI::EMBEDDING_MODEL).to    be_frozen
      expect(AI::DEFAULT_CHAT_MODEL).to be_frozen
    end
  end
end
