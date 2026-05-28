require "rails_helper"

# Phase 4.5 — TextExtractor specs.
#
# URL extraction is fully covered with WebMock stubs (never hits real
# network). Text extraction is trivially covered (identity). PDF
# extraction is deliberately NOT integration-tested in 4.5 — the
# `extract_pdf_io` helper is ready, but a real PDF fixture + Active
# Storage glue lands in 4.11 where the round-trip can be verified
# end-to-end.

RSpec.describe TextExtractor do
  let(:org) { create(:organization, slug: "te-#{SecureRandom.hex(3)}") }

  after { Current.reset }

  describe ".call(text source)" do
    it "returns the content directly with empty metadata" do
      Current.organization = org
      source = create(:knowledge_source, :text,
                      organization: org,
                      content:      "Our return policy is 30 days.")

      result = TextExtractor.call(source)

      expect(result).to be_a(TextExtractor::Result)
      expect(result.text).to eq("Our return policy is 30 days.")
      expect(result.metadata).to eq({})
    end

    it "raises EmptyResult on whitespace-only content" do
      Current.organization = org
      # The :text trait requires non-empty content via validations, so we
      # create with valid content then mutate to whitespace via
      # update_columns (bypassing validation) to simulate the
      # "effectively empty" case TextExtractor must reject.
      source = create(:knowledge_source, :text, organization: org, content: "real content")
      source.update_columns(content: "   ")
      expect { TextExtractor.call(source) }.to raise_error(TextExtractor::EmptyResult)
    end
  end

  describe ".call(url source)" do
    let(:url)    { "https://help.example.com/returns" }
    let(:source) do
      Current.organization = org
      create(:knowledge_source, :url, organization: org, source_url: url)
    end

    it "fetches the URL, strips HTML, returns body text with HTTP metadata" do
      stub_request(:get, url).to_return(
        status:  200,
        body:    "<html><head><title>x</title><style>.foo{}</style></head><body><nav>menu</nav><p>Returns within 30 days.</p><footer>cc</footer></body></html>",
        headers: { "Content-Type" => "text/html; charset=utf-8" }
      )

      result = TextExtractor.call(source)

      expect(result.text).to eq("Returns within 30 days.")
      expect(result.metadata[:http_status]).to  eq(200)
      expect(result.metadata[:content_type]).to include("text/html")
      expect(result.metadata[:fetched_at]).to   be_present
    end

    it "drops <script>, <style>, <nav>, <header>, <footer>, <aside>, <noscript>, <form>" do
      stub_request(:get, url).to_return(
        status:  200,
        body:    <<~HTML,
          <html><body>
            <header>Header noise</header>
            <nav>Nav noise</nav>
            <aside>Aside noise</aside>
            <script>console.log('x')</script>
            <style>p{color:red}</style>
            <form>Form noise</form>
            <p>Real content here.</p>
            <footer>Footer noise</footer>
            <noscript>Noscript noise</noscript>
          </body></html>
        HTML
        headers: { "Content-Type" => "text/html" }
      )

      result = TextExtractor.call(source)

      expect(result.text).to eq("Real content here.")
    end

    it "raises UnreachableSource on 4xx" do
      stub_request(:get, url).to_return(status: 404, body: "Not Found")
      expect { TextExtractor.call(source) }
        .to raise_error(TextExtractor::UnreachableSource, /HTTP 404/)
    end

    it "raises UnreachableSource on 5xx" do
      stub_request(:get, url).to_return(status: 503, body: "")
      expect { TextExtractor.call(source) }
        .to raise_error(TextExtractor::UnreachableSource, /HTTP 503/)
    end

    it "raises UnreachableSource on network timeout" do
      stub_request(:get, url).to_timeout
      expect { TextExtractor.call(source) }
        .to raise_error(TextExtractor::UnreachableSource)
    end

    # Production-bug guard: the rescue list was previously too narrow — SSL
    # errors / unreachable-host Errno / Zlib errors leaked out as their raw
    # class, which bypassed IngestionJob's "TextExtractor::Error → terminal
    # fail" mapping. The source then stuck in :processing while Sidekiq
    # retried 5x and died. The broadened rescue maps these too.
    it "maps OpenSSL::SSL::SSLError to UnreachableSource (bad TLS cert)" do
      stub_request(:get, url).to_raise(OpenSSL::SSL::SSLError.new("cert verify failed"))
      expect { TextExtractor.call(source) }
        .to raise_error(TextExtractor::UnreachableSource, /SSLError/)
    end

    it "maps unreachable-host Errno (SystemCallError) to UnreachableSource" do
      stub_request(:get, url).to_raise(Errno::EHOSTUNREACH.new("No route to host"))
      expect { TextExtractor.call(source) }
        .to raise_error(TextExtractor::UnreachableSource, /EHOSTUNREACH/)
    end

    it "raises EmptyResult on a 200 with no extractable text" do
      stub_request(:get, url).to_return(
        status:  200,
        body:    "<html><body><script>alert(1)</script></body></html>",
        headers: { "Content-Type" => "text/html" }
      )
      expect { TextExtractor.call(source) }.to raise_error(TextExtractor::EmptyResult)
    end
  end

  describe ".call(pdf source)" do
    # Phase 4.11 — pdf path is now wired via Active Storage. Real PDF
    # parsing is exercised end-to-end in the request spec (full
    # upload → ingest flow); here we stub PDF::Reader to verify the
    # extractor's piping (file.open → extract_pdf_io) without
    # needing a real fixture PDF.
    let(:pdf_source) do
      Current.organization = org
      ks = build(:knowledge_source, :pdf, organization: org, name: "manual")
      ks.file.attach(io: StringIO.new("%PDF-1.4 fake bytes"),
                     filename: "manual.pdf", content_type: "application/pdf")
      ks.save!
      ks
    end

    it "raises PdfNotYetWired when the file attachment is missing" do
      Current.organization = org
      ks = build(:knowledge_source, :pdf, organization: org, name: "no file")
      # Bypass the model validation that requires the attachment so we
      # can test the extractor's defensive guard.
      ks.save(validate: false)
      expect { TextExtractor.call(ks) }.to raise_error(TextExtractor::PdfNotYetWired, /no file attached/)
    end

    it "calls extract_pdf_io on the attached blob's IO and returns a Result" do
      fake_reader = instance_double(PDF::Reader)
      fake_page   = instance_double(PDF::Reader::Page, text: "Extracted PDF body text.")
      allow(PDF::Reader).to receive(:new).and_return(fake_reader)
      allow(fake_reader).to receive(:pages).and_return([fake_page])
      allow(fake_reader).to receive(:page_count).and_return(1)

      result = TextExtractor.call(pdf_source)

      expect(result).to be_a(TextExtractor::Result)
      expect(result.text).to               eq("Extracted PDF body text.")
      expect(result.metadata[:page_count]).to eq(1)
    end
  end
end
