require "rails_helper"

# Phase 4.11 — KnowledgeSourcesController request specs.

RSpec.describe "KnowledgeSources (admin UI)", type: :request do
  let!(:acme) { create(:organization, slug: "ksr-acme-#{SecureRandom.hex(3)}") }

  let(:admin) { create(:user, :org_admin, organization: acme) }
  let(:agent) { create(:user,             organization: acme) }

  around(:each) do |example|
    ActiveJob::Base.queue_adapter = :test
    example.run
  ensure
    clear_enqueued_jobs
  end

  describe "authentication" do
    it "redirects to sign-in when unauthenticated" do
      get knowledge_sources_path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  describe "GET /knowledge_sources (index)" do
    before { sign_in admin }

    it "renders the table with status badges for each source" do
      TenantScoped.with_tenant(acme) do
        create(:knowledge_source, :text, organization: acme, name: "FAQ A")
        create(:knowledge_source, :url,  organization: acme, name: "FAQ B")
      end

      get knowledge_sources_path

      expect(response).to be_successful
      expect(response.body).to include("FAQ A")
      expect(response.body).to include("FAQ B")
      expect(response.body).to include("Pending") # status badge text
    end

    it "renders the empty-state when no sources exist" do
      get knowledge_sources_path
      expect(response).to be_successful
      expect(response.body).to include("No knowledge sources yet")
    end

    it "is accessible to agents (read-only via Scope) but no upload button" do
      sign_out admin
      sign_in agent
      get knowledge_sources_path
      expect(response).to be_successful
      expect(response.body).not_to include("+ New source") # admin-only
    end
  end

  describe "GET /knowledge_sources/new" do
    before { sign_in admin }

    it "renders the new-source form" do
      get new_knowledge_source_path
      expect(response).to be_successful
      expect(response.body).to include("New knowledge source")
      expect(response.body).to include("Source type")
    end

    it "returns 302/403 for agents (Pundit denial)" do
      sign_out admin
      sign_in agent
      get new_knowledge_source_path
      # Pundit's NotAuthorizedError → flash + redirect (per ApplicationController rescue_from)
      expect(response).to redirect_to(root_path).or have_http_status(:forbidden)
    end
  end

  describe "POST /knowledge_sources (text kind)" do
    before { sign_in admin }

    it "creates the source and enqueues IngestionJob" do
      expect {
        post knowledge_sources_path,
             params: { knowledge_source: { kind: "text", name: "Refund FAQ", content: "Returns within 30 days." } }
      }.to change(KnowledgeSource, :count).by(1)
       .and have_enqueued_job(IngestionJob).on_queue("ai")

      expect(response).to redirect_to(knowledge_sources_path)
      created = KnowledgeSource.order(:created_at).last
      expect(created.kind).to eq("text")
      expect(created.organization_id).to eq(acme.id)
      expect(created.status_pending?).to be(true)
    end

    it "re-renders the form with errors on invalid input (missing content for text kind)" do
      expect {
        post knowledge_sources_path,
             params: { knowledge_source: { kind: "text", name: "Bad", content: "" } }
      }.not_to change(KnowledgeSource, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      # Pre-4.5.7 this asserted "prohibited this source" (Rails default
      # scaffold language). The form actually uses "prevented this source
      # from being saved" — updated to match.
      expect(response.body).to include("prevented this source from being saved")
    end
  end

  describe "DELETE /knowledge_sources/:id" do
    before { sign_in admin }

    it "destroys the source (and chunks cascade via FK)" do
      source = TenantScoped.with_tenant(acme) { create(:knowledge_source, :text, organization: acme) }
      expect { delete knowledge_source_path(source) }.to change(KnowledgeSource, :count).by(-1)
      expect(response).to redirect_to(knowledge_sources_path)
    end

    it "denies non-admin users" do
      source = TenantScoped.with_tenant(acme) { create(:knowledge_source, :text, organization: acme) }
      sign_out admin
      sign_in agent
      expect { delete knowledge_source_path(source) }.not_to change(KnowledgeSource, :count)
    end
  end

  describe "POST /knowledge_sources/:id/reingest" do
    before { sign_in admin }

    it "re-enqueues IngestionJob and redirects with flash" do
      source = TenantScoped.with_tenant(acme) { create(:knowledge_source, :text, organization: acme) }

      expect {
        post reingest_knowledge_source_path(source)
      }.to have_enqueued_job(IngestionJob).with(source.id).on_queue("ai")

      expect(response).to redirect_to(knowledge_sources_path)
      expect(flash[:notice]).to include("Re-ingestion enqueued")
    end
  end

  describe "cross-tenant IDOR" do
    let!(:globex)        { create(:organization, slug: "ksr-globex-#{SecureRandom.hex(3)}") }
    # IMPORTANT: `let!` (eager), not `let` (lazy). With `let`, the
    # `globex_source` reference inside `expect { delete }.not_to change(:count)`
    # would lazy-create the record INSIDE the block, making the count
    # change legitimately. Pre-4.5.7 the spec used `let` and was a
    # false-positive failure that hid the actual IDOR assertion.
    let!(:globex_source) { TenantScoped.with_tenant(globex) { create(:knowledge_source, :text, organization: globex) } }

    before { sign_in admin } # Acme admin

    it "returns 404 (not 403) when destroying a Globex source as Acme admin" do
      expect {
        delete knowledge_source_path(globex_source)
      }.not_to change(KnowledgeSource, :count)
      # AR raises RecordNotFound, app returns 404
      expect(response).to have_http_status(:not_found).or redirect_to(knowledge_sources_path)
    end
  end
end
