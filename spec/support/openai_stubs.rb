# WebMock stub helpers for OpenAI API endpoints.
#
# Every spec that exercises OpenAiClient (4.4) or any later code path
# that funnels through it should `include OpenAiStubs` and use these
# helpers — never call `stub_request(:post, "https://api.openai.com/...")`
# inline. Centralising the URLs + response shapes here means an OpenAI
# API version bump is one diff, not 50.
#
# The response shapes mirror what the real OpenAI API returns at v1.
# If you need a NEW shape (e.g. function-calling), add a helper here
# rather than copying response JSON into individual specs.
module OpenAiStubs
  EMBEDDINGS_URL = "https://api.openai.com/v1/embeddings".freeze
  CHAT_URL       = "https://api.openai.com/v1/chat/completions".freeze

  # ---------------------------------------------------------------------
  # Embeddings — happy path
  # ---------------------------------------------------------------------

  # Stub a successful single-string embedding response. The `returns`
  # array becomes the embedding vector; default is 1536 zeros (the
  # locked dimensionality).
  def stub_openai_embedding(text:, returns: nil)
    embedding = returns || Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 }
    body = {
      object: "list",
      data:   [{ object: "embedding", index: 0, embedding: embedding }],
      model:  AI::EMBEDDING_MODEL,
      usage:  { prompt_tokens: text.to_s.length / 4, total_tokens: text.to_s.length / 4 }
    }.to_json

    stub_request(:post, OpenAiStubs::EMBEDDINGS_URL)
      .with(body: hash_including(input: text))
      .to_return(status: 200, body: body, headers: { "Content-Type" => "application/json" })
  end

  # Stub a successful batch-embedding response. `returns` is an array
  # of vectors, one per input string (defaults to N zero vectors).
  # Stub the batch embeddings endpoint. `texts:` may be a concrete Array
  # (the body is then matched against it) OR a matcher like `anything`
  # (then the body is unconstrained). The response is built DYNAMICALLY
  # from the actual request: one zero-vector per `input` element, so the
  # returned embedding count always matches what IngestionJob sent —
  # regardless of whether `texts:` was concrete.
  def stub_openai_embedding_batch(texts:, returns: nil)
    request = with_openai_input(stub_request(:post, OpenAiStubs::EMBEDDINGS_URL), texts)
    request.to_return do |req|
      input = JSON.parse(req.body)["input"]
      input = [ input ] unless input.is_a?(Array)
      vectors = returns || input.map { Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 } }
      data = vectors.each_with_index.map { |v, i| { object: "embedding", index: i, embedding: v } }
      body = {
        object: "list", data: data, model: AI::EMBEDDING_MODEL,
        usage:  { prompt_tokens: input.sum { |t| t.to_s.length / 4 }, total_tokens: 0 }
      }.to_json
      { status: 200, body: body, headers: { "Content-Type" => "application/json" } }
    end
  end

  # Constrain a stubbed request's body to `input: <value>` ONLY when the
  # value is a concrete String/Array. When it's an RSpec matcher (e.g.
  # `anything`), skip the constraint — matching any embeddings POST.
  # (hash_including with a nested matcher doesn't reliably match through
  # WebMock, and these failure-path stubs don't care about the input.)
  def with_openai_input(request, value)
    return request unless value.is_a?(String) || value.is_a?(Array)
    request.with(body: hash_including(input: value))
  end

  # ---------------------------------------------------------------------
  # Chat completions — happy path
  # ---------------------------------------------------------------------

  # Stub a successful chat-completion response. `returns` becomes the
  # assistant's reply text. `model` filters the stub to a specific
  # chat-model param (default: any).
  def stub_openai_chat(returns:, messages: nil, model: nil)
    body = {
      id:      "chatcmpl-test-#{SecureRandom.hex(6)}",
      object:  "chat.completion",
      model:   model || AI::DEFAULT_CHAT_MODEL,
      choices: [{ index: 0, message: { role: "assistant", content: returns }, finish_reason: "stop" }],
      usage:   { prompt_tokens: 25, completion_tokens: returns.to_s.length / 4, total_tokens: 35 }
    }.to_json

    # Build a single hash_including matcher over whichever body keys the
    # caller wants to assert on. (The previous version tried to `.merge`
    # a hash_including matcher into a Hash, which raises — matchers
    # aren't Hashes.)
    expected = {}
    expected[:messages] = messages if messages
    expected[:model]    = model    if model

    request = stub_request(:post, OpenAiStubs::CHAT_URL)
    request = request.with(body: hash_including(expected)) if expected.any?
    request.to_return(status: 200, body: body, headers: { "Content-Type" => "application/json" })
  end

  # ---------------------------------------------------------------------
  # Failure paths — for retry / error-classification specs
  # ---------------------------------------------------------------------

  # First call returns 429, second call returns 200 — proves the retry
  # path eventually succeeds.
  def stub_openai_embedding_rate_limit_then_success(text:, returns: nil)
    embedding = returns || Array.new(AI::EMBEDDING_DIMENSIONS) { 0.0 }
    rate_limit_body = { error: { type: "rate_limit_exceeded", message: "Rate limit" } }.to_json
    success_body    = {
      object: "list",
      data:   [{ object: "embedding", index: 0, embedding: embedding }],
      model:  AI::EMBEDDING_MODEL,
      usage:  { prompt_tokens: 1, total_tokens: 1 }
    }.to_json

    with_openai_input(stub_request(:post, OpenAiStubs::EMBEDDINGS_URL), text)
      .to_return({ status: 429, body: rate_limit_body, headers: { "Content-Type" => "application/json" } })
      .then.to_return({ status: 200, body: success_body, headers: { "Content-Type" => "application/json" } })
  end

  # Every call returns 429 — proves we raise RateLimited after MAX_RETRIES.
  def stub_openai_embedding_always_rate_limited(text:)
    body = { error: { type: "rate_limit_exceeded", message: "Rate limit" } }.to_json
    with_openai_input(stub_request(:post, OpenAiStubs::EMBEDDINGS_URL), text)
      .to_return(status: 429, body: body, headers: { "Content-Type" => "application/json" })
  end

  # Generic 4xx — proves we raise InvalidRequest (no retry).
  def stub_openai_embedding_bad_request(text:)
    body = { error: { type: "invalid_request_error", message: "Bad input" } }.to_json
    with_openai_input(stub_request(:post, OpenAiStubs::EMBEDDINGS_URL), text)
      .to_return(status: 400, body: body, headers: { "Content-Type" => "application/json" })
  end

  # 5xx everywhere — proves we raise TransientError after MAX_RETRIES.
  def stub_openai_embedding_always_5xx(text:)
    body = { error: { type: "server_error", message: "Internal error" } }.to_json
    with_openai_input(stub_request(:post, OpenAiStubs::EMBEDDINGS_URL), text)
      .to_return(status: 503, body: body, headers: { "Content-Type" => "application/json" })
  end
end
