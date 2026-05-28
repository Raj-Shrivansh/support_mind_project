# Phase 4.5 — Chunker: deterministic sliding-window text splitter for RAG.
#
# Takes plain text (from TextExtractor) and slices it into ~500-token
# chunks with ~50-token overlap. Each chunk becomes one DocumentChunk
# row (4.3) once IngestionJob (4.6) embeds it.
#
# Algorithm: greedy sliding-window with **break-point snapping**.
#
#   1. Estimate target window in characters: `target_tokens × 4` (the
#      same heuristic OpenAiClient.count_tokens uses).
#   2. At each window's ideal end, snap BACKWARD to the closest:
#         paragraph break (`\n\n`)  →  sentence end (`.!?` + ws)  →
#         word boundary (`\s`)      →  raw char position (give up).
#      Snap range: never more than ~200 chars back. We accept slightly
#      smaller chunks for cleaner boundaries.
#   3. Next window starts at `chunk_end - overlap_chars` so a sentence
#      split across a boundary is findable via either chunk.
#
# Why this design vs alternatives:
#
#   - Pure char-window (no snapping): chunks frequently start/end
#     mid-word; embedding quality drops because half-sentences are
#     semantically noisier than complete ones.
#   - LangChain-style recursive splitters: pull in tiktoken + langchain
#     dependencies; we don't need that surface for FAQ content.
#   - Semantic chunking (sentence-transformer based): far better
#     boundaries but adds a second ML model + much more latency.
#     Revisit in Phase 9 if retrieval quality stalls.
#
# Determinism: the function is pure — same input always yields the
# same chunks. No randomness, no time-of-day dependency. This matters
# for IngestionJob (4.6) idempotency: re-running the job on an
# unchanged source produces identical chunk content, which lets the
# `INSERT ... ON CONFLICT (knowledge_source_id, chunk_index) DO UPDATE`
# safely upsert without churning embeddings.

class Chunker
  TARGET_TOKENS  = 500
  OVERLAP_TOKENS = 50

  # Token-to-char heuristic ratio. Same as OpenAiClient.count_tokens
  # (which uses /4.0). Centralised here so the chunker doesn't import
  # OpenAiClient just for arithmetic.
  CHARS_PER_TOKEN = 4

  # Max distance we'll snap backward from the ideal window end to find
  # a clean break. Prevents pathological cases where a 5,000-char
  # paragraph forces snapping back hundreds of chars and producing
  # tiny chunks.
  MAX_SNAP_BACK_CHARS = 200

  Chunk = Struct.new(:content, :token_count, :chunk_index, keyword_init: true)

  # Public entrypoint. Returns Array<Chunk>; empty array for empty
  # input. Always at least one chunk for non-empty input (even if the
  # whole input fits in less than target_tokens).
  def self.call(text, target_tokens: TARGET_TOKENS, overlap_tokens: OVERLAP_TOKENS)
    text = text.to_s.strip
    return [] if text.empty?

    chunk_chars   = target_tokens  * CHARS_PER_TOKEN
    overlap_chars = overlap_tokens * CHARS_PER_TOKEN

    chunks = []
    pos    = 0
    idx    = 0

    while pos < text.length
      ideal_end = [pos + chunk_chars, text.length].min

      actual_end =
        if ideal_end >= text.length
          text.length
        else
          snap_back_to_break(text, pos, ideal_end) || ideal_end
        end

      content = text[pos...actual_end].strip
      if content.length.positive?
        chunks << Chunk.new(
          content:     content,
          token_count: OpenAiClient.count_tokens(content),
          chunk_index: idx
        )
        idx += 1
      end

      # Reached the end of input — stop. Advance check before
      # computing next pos so we never sit on a zero-width step.
      break if actual_end >= text.length

      next_pos = actual_end - overlap_chars

      # Defensive: never move backward past where we started OR sit
      # at the same position (would loop forever).
      next_pos = pos + 1 if next_pos <= pos
      pos      = next_pos
    end

    chunks
  end

  # Look backward from `ideal_end` for the best break point.
  # Tries paragraph break first (best — clean topic shift), then
  # sentence end, then word boundary. Returns nil if nothing better
  # than the raw ideal_end was found within MAX_SNAP_BACK_CHARS.
  def self.snap_back_to_break(text, window_start, ideal_end)
    search_floor = [window_start + 1, ideal_end - MAX_SNAP_BACK_CHARS].max

    # Paragraph break (\n\n). rindex finds the LAST occurrence at or
    # before the search position.
    para = text.rindex("\n\n", ideal_end)
    return para if para && para >= search_floor

    # Sentence end: '.', '!', or '?' followed by whitespace. We split
    # AFTER the punctuation so the punctuation stays in the previous
    # chunk where it belongs.
    sent = text.rindex(/[.!?]\s/, ideal_end)
    return sent + 2 if sent && (sent + 2) >= search_floor && (sent + 2) <= ideal_end

    # Word boundary (any whitespace).
    word = text.rindex(/\s/, ideal_end)
    return word if word && word >= search_floor

    nil
  end
end
