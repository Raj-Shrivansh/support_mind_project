# Phase 4.4 — Single chokepoint for every OpenAI call in the app.
#
# Every embedding (4.6 IngestionJob, 4.7 RetrievalService) and every
# chat completion (4.9 AiResponseJob) goes through this class. The
# benefits of the single-chokepoint pattern:
#
#   - One place to set timeouts, retries, error taxonomy.
#   - One place WebMock stubs the network (spec/support/openai_stubs.rb).
#   - One place ai_logs (4.10) hooks for token + latency accounting.
#   - One place to gate-keep when Phase 7 billing adds per-org quotas.
#
# This class deliberately exposes ONLY the API surfaces SupportMind
# needs. We do NOT expose `client.images.generate` or `client.audio.*`
# — if Phase 5/6 ever needs them, they get a separate service.
#
# Returns small `Struct` value objects (`EmbedResult`, `BatchEmbedResult`,
# `ChatResult`) carrying the result plus usage metadata. Phase 4.10
# `ai_logs` writes pull straight from these structs — no separate
# accounting plumbing.
#
# Error taxonomy (all inherit OpenAiClient::Error):
#   ConfigurationError  — ENV missing / misconfigured. Programmer bug.
#   InvalidRequest      — 4xx (non-429). Bad input. Don't retry.
#   RateLimited         — 429 after MAX_RETRIES. Caller may back off.
#   TransientError      — 5xx after MAX_RETRIES. Likely OpenAI outage.
#   Timeout             — request didn't return in time.
#
# Specs stub `OpenAiClient.backoff_sleep` to a no-op so retry tests
# stay fast (see spec/rails_helper.rb).

class OpenAiClient
  # -----------------------------------------------------------------
  # Configuration constants
  # -----------------------------------------------------------------

  # OpenAI's max recommended batch size for the embeddings endpoint
  # is 2048 inputs per call; we cap lower so a single batch fits
  # well within the request body limit and the 100k-token-per-batch
  # ceiling for text-embedding-3-small.
  EMBED_BATCH_MAX = 100

  REQUEST_TIMEOUT  = 30   # seconds
  MAX_RETRIES      = 3
  INITIAL_BACKOFF  = 0.5  # seconds

  # -----------------------------------------------------------------
  # Return types
  # -----------------------------------------------------------------

  EmbedResult      = Struct.new(:embedding,  :input_tokens, :latency_ms,                  keyword_init: true)
  BatchEmbedResult = Struct.new(:embeddings, :input_tokens, :latency_ms,                  keyword_init: true)
  ChatResult       = Struct.new(:content,    :input_tokens, :output_tokens, :latency_ms, :model, keyword_init: true)

  # -----------------------------------------------------------------
  # Error taxonomy
  # -----------------------------------------------------------------

  class Error              < StandardError; end
  class ConfigurationError < Error; end
  class InvalidRequest     < Error; end
  class RateLimited        < Error; end
  class TransientError     < Error; end
  class Timeout            < Error; end

  # -----------------------------------------------------------------
  # Public class methods (the only surface callers should use)
  # -----------------------------------------------------------------

  # Embed a single string. Returns EmbedResult with the 1536-d vector.
  def self.embed(text)
    raise ArgumentError, "text must be non-empty" if text.to_s.empty?

    started = monotonic_now
    response = with_retries { client.embeddings(parameters: { model: AI::EMBEDDING_MODEL, input: text }) }
    elapsed  = monotonic_now - started

    classify_and_unwrap!(response)

    EmbedResult.new(
      embedding:    response.dig("data", 0, "embedding"),
      input_tokens: response.dig("usage", "prompt_tokens").to_i,
      latency_ms:   (elapsed * 1000).round
    )
  end

  # Embed an array of strings in one API call. Returns BatchEmbedResult
  # with `embeddings` in the same order as `texts`. IngestionJob (4.6)
  # uses this to embed a full document's chunks in one round-trip
  # instead of N.
  def self.embed_batch(texts)
    raise ArgumentError, "texts must be a non-empty array" if !texts.is_a?(Array) || texts.empty?
    raise ArgumentError, "texts must contain only non-empty strings" if texts.any? { |t| t.to_s.empty? }
    raise ArgumentError, "batch too large (max #{EMBED_BATCH_MAX})"  if texts.size > EMBED_BATCH_MAX

    started = monotonic_now
    response = with_retries { client.embeddings(parameters: { model: AI::EMBEDDING_MODEL, input: texts }) }
    elapsed  = monotonic_now - started

    classify_and_unwrap!(response)

    embeddings = response["data"].sort_by { |d| d["index"] }.map { |d| d["embedding"] }

    BatchEmbedResult.new(
      embeddings:   embeddings,
      input_tokens: response.dig("usage", "prompt_tokens").to_i,
      latency_ms:   (elapsed * 1000).round
    )
  end

  # Chat completion. `messages` is the OpenAI messages array
  # (`[{role: "system", content: "..."}, {role: "user", content: "..."}]`).
  # `model` defaults to AI::DEFAULT_CHAT_MODEL; callers in 4.9 will
  # pass `org.chat_model` so the per-org override is honored.
  def self.chat(messages:, model: nil)
    raise ArgumentError, "messages must be a non-empty array" if !messages.is_a?(Array) || messages.empty?

    chosen_model = model.presence || AI::DEFAULT_CHAT_MODEL

    started  = monotonic_now
    response = with_retries do
      client.chat(parameters: { model: chosen_model, messages: messages })
    end
    elapsed  = monotonic_now - started

    classify_and_unwrap!(response)

    ChatResult.new(
      content:       response.dig("choices", 0, "message", "content").to_s,
      input_tokens:  response.dig("usage", "prompt_tokens").to_i,
      output_tokens: response.dig("usage", "completion_tokens").to_i,
      latency_ms:    (elapsed * 1000).round,
      model:         chosen_model
    )
  end

  # Token-count heuristic. ~4 chars per token for English; off ~10-20%
  # for code / non-English / emoji-heavy text. Accurate enough for
  # PromptBuilder (4.8) context-budget math and ai_logs (4.10)
  # accounting. Replace with tiktoken_ruby once Phase 8 deploy
  # hardening adds the Rust toolchain to Dockerfile.dev.
  def self.count_tokens(text, model: nil)
    _ = model # accepted for forward-compat; ignored by the heuristic
    (text.to_s.length / 4.0).ceil
  end

  # -----------------------------------------------------------------
  # Internals
  # -----------------------------------------------------------------

  # Stubbed in specs (spec/rails_helper.rb) so retry tests run fast.
  def self.backoff_sleep(seconds)
    sleep(seconds)
  end

  def self.client
    raise ConfigurationError, "OPENAI_API_KEY is not set" if ENV["OPENAI_API_KEY"].to_s.empty?

    OpenAI::Client.new(
      access_token:    ENV["OPENAI_API_KEY"],
      request_timeout: REQUEST_TIMEOUT
    )
  end

  # Retry loop for transient failures. Re-raises classified errors so
  # callers can rescue specific subclasses without inspecting strings.
  #
  # ruby-openai 8 (Faraday 2) installs the RaiseError middleware, so a
  # non-2xx response RAISES a typed Faraday error rather than returning
  # the parsed body. We map those onto the OpenAiClient taxonomy here.
  # Rescue order matters: Faraday::TooManyRequestsError is a SUBCLASS of
  # Faraday::ClientError, so the 429 clause must come before the generic
  # 4xx clause.
  def self.with_retries
    attempts = 0
    begin
      attempts += 1
      yield
    rescue Net::ReadTimeout, Net::OpenTimeout, Faraday::TimeoutError, Faraday::ConnectionFailed => e
      raise Timeout, e.message if attempts > MAX_RETRIES
      backoff_sleep(INITIAL_BACKOFF * (2**(attempts - 1)))
      retry
    rescue Faraday::TooManyRequestsError => e
      # 429 — back off and retry; surface RateLimited once the budget is spent.
      raise RateLimited, openai_error_message(e) if attempts > MAX_RETRIES
      backoff_sleep(INITIAL_BACKOFF * (2**(attempts - 1)))
      retry
    rescue Faraday::ServerError => e
      # 5xx — likely an OpenAI outage; retry, then surface TransientError.
      raise TransientError, openai_error_message(e) if attempts > MAX_RETRIES
      backoff_sleep(INITIAL_BACKOFF * (2**(attempts - 1)))
      retry
    rescue Faraday::ClientError => e
      # Other 4xx (400/401/403/404/422) — bad input or config. Don't retry.
      raise InvalidRequest, openai_error_message(e)
    end
  end

  # Extract OpenAI's `error.message` from a raised Faraday error. The
  # response body carries `{"error": {"message": "...", "type": "..."}}`.
  # Falls back to the Faraday exception message if the body can't be
  # parsed (e.g. a bare gateway 502 with an HTML body).
  def self.openai_error_message(error)
    body = error.respond_to?(:response_body) ? error.response_body : nil
    if body.nil? && error.respond_to?(:response) && error.response.is_a?(Hash)
      body = error.response[:body]
    end
    parsed  = body.is_a?(String) ? (JSON.parse(body) rescue nil) : body
    message = parsed.is_a?(Hash) ? parsed.dig("error", "message") : nil
    message.presence || error.message
  end

  # Defensive fallback for any code path where ruby-openai returns a
  # parsed error body instead of raising (older middleware config). The
  # primary error path is the Faraday rescue in `with_retries` above.
  def self.classify_and_unwrap!(response)
    return if response.is_a?(Hash) && response["error"].nil?

    err  = response.is_a?(Hash) ? response["error"] : { "message" => response.to_s }
    msg  = err.is_a?(Hash) ? err["message"].to_s : err.to_s
    type = err.is_a?(Hash) ? err["type"].to_s    : ""
    code = err.is_a?(Hash) ? err["code"].to_s    : ""

    if type.include?("rate_limit") || code.include?("rate_limit") || msg =~ /rate.*limit/i
      raise RateLimited, msg
    elsif type.include?("server_error") || msg =~ /server_error|5\d\d/i
      raise TransientError, msg
    else
      raise InvalidRequest, msg
    end
  end

  # Monotonic clock — immune to wall-clock skew (NTP jumps, leap
  # seconds). Use only for measuring elapsed time intervals.
  def self.monotonic_now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
