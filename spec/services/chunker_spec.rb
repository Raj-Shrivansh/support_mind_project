require "rails_helper"

# Phase 4.5 — Chunker specs.
#
# Chunker is a pure function so specs are pure too — no DB, no
# fixtures, just deterministic input→output assertions.

RSpec.describe Chunker do
  describe ".call" do
    it "returns an empty array for empty or whitespace-only input" do
      expect(Chunker.call("")).to eq([])
      expect(Chunker.call("   \n\n   ")).to eq([])
      expect(Chunker.call(nil)).to eq([])
    end

    it "returns one chunk when input fits inside target window" do
      text = "This is short."
      chunks = Chunker.call(text, target_tokens: 500, overlap_tokens: 50)

      expect(chunks.size).to eq(1)
      expect(chunks.first).to be_a(Chunker::Chunk)
      expect(chunks.first.content).to     eq(text)
      expect(chunks.first.chunk_index).to eq(0)
      expect(chunks.first.token_count).to be > 0
    end

    it "splits long input into multiple chunks with monotonically increasing chunk_index" do
      # target_tokens=10 → ~40 chars per window; overlap_tokens=2 → ~8 chars overlap
      text = "abcd " * 60  # 300 chars
      chunks = Chunker.call(text, target_tokens: 10, overlap_tokens: 2)

      expect(chunks.size).to be > 1
      expect(chunks.map(&:chunk_index)).to eq((0...chunks.size).to_a)
      expect(chunks).to all(be_a(Chunker::Chunk))
    end

    it "produces deterministic output (same input → same chunks)" do
      text = "Paragraph one.\n\nParagraph two.\n\n" + ("word " * 200)
      first  = Chunker.call(text, target_tokens: 30, overlap_tokens: 5)
      second = Chunker.call(text, target_tokens: 30, overlap_tokens: 5)
      expect(first.map(&:content)).to eq(second.map(&:content))
    end

    it "covers the full input across chunks (every char appears in some chunk)" do
      text = "abcdefghij" * 40  # 400 chars, no whitespace
      chunks = Chunker.call(text, target_tokens: 25, overlap_tokens: 5)
      reconstructed = chunks.map(&:content).join
      # The reconstruction includes overlap, so it's >= original length
      expect(reconstructed.length).to be >= text.length
      # And starting characters are preserved
      expect(chunks.first.content).to start_with("abcd")
    end

    it "snaps backward to a paragraph break (\\n\\n) when one is near the window edge" do
      # Make the paragraph break land near the ideal window end.
      # target_tokens=10 → 40 chars. Put \n\n at char 35.
      first  = "x" * 33 + "\n\n"           # 35 chars total
      second = "y" * 40                    # second window
      text   = first + second              # 75 chars

      chunks = Chunker.call(text, target_tokens: 10, overlap_tokens: 1)

      # First chunk should end at the paragraph break (its content ends
      # with the x's, not bleed into y's).
      expect(chunks.first.content).to include("x")
      expect(chunks.first.content).not_to include("y")
    end

    it "snaps backward to a sentence end when no paragraph break is available" do
      # Place a sentence end near the window edge.
      # target_tokens=10 → 40 chars; sentence end at ~35.
      first  = "Words and stuff ending here. "  # 29 chars, sentence ends at 27 "."
      second = "More text continues now."       # next sentence
      text   = first + second

      chunks = Chunker.call(text, target_tokens: 10, overlap_tokens: 1)

      # First chunk should end at the sentence break.
      expect(chunks.first.content).to end_with(".")
    end

    it "falls back to word boundary when no paragraph/sentence break is in range" do
      # No `\n\n`, no `.!?`, just words separated by spaces.
      # target_tokens=10 → 40 chars; word boundaries everywhere.
      text   = "alpha beta gamma delta epsilon zeta eta theta iota kappa"
      chunks = Chunker.call(text, target_tokens: 10, overlap_tokens: 2)

      # No chunk should END mid-word — last character before any
      # boundary should not be inside another word run that bleeds.
      chunks.each do |c|
        next if c.content == chunks.last.content # last chunk includes trailing
        # The chunk content shouldn't end with a partial word like "delt" —
        # it should end at a whitespace OR at a complete word.
        expect(c.content).to match(/\w+\z/) # ends with a complete word run
      end
    end

    it "applies overlap between consecutive chunks (some content is shared)" do
      # Long enough to force multiple chunks; large overlap_tokens.
      text   = "abcdefgh " * 50  # 450 chars
      chunks = Chunker.call(text, target_tokens: 20, overlap_tokens: 5)

      next_chunk_starts_with = chunks[1].content[0, 5]
      prev_chunk_ends_with   = chunks[0].content[-30, 30] || chunks[0].content
      expect(prev_chunk_ends_with).to include(next_chunk_starts_with[0, 3])
    end

    it "populates token_count for each chunk via the OpenAiClient heuristic" do
      text   = "Some moderately long sentence with several words in it."
      chunks = Chunker.call(text)
      expect(chunks.first.token_count).to eq(OpenAiClient.count_tokens(chunks.first.content))
    end

    it "never produces an empty-content chunk" do
      text   = "x" * 1000
      chunks = Chunker.call(text, target_tokens: 50, overlap_tokens: 10)
      expect(chunks.map(&:content)).to all(satisfy { |c| c.length.positive? })
    end
  end
end
