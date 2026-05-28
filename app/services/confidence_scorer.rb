# frozen_string_literal: true

# Phase 5.1 — Confidence scoring for AI replies.
#
# Computes a proxy for "how confident were we that the AI's reply was good?"
# Used by AutoEscalator (5.3) to decide whether to create a Ticket for a
# human to take over.
#
# We can't use real model confidence (gpt-4o-mini doesn't expose token-level
# logprobs by default). The proxy uses two signals we already have:
#
#   1. The `fallback` boolean from Phase 4.10. When the AI fell back to the
#      canned "I'm having trouble responding" message, confidence is 0.0 by
#      definition — there was no real reply to be confident about.
#
#   2. The retrieval cosine similarities from Phase 4.7 (exposed in 5.1).
#      `RetrievalService::Result#top_cosine_similarities` is an Array<Float>,
#      one entry per chunk. We average the top 3 (or fewer if fewer chunks
#      were retrieved) — high average = retrieval was confident the chunks
#      were relevant = AI likely had real material to ground its answer.
#
# Math:
#   fallback?                              → 0.00
#   non-fallback, no chunks retrieved      → 0.40 (the "I answered without
#                                                   real grounding" floor)
#   non-fallback, chunks retrieved         → mean(top_3_similarities),
#                                            clamped to [0.40, 1.00]
#
# Why the 0.40 floor: the AI sometimes answers generic questions ("hi!",
# "thanks!") from its base knowledge with no retrieval needed. Scoring
# those as 0.0 would over-escalate. 0.40 is the "shouldn't auto-escalate
# but shouldn't be high-confidence either" middle ground — below a typical
# 0.5 threshold (so rules CAN catch it) but above 0.0 (so it's distinct
# from a true fallback).
class ConfidenceScorer
  # The "I answered but had nothing real to ground it in" floor.
  RETRIEVAL_FLOOR = 0.40

  # Number of top chunks to average. 3 matches the typical 3-source
  # citation pattern in the AI's reply.
  TOP_N = 3

  # Public entrypoint. Both kwargs required.
  #
  # @param fallback         [Boolean] true if the AI fell back. Required.
  # @param retrieval_result [RetrievalService::Result, nil] the retrieval
  #                         object (with `top_cosine_similarities`). nil
  #                         is allowed for the fallback path where
  #                         retrieval may not have run.
  # @return [Float] the confidence score, rounded to 2 decimal places.
  def self.call(fallback:, retrieval_result:)
    return 0.00 if fallback

    # Drop degenerate similarities. A zero/near-zero embedding produces a
    # NaN cosine similarity (0·0 / |0||0|), and `NaN.clamp(...)` raises
    # ArgumentError ("comparison of Float with 0.0 failed"). Real OpenAI
    # embeddings are never all-zero, but defending here means a degenerate
    # vector (or zero-vector test fixture) can't crash the AI pipeline.
    sims = (retrieval_result&.top_cosine_similarities || [])
           .reject { |s| s.nil? || (s.respond_to?(:nan?) && s.nan?) }
    return RETRIEVAL_FLOOR if sims.empty?

    top    = sims.first(TOP_N)
    mean   = top.sum.to_f / top.size
    scored = mean.clamp(RETRIEVAL_FLOOR, 1.0)
    scored.round(2)
  end
end
