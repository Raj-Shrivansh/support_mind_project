require "rails_helper"

# Phase 4.4 — OpenAiClient service specs.
#
# Every spec uses WebMock-stubbed HTTP responses from
# spec/support/openai_stubs.rb. ZERO specs hit the real OpenAI API —
# WebMock blocks net_connect globally (spec/support/webmock.rb).
#
# The retry backoff is stubbed to a no-op in rails_helper, so retry
# specs run in milliseconds regardless of MAX_RETRIES.

RSpec.describe OpenAiClient do
  describe ".embed" do
    it "returns an EmbedResult with the 1536-d vector + usage metadata" do
      vec = Array.new(AI::EMBEDDING_DIMENSIONS) { 0.5 }
      stub_openai_embedding(text: "hello world", returns: vec)

      result = OpenAiClient.embed("hello world")

      expect(result).to be_a(OpenAiClient::EmbedResult)
      expect(result.embedding.size).to eq(AI::EMBEDDING_DIMENSIONS)
      expect(result.embedding.first).to eq(0.5)
      expect(result.input_tokens).to be_a(Integer)
      expect(result.latency_ms).to    be_a(Integer)
    end

    it "calls the embeddings endpoint with the LOCKED embedding model" do
      stub_openai_embedding(text: "x")
      OpenAiClient.embed("x")
      expect(WebMock).to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL)
        .with(body: hash_including(model: AI::EMBEDDING_MODEL, input: "x"))
    end

    it "rejects empty text without calling the API" do
      expect { OpenAiClient.embed("") }.to raise_error(ArgumentError, /non-empty/)
      expect(WebMock).not_to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL)
    end

    it "raises ConfigurationError when OPENAI_API_KEY is unset" do
      ENV["OPENAI_API_KEY"] = nil
      expect { OpenAiClient.embed("x") }
        .to raise_error(OpenAiClient::ConfigurationError, /OPENAI_API_KEY/)
    end

    it "retries on 429 and succeeds on the second attempt" do
      stub_openai_embedding_rate_limit_then_success(text: "x")
      result = OpenAiClient.embed("x")
      expect(result.embedding).to be_present
      expect(WebMock).to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL).twice
    end

    it "raises RateLimited after MAX_RETRIES exhausted on persistent 429" do
      stub_openai_embedding_always_rate_limited(text: "x")
      expect { OpenAiClient.embed("x") }.to raise_error(OpenAiClient::RateLimited, /rate.*limit/i)
    end

    it "raises InvalidRequest on 4xx and does NOT retry" do
      stub_openai_embedding_bad_request(text: "x")
      expect { OpenAiClient.embed("x") }.to raise_error(OpenAiClient::InvalidRequest, /Bad input/)
      expect(WebMock).to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL).once
    end

    it "raises TransientError after retries exhaust on persistent 5xx" do
      stub_openai_embedding_always_5xx(text: "x")
      expect { OpenAiClient.embed("x") }.to raise_error(OpenAiClient::TransientError, /Internal/)
    end
  end

  describe ".embed_batch" do
    it "embeds an array of strings in one API call, preserving order" do
      vecs = [
        Array.new(AI::EMBEDDING_DIMENSIONS) { 0.1 },
        Array.new(AI::EMBEDDING_DIMENSIONS) { 0.2 },
        Array.new(AI::EMBEDDING_DIMENSIONS) { 0.3 }
      ]
      stub_openai_embedding_batch(texts: %w[a b c], returns: vecs)

      result = OpenAiClient.embed_batch(%w[a b c])

      expect(result).to be_a(OpenAiClient::BatchEmbedResult)
      expect(result.embeddings.size).to eq(3)
      expect(result.embeddings[0].first).to eq(0.1)
      expect(result.embeddings[2].first).to eq(0.3)
      expect(WebMock).to have_requested(:post, OpenAiStubs::EMBEDDINGS_URL).once
    end

    it "rejects empty arrays without calling the API" do
      expect { OpenAiClient.embed_batch([]) }.to raise_error(ArgumentError, /non-empty/)
    end

    it "rejects batches larger than EMBED_BATCH_MAX" do
      huge = Array.new(OpenAiClient::EMBED_BATCH_MAX + 1, "x")
      expect { OpenAiClient.embed_batch(huge) }.to raise_error(ArgumentError, /batch too large/)
    end
  end

  describe ".chat" do
    let(:messages) { [{ role: "user", content: "Hi" }] }

    it "returns a ChatResult with the assistant's content + usage" do
      stub_openai_chat(returns: "Hello back!")

      result = OpenAiClient.chat(messages: messages)

      expect(result).to be_a(OpenAiClient::ChatResult)
      expect(result.content).to eq("Hello back!")
      expect(result.input_tokens).to  be_a(Integer)
      expect(result.output_tokens).to be_a(Integer)
      expect(result.latency_ms).to    be_a(Integer)
    end

    it "defaults `model:` to AI::DEFAULT_CHAT_MODEL" do
      stub_openai_chat(returns: "ok")
      result = OpenAiClient.chat(messages: messages)
      expect(result.model).to eq(AI::DEFAULT_CHAT_MODEL)
      expect(WebMock).to have_requested(:post, OpenAiStubs::CHAT_URL)
        .with(body: hash_including(model: AI::DEFAULT_CHAT_MODEL))
    end

    it "honors an explicit `model:` override (the Phase 7 paid-tier path)" do
      stub_openai_chat(returns: "ok", model: "gpt-4o")
      result = OpenAiClient.chat(messages: messages, model: "gpt-4o")
      expect(result.model).to eq("gpt-4o")
      expect(WebMock).to have_requested(:post, OpenAiStubs::CHAT_URL)
        .with(body: hash_including(model: "gpt-4o"))
    end

    it "rejects empty messages without calling the API" do
      expect { OpenAiClient.chat(messages: []) }.to raise_error(ArgumentError, /non-empty/)
    end
  end

  describe ".count_tokens" do
    it "returns a positive integer for non-empty text" do
      expect(OpenAiClient.count_tokens("hello world")).to be > 0
    end

    it "returns zero for empty string" do
      expect(OpenAiClient.count_tokens("")).to eq(0)
    end

    it "scales roughly with text length (heuristic — 4 chars per token)" do
      short = OpenAiClient.count_tokens("a" * 4)
      long  = OpenAiClient.count_tokens("a" * 400)
      expect(long).to be > short
      expect(long).to be_within(20).of(100) # ~400/4 = 100
    end
  end
end
