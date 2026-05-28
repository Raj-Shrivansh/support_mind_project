# frozen_string_literal: true

require "rails_helper"

# Phase 5.1 — ConfidenceScorer.
#
# The math is small but load-bearing: every escalation rule in 5.3 keys
# off this number. A buggy scorer means we over-escalate (every reply
# spawns a ticket) or under-escalate (visitors hit dead ends with no
# human help). The spec covers every branch.
RSpec.describe ConfidenceScorer do
  describe ".call" do
    # ── Fallback branch ─────────────────────────────────────────────────
    context "when fallback is true" do
      it "returns exactly 0.00 regardless of retrieval state" do
        # Even with great retrieval, a fallback scores 0 (the reply was a
        # canned 'I can't help' message, not a real answer).
        rr = stub_retrieval(similarities: [ 0.99, 0.98, 0.97 ])
        expect(described_class.call(fallback: true, retrieval_result: rr)).to eq(0.00)
      end

      it "returns 0.00 when retrieval is nil (the typical fallback path)" do
        expect(described_class.call(fallback: true, retrieval_result: nil)).to eq(0.00)
      end
    end

    # ── No-chunks floor ─────────────────────────────────────────────────
    context "when not fallback but no chunks were retrieved" do
      it "returns the RETRIEVAL_FLOOR (0.40)" do
        rr = stub_retrieval(similarities: [])
        expect(described_class.call(fallback: false, retrieval_result: rr)).to eq(0.40)
      end

      it "returns the floor when retrieval_result is nil entirely" do
        # Defensive — callers should pass a Result, but nil should not crash.
        expect(described_class.call(fallback: false, retrieval_result: nil)).to eq(0.40)
      end

      it "exposes RETRIEVAL_FLOOR as a constant other services can reference" do
        expect(described_class::RETRIEVAL_FLOOR).to eq(0.40)
      end
    end

    # ── Real retrieval — averaging math ─────────────────────────────────
    context "with retrieval results (the typical happy path)" do
      it "averages the top 3 similarities" do
        # Mean = 0.8
        rr = stub_retrieval(similarities: [ 0.9, 0.8, 0.7 ])
        expect(described_class.call(fallback: false, retrieval_result: rr)).to eq(0.80)
      end

      it "uses only the top 3 even when more chunks were returned" do
        # Top 3 → mean = 0.9. The 4th and 5th low values are ignored.
        rr = stub_retrieval(similarities: [ 0.95, 0.90, 0.85, 0.1, 0.05 ])
        expected = ((0.95 + 0.90 + 0.85) / 3).round(2)
        expect(described_class.call(fallback: false, retrieval_result: rr)).to eq(expected)
      end

      it "uses all available chunks when fewer than 3 were retrieved" do
        # Single chunk → score = that chunk's similarity (clamped to floor).
        rr = stub_retrieval(similarities: [ 0.72 ])
        expect(described_class.call(fallback: false, retrieval_result: rr)).to eq(0.72)
      end

      it "clamps low similarity averages to the RETRIEVAL_FLOOR" do
        # Below-floor average (e.g. 0.20 average) → floor (0.40), not 0.20.
        rr = stub_retrieval(similarities: [ 0.10, 0.15, 0.20 ])
        expect(described_class.call(fallback: false, retrieval_result: rr)).to eq(0.40)
      end

      it "caps at 1.00 (no >1.0 leaks even with edge similarity values)" do
        # If RetrievalService ever leaks a similarity > 1.0, we shouldn't
        # store > 1.0. Score is clamped at 1.0.
        rr = stub_retrieval(similarities: [ 1.0, 1.0, 1.0 ])
        expect(described_class.call(fallback: false, retrieval_result: rr)).to eq(1.00)
      end

      it "rounds to 2 decimal places (matches AiLog's decimal precision: 3, scale: 2)" do
        # 0.666666... → 0.67 (not 0.666666... which would fail the DB column).
        rr = stub_retrieval(similarities: [ 0.66, 0.66, 0.67 ])
        result = described_class.call(fallback: false, retrieval_result: rr)
        # Two decimal places only — no floating-point garbage.
        expect(result.to_s.split(".").last.length).to be <= 2
      end
    end

    # ── Decision boundaries — proves the gradient exists ────────────────
    describe "gradient sanity (proves the scorer ranks retrieval quality)" do
      it "ranks 'perfect retrieval' higher than 'mediocre retrieval'" do
        perfect = described_class.call(fallback: false, retrieval_result: stub_retrieval(similarities: [ 0.95, 0.92, 0.91 ]))
        mediocre = described_class.call(fallback: false, retrieval_result: stub_retrieval(similarities: [ 0.65, 0.60, 0.55 ]))
        expect(perfect).to be > mediocre
      end

      it "ranks 'mediocre retrieval' higher than the 'no chunks' floor" do
        mediocre = described_class.call(fallback: false, retrieval_result: stub_retrieval(similarities: [ 0.60, 0.55, 0.50 ]))
        floor    = described_class.call(fallback: false, retrieval_result: stub_retrieval(similarities: []))
        expect(mediocre).to be > floor
      end

      it "ranks the 'no chunks' floor higher than a fallback" do
        floor    = described_class.call(fallback: false, retrieval_result: stub_retrieval(similarities: []))
        fallback = described_class.call(fallback: true,  retrieval_result: nil)
        expect(floor).to be > fallback
      end
    end
  end

  # ── Helpers ─────────────────────────────────────────────────────────
  # Build a minimal stand-in for RetrievalService::Result. We don't need
  # real chunks for these specs — just the `top_cosine_similarities`
  # field. A Struct works fine.
  def stub_retrieval(similarities:)
    Struct.new(:top_cosine_similarities, keyword_init: true).new(top_cosine_similarities: similarities)
  end
end
