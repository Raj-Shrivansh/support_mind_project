# Phase 4.8 — PromptBuilder: assemble the OpenAI `messages:` array.
#
# A pure function. No DB queries, no network, no instance state — given
# the same inputs, always produces the same output. The 4.9 AiResponseJob
# calls this between RetrievalService (4.7) and OpenAiClient.chat (4.4):
#
#   retrieval = RetrievalService.call(query: ..., organization: org)
#
#   messages = PromptBuilder.call(
#     chunks:               retrieval.chunks,
#     conversation_history: conv.messages.where("created_at > ?", 24.hours.ago),
#     organization:         org
#   )
#
#   OpenAiClient.chat(messages: messages, model: org.chat_model)
#
# The output is an Array<Hash> in OpenAI's chat-completions format:
#
#   [
#     { role: "system",    content: "You are the support assistant for ..." },
#     { role: "user",      content: "How do I reset my password?" },    # earlier visitor msg
#     { role: "assistant", content: "Sure, you can ..." },              # earlier ai/agent reply
#     { role: "user",      content: "Thanks. What about my refund?" }   # the message we're answering
#   ]
#
# Three design decisions baked in here:
#
#   1. Retrieved chunks live in the SYSTEM message, NOT in the user query.
#      Putting them in user-side content would let the model treat them as
#      "the visitor said this" — leading to weird "You mentioned earlier
#      that..." hallucinations. System-side context is the standard pattern.
#
#   2. The GUARDRAIL ("if you don't know, say so") is in the system message
#      and sits AFTER the chunks. It's the model's last instruction before
#      reading the conversation, so it's the freshest anchor.
#
#   3. Conversation history is sorted by created_at ASC inside this function
#      — we don't trust the caller's ordering. Pure function = stable output
#      regardless of how the messages were queried.
#
# What this file does NOT do:
#
#   - Retrieve chunks (4.7's job)
#   - Call the LLM (4.4's job)
#   - Persist anything (4.9's job)
#   - Strip PII from chunks before they hit the prompt (Phase 9 hardening
#     when we layer in a redaction pass; today the assumption is that
#     anything in document_chunks was uploaded by the tenant themselves
#     and is fair game for the tenant's bot to see)

class PromptBuilder
  # Truncate history to the last N messages before assembling. ~10 covers
  # most ongoing chats without blowing the prompt budget. AiResponseJob
  # callers can override per-tenant in Phase 7 (paid tier = longer memory).
  DEFAULT_HISTORY_LIMIT = 10

  # Single source of truth for the context preamble + guardrail wording.
  # 4.10 ai_logs will store the EXACT prompt the model saw; surfacing
  # changes to this constant in git history makes prompt regressions
  # traceable.
  CONTEXT_HEADER = "Use the following context — passages from the company's " \
                   "own help materials — to answer the visitor's question.".freeze

  EMPTY_CONTEXT_LINE = "(No relevant context was found in the knowledge base " \
                       "for this question.)".freeze

  GUARDRAIL = <<~PROMPT.strip.freeze
    Important rules:
    - Answer ONLY based on the context above. If the context does not
      contain the answer, respond honestly with something like
      "I don't have that information — would you like me to connect
      you to a human agent?" — DO NOT invent facts about the company's
      products, pricing, or policies.
    - Be concise (2–4 sentences for most replies). Be friendly and
      professional. Use the same language the visitor is writing in.
  PROMPT

  # Public entrypoint.
  #
  # @param chunks               [Array<DocumentChunk>] from RetrievalService;
  #                              may be empty.
  # @param conversation_history [Enumerable<Message>] last N messages of
  #                              the conversation, including the visitor's
  #                              most recent message (the one we're
  #                              answering). MUST be non-empty.
  # @param organization         [Organization] for the system-message
  #                              identity line. Required.
  # @param history_limit        [Integer] cap on history messages used.
  #                              Defaults to DEFAULT_HISTORY_LIMIT.
  # @return [Array<Hash>] OpenAI messages array.
  def self.call(chunks:, conversation_history:, organization:, history_limit: DEFAULT_HISTORY_LIMIT)
    raise ArgumentError, "organization is required" if organization.nil?
    raise ArgumentError, "history_limit must be a positive integer" if !history_limit.is_a?(Integer) || history_limit < 1

    history = sanitize_history(conversation_history, history_limit)
    raise ArgumentError, "conversation_history must contain at least one message with a non-blank body" if history.empty?

    [
      { role: "system", content: build_system_message(organization, chunks) },
      *build_history_messages(history)
    ]
  end

  # --------------------------------------------------------------------
  # Internals
  # --------------------------------------------------------------------

  # Sort ASC by created_at, drop blanks, keep only the last N. The sort
  # is defensive — callers may pass relations in either order.
  def self.sanitize_history(messages, limit)
    Array(messages)
      .reject { |m| m.body.to_s.strip.empty? }
      .sort_by(&:created_at)
      .last(limit)
  end

  def self.build_system_message(organization, chunks)
    sections = []
    sections << "You are the support assistant for #{organization.name}."

    sections << ""
    sections << CONTEXT_HEADER
    sections << ""

    if chunks.empty?
      sections << EMPTY_CONTEXT_LINE
    else
      chunks.each_with_index do |chunk, i|
        sections << "[Source #{i + 1}]"
        sections << chunk.content.to_s.strip
        sections << ""
      end
    end

    sections << GUARDRAIL

    sections.join("\n")
  end

  def self.build_history_messages(messages)
    messages.map { |m| { role: role_for(m), content: m.body.to_s } }
  end

  # Map our internal sender_type enum values to OpenAI message roles.
  # Message.sender_type is `enum { visitor: 0, agent: 1, ai: 2 }` —
  # AR returns these as strings via the enum's #sender_type reader.
  #
  #   "agent"   → "assistant"  (a human agent in the dashboard — same voice as the bot)
  #   "ai"      → "assistant"
  #   "visitor" → "user"       (the visitor / customer)
  # Anything unrecognized defaults to "user" — defensive; surfaces as
  # part of the visitor's stream rather than disappearing.
  def self.role_for(message)
    case message.sender_type.to_s
    when "agent", "ai" then "assistant"
    when "visitor"     then "user"
    else                    "user"
    end
  end
end
