require "rails_helper"

# Phase 4.2 — KnowledgeSource model specs.
#
# Covers the structural shell shipped in 4.2: associations, enums,
# validations (including the conditional payload-by-kind rules), and
# the TenantScoped guarantees inherited from §1.5.
#
# What's NOT tested here (deferred):
#   - has_many :document_chunks → 4.3
#   - has_one_attached :file    → 4.11
#   - Lifecycle methods (start_processing!, mark_ready!, fail!) → 4.6
#   - Cross-tenant retrieval IDOR → 4.7 + 4.12 (the wrap spec)
RSpec.describe KnowledgeSource, type: :model do
  let(:org) { create(:organization, slug: "ks-acme-#{SecureRandom.hex(3)}") }

  after { Current.reset }

  describe "associations" do
    it "belongs to organization" do
      expect(KnowledgeSource.reflect_on_association(:organization).macro).to eq(:belongs_to)
    end

    it "has many document_chunks (Phase 4.3 — cascade is FK-side, not dependent:)" do
      expect(KnowledgeSource.reflect_on_association(:document_chunks).macro).to eq(:has_many)
    end
  end

  describe "enums" do
    it "defines kind with the locked integer mapping + prefix" do
      Current.organization = org
      source = create(:knowledge_source, organization: org)
      expect(KnowledgeSource.kinds).to eq("pdf" => 0, "url" => 1, "text" => 2)
      expect(source).to respond_to(:kind_pdf?, :kind_url?, :kind_text?)
    end

    it "defines status with the locked lifecycle mapping + prefix" do
      Current.organization = org
      source = create(:knowledge_source, organization: org)
      expect(KnowledgeSource.statuses).to eq(
        "pending" => 0, "processing" => 1, "ready" => 2, "failed" => 3
      )
      expect(source).to respond_to(
        :status_pending?, :status_processing?, :status_ready?, :status_failed?
      )
    end

    it "defaults to status=:pending on create" do
      Current.organization = org
      source = KnowledgeSource.new(organization: org, kind: :text, name: "x", content: "hi")
      source.save!
      expect(source.status_pending?).to be(true)
    end
  end

  describe "validations" do
    it "requires a name (1..200 chars)" do
      Current.organization = org
      blank = build(:knowledge_source, :text, organization: org, name: nil)
      huge  = build(:knowledge_source, :text, organization: org, name: "x" * 201)
      expect(blank).not_to be_valid
      expect(huge).not_to  be_valid
      expect(blank.errors[:name]).to be_present
    end

    it "requires a kind" do
      Current.organization = org
      s = build(:knowledge_source, organization: org)
      s.kind = nil
      expect(s).not_to be_valid
      expect(s.errors[:kind]).to be_present
    end

    context "when kind=:url" do
      it "requires source_url and validates http(s) prefix" do
        Current.organization = org
        no_url  = build(:knowledge_source, :url, organization: org, source_url: nil)
        bad_url = build(:knowledge_source, :url, organization: org, source_url: "ftp://x.com")
        good    = build(:knowledge_source, :url, organization: org, source_url: "https://x.com")
        expect(no_url).not_to  be_valid
        expect(bad_url).not_to be_valid
        expect(good).to        be_valid
      end
    end

    context "when kind=:text" do
      it "requires non-empty content" do
        Current.organization = org
        no_content = build(:knowledge_source, :text, organization: org, content: nil)
        empty      = build(:knowledge_source, :text, organization: org, content: "")
        good       = build(:knowledge_source, :text, organization: org, content: "hello")
        expect(no_content).not_to be_valid
        expect(empty).not_to      be_valid
        expect(good).to           be_valid
      end
    end

    context "when kind=:pdf" do
      # Phase 4.11 — the attachment validation now lives on the model.
      # Bare pdf rows (no file attached) are NO LONGER valid.
      it "requires an attached file for pdf sources" do
        Current.organization = org
        bare_pdf = build(:knowledge_source, :pdf, organization: org)
        expect(bare_pdf).not_to be_valid
        expect(bare_pdf.errors[:file].join).to include("uploaded")
      end

      it "rejects a non-PDF content_type" do
        Current.organization = org
        ks = build(:knowledge_source, :pdf, organization: org)
        ks.file.attach(io: StringIO.new("plaintext bytes"),
                       filename: "fake.txt",
                       content_type: "text/plain")
        expect(ks).not_to be_valid
        expect(ks.errors[:file].join).to include("PDF")
      end

      it "is valid when a proper PDF blob is attached" do
        Current.organization = org
        ks = build(:knowledge_source, :pdf, organization: org)
        ks.file.attach(io: StringIO.new("%PDF-1.4 fake pdf bytes"),
                       filename: "manual.pdf",
                       content_type: "application/pdf")
        expect(ks).to be_valid
      end
    end
  end

  describe "TenantScoped guarantees (inherited from §1.5)" do
    it "auto-fills organization_id from Current.organization on create" do
      Current.organization = org
      source = KnowledgeSource.new(kind: :text, name: "auto", content: "ok")
      source.save!
      expect(source.organization_id).to eq(org.id)
    end

    it "raises CrossTenantWrite when saving with mismatched organization_id" do
      other = create(:organization, slug: "ks-other-#{SecureRandom.hex(3)}")
      Current.organization = org
      source = build(:knowledge_source, :text, organization: other)
      expect { source.save! }.to raise_error(TenantScoped::CrossTenantWrite)
    end

    it "for_current_tenant scopes to the current org" do
      mine    = TenantScoped.with_tenant(org)     { create(:knowledge_source, :text, organization: org) }
      others  = create(:organization, slug: "ks-other2-#{SecureRandom.hex(3)}")
      _theirs = TenantScoped.with_tenant(others)  { create(:knowledge_source, :text, organization: others) }

      Current.organization = org
      expect(KnowledgeSource.for_current_tenant).to contain_exactly(mine)
    end
  end

  describe "metadata column" do
    it "defaults to an empty hash" do
      Current.organization = org
      source = create(:knowledge_source, :text, organization: org)
      expect(source.metadata).to eq({})
    end
  end

  describe "lifecycle methods (Phase 4.6)" do
    let(:source) do
      Current.organization = org
      create(:knowledge_source, :text, organization: org)
    end

    describe "#start_processing!" do
      it "transitions pending → processing and clears any prior error_message" do
        source.update!(error_message: "from a previous failure")
        source.start_processing!
        expect(source.status_processing?).to be(true)
        expect(source.error_message).to      be_nil
      end
    end

    describe "#mark_ready!" do
      it "sets status :ready + processed_at, and merges metadata" do
        source.start_processing!
        source.mark_ready!(metadata: { http_status: 200 })

        expect(source.status_ready?).to be(true)
        expect(source.processed_at).to  be_within(2.seconds).of(Time.current)
        expect(source.metadata).to      include("http_status" => 200)
        expect(source.error_message).to be_nil
      end

      it "preserves existing metadata keys when none are passed" do
        source.update!(metadata: { "manual_tag" => "important" })
        source.mark_ready!
        expect(source.metadata).to include("manual_tag" => "important")
      end
    end

    describe "#fail!" do
      it "transitions to :failed with the truncated reason and a timestamp" do
        long_reason = "x" * 1500
        source.fail!(reason: long_reason)

        expect(source.status_failed?).to     be(true)
        expect(source.error_message.length).to eq(1000)
        expect(source.processed_at).to       be_within(2.seconds).of(Time.current)
      end
    end
  end
end
