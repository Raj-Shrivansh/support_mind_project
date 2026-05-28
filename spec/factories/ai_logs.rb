FactoryBot.define do
  factory :ai_log do
    # Default factory builds a successful (non-fallback) AI log under
    # a fresh org + conversation + AI message. Callers can pass an
    # explicit `message:` to attach the log to a specific Message.

    after(:build) do |log, _|
      # Prefer (1) an explicitly-passed org, (2) the message's org, then
      # (3) the ambient Current.organization if a spec has set one — so a
      # `Current.organization = org; build(:ai_log)` pattern doesn't trip
      # the TenantScoped CrossTenantWrite guard. Only when none of those
      # exist do we mint a fresh org.
      log.organization ||= log.message&.conversation&.organization ||
                           Current.organization ||
                           FactoryBot.create(:organization, slug: "ail-#{SecureRandom.hex(3)}")

      if log.message.nil?
        org      = log.organization
        customer = TenantScoped.with_tenant(org) { FactoryBot.create(:customer, organization: org) }
        conv     = TenantScoped.with_tenant(org) { FactoryBot.create(:conversation, organization: org, customer_for: customer) }
        log.message = Message.create!(
          conversation: conv,
          sender_type:  :ai,
          body:         "Default AI reply for factory.",
          status:       :sent
        )
      end
    end

    response               { "Default AI reply for factory." }
    model                  { "gpt-4o-mini" }
    input_tokens           { 100 }
    output_tokens          { 25 }
    latency_ms             { 1200 }
    prompt                 { [{ role: "system", content: "You are a helpful assistant." }] }
    retrieved_chunk_ids    { [] }
    retrieval_input_tokens { 8 }
    retrieval_latency_ms   { 250 }
    fallback               { false }

    trait :fallback do
      response       { AiResponseJob::FALLBACK_BODY }
      model          { nil }
      input_tokens   { 0 }
      output_tokens  { 0 }
      latency_ms     { 0 }
      prompt         { [] }
      fallback       { true }
      error_class    { "OpenAiClient::ConfigurationError" }
      error_message  { "OPENAI_API_KEY is not set" }
    end
  end
end
