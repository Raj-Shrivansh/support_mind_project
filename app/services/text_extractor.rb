# Phase 4.5 — TextExtractor: turn a KnowledgeSource into plain UTF-8 text.
#
# This is the FIRST half of the offline ingestion pipeline. The four-
# surface map (see notes/phase-4-ai-rag/01-rag-concepts.md):
#
#   Extraction  ← Phase 4.5 (this file)
#   Chunking    ← Phase 4.5 (Chunker)
#   Embedding   ← Phase 4.4 (OpenAiClient.embed_batch)
#   Generation  ← Phase 4.8 + 4.9
#
# TextExtractor handles three KnowledgeSource kinds:
#
#   kind: :text → identity (just return `source.content`)
#   kind: :url  → HTTParty.get, Nokogiri-strip to body text
#   kind: :pdf  → defers to 4.11 (the Active Storage attachment
#                 wiring is what enables `source.file.open { |io| ... }`).
#                 The `extract_pdf_io(io)` helper IS ready today — 4.11
#                 just calls it.
#
# Returns a Result struct with the text + a per-kind metadata hash that
# eventually lands in `knowledge_sources.metadata` (4.6 IngestionJob
# does the write).
#
# Errors:
#   UnreachableSource — URL fetch failed (timeout, 4xx, 5xx, DNS).
#   EmptyResult       — extraction succeeded but yielded no usable text.
#   PdfNotYetWired    — kind: :pdf called before 4.11.
#   UnsupportedKind   — defensive — should be unreachable given the enum.

class TextExtractor
  REQUEST_TIMEOUT = 30  # seconds — same ceiling as OpenAiClient

  # Conservative user-agent so origins can identify the bot and we can
  # respect robots.txt / rate-limit headers in Phase 9 hardening.
  USER_AGENT = "SupportMind-Ingester/1.0 (+https://supportmind.app)".freeze

  Result = Struct.new(:text, :metadata, keyword_init: true)

  class Error             < StandardError; end
  class UnreachableSource < Error; end
  class EmptyResult       < Error; end
  class PdfNotYetWired    < Error; end
  class UnsupportedKind   < Error; end

  # Public entrypoint. Dispatches by kind.
  def self.call(source)
    case source.kind.to_sym
    when :text then extract_text(source)
    when :url  then extract_url(source)
    when :pdf  then extract_pdf(source)
    else
      raise UnsupportedKind, "Unknown KnowledgeSource kind: #{source.kind.inspect}"
    end
  end

  # -----------------------------------------------------------------
  # :text — identity path
  # -----------------------------------------------------------------
  def self.extract_text(source)
    text = source.content.to_s
    raise EmptyResult, "Text source ##{source.id} has empty content" if text.strip.empty?
    Result.new(text: text, metadata: {})
  end

  # -----------------------------------------------------------------
  # :url — HTTP fetch + HTML strip
  # -----------------------------------------------------------------
  def self.extract_url(source)
    response = perform_http_get(source.source_url)

    raise UnreachableSource, "HTTP #{response.code} from #{source.source_url}" unless response.success?

    text = html_to_text(response.body.to_s)
    raise EmptyResult, "URL #{source.source_url} returned no extractable text" if text.empty?

    Result.new(
      text: text,
      metadata: {
        http_status:  response.code,
        content_type: response.headers["content-type"].to_s,
        fetched_at:   Time.current.iso8601
      }
    )
  # The rescue list must be BROAD: anything that escapes here as a non-
  # UnreachableSource leaks out of IngestionJob as an unrecognised error,
  # which bypasses the job's "TextExtractor::Error → terminal fail" mapping.
  # The source then sticks in :processing while Sidekiq retries five times
  # and dies. So we cast a wide net for every plausible network/transport
  # failure on admin-supplied URLs.
  #
  #   - SystemCallError covers EHOSTUNREACH / ENETUNREACH / ETIMEDOUT /
  #     ECONNREFUSED / ECONNRESET (Errno::ECONNREFUSED is a subclass too —
  #     kept above for explicitness).
  #   - OpenSSL::SSL::SSLError: bad TLS cert, expired cert, wrong hostname.
  #   - URI::InvalidURIError: malformed user input that slipped past
  #     model validation.
  #   - Zlib::Error: corrupted gzip on a response.
  rescue HTTParty::Error,
         Net::OpenTimeout, Net::ReadTimeout,
         SocketError, SystemCallError,
         OpenSSL::SSL::SSLError,
         URI::InvalidURIError,
         Zlib::Error => e
    raise UnreachableSource, "#{e.class}: #{e.message}"
  end

  def self.perform_http_get(url)
    HTTParty.get(
      url,
      timeout:        REQUEST_TIMEOUT,
      headers:        { "User-Agent" => USER_AGENT, "Accept" => "text/html,application/xhtml+xml" },
      follow_redirects: true,
      limit:          5  # cap redirect chain depth
    )
  end

  # Strip HTML to a clean plain-text representation:
  #   1. Remove non-content elements (script, style, nav, header,
  #      footer, aside) — these confuse retrieval with noise.
  #   2. Pull `<body>` text only.
  #   3. Collapse whitespace runs to single spaces; strip outer.
  def self.html_to_text(html)
    doc = Nokogiri::HTML(html)
    doc.css("script, style, nav, header, footer, aside, noscript, form").remove

    body = doc.css("body").first || doc
    text = body.text.gsub(/\s+/, " ").strip
    text
  end

  # -----------------------------------------------------------------
  # :pdf — Active Storage attachment opened to an IO, then extracted
  # via the extract_pdf_io helper from 4.5.
  # -----------------------------------------------------------------
  def self.extract_pdf(source)
    # Defensive: model validation should have caught this on save, but
    # an attached file could theoretically be purged between save and
    # extraction. Re-raise the historical error class so existing
    # IngestionJob error mapping (4.6) handles it as terminal.
    raise PdfNotYetWired,
          "KnowledgeSource ##{source.id} has kind: :pdf but no file attached" \
      unless source.file.attached?

    # `file.open` downloads the blob to a Tempfile (Disk backend → no
    # network; S3 backend → one GET), yields the IO, then unlinks the
    # temp on block exit. extract_pdf_io was ready in 4.5; this is
    # finally its first real caller.
    source.file.open { |io| extract_pdf_io(io) }
  end

  # PDF→text helper. Operates on an IO so 4.11 can pass the Active
  # Storage blob's open stream directly. Returns a Result the same
  # shape as extract_text / extract_url.
  #
  # NOT covered by 4.5 specs — a real PDF fixture lands in 4.11 with
  # the Active Storage glue.
  def self.extract_pdf_io(io)
    reader = PDF::Reader.new(io)
    text   = reader.pages.map(&:text).join("\n\n").strip
    raise EmptyResult, "PDF contains no extractable text" if text.empty?

    Result.new(
      text: text,
      metadata: { page_count: reader.page_count }
    )
  end
end
