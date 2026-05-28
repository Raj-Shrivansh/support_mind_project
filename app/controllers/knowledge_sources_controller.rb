# Phase 4.11 — Admin UI for KnowledgeSource.
#
# Org admins use this controller to upload + manage the documents
# that power the AI's retrieval. Three kinds (pdf via Active Storage
# attachment, url, text), one lifecycle (pending → processing →
# ready/failed driven by IngestionJob 4.6).
#
# Authorization shape mirrors TicketsController:
#   - authenticate_user! before_action (inherited from ApplicationController)
#   - policy_scope on the index — agents see the same list as admins
#     (read-only), but only the current tenant's sources
#   - authorize on every mutating action — KnowledgeSourcePolicy gates
#     create/destroy/reingest to org_admin (+ super_admin)
#   - verify_authorized + verify_policy_scoped after_actions for strictness
#
# Create flow: KnowledgeSource.create! (status: :pending by default)
# → enqueue IngestionJob.perform_later(source.id) immediately. The job
# transitions :pending → :processing → :ready/:failed asynchronously
# on the :ai Sidekiq queue. Admin sees the status badge update on
# refresh (the dashboard reload is fine — live updates via Turbo
# Streams are a Phase 9 polish).

class KnowledgeSourcesController < ApplicationController
  after_action :verify_authorized,    except: %i[index]
  after_action :verify_policy_scoped, only:   %i[index]

  before_action :set_source, only: %i[destroy reingest]

  def index
    @sources = policy_scope(KnowledgeSource).order(created_at: :desc)

    # Phase 4.5.7 — Pre-compute chunk counts in one query keyed by
    # source_id. Pre-4.5.7 the view called `source.document_chunks.size`
    # per card, firing one SELECT COUNT per source (N+1). With 50 sources
    # that's 50 round-trips on every index render. One GROUP BY query
    # is constant-cost regardless of source count.
    @chunk_counts = DocumentChunk
                      .where(knowledge_source_id: @sources.map(&:id))
                      .group(:knowledge_source_id)
                      .count
  end

  def new
    # Phase 4.5.7 — Tag the new record with Current.organization BEFORE
    # `authorize`. KnowledgeSourcePolicy#create? checks
    # `record_in_current_tenant?`; with no org set, that check returns
    # false → Pundit raises NotAuthorizedError → 403. Pre-4.5.7, org
    # admins literally couldn't open the new-source form in production.
    @source = KnowledgeSource.new(kind: :text, organization: Current.organization)
    authorize @source
  end

  def create
    @source = KnowledgeSource.new(source_params)
    @source.organization = Current.organization
    authorize @source

    if @source.save
      IngestionJob.perform_later(@source.id)
      redirect_to knowledge_sources_path,
                  notice: "Knowledge source created — ingestion started."
    else
      flash.now[:alert] = "Could not create knowledge source. Please check the form."
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    authorize @source
    @source.destroy!
    redirect_to knowledge_sources_path,
                notice: "Knowledge source deleted (chunks cascade-removed)."
  end

  def reingest
    authorize @source, :reingest?
    IngestionJob.perform_later(@source.id)
    redirect_to knowledge_sources_path,
                notice: "Re-ingestion enqueued — status will update shortly."
  end

  private

  def set_source
    # policy_scope here is belt-and-suspenders: KnowledgeSourcePolicy::Scope
    # restricts to Current.organization. `find` then raises
    # RecordNotFound for cross-tenant ids, surfacing as 404 (NOT 403) — the
    # IDOR-safe response shape from Phase 1.7.
    @source = policy_scope(KnowledgeSource).find(params[:id])
  end

  def source_params
    params.require(:knowledge_source).permit(:name, :kind, :source_url, :content, :file)
  end
end
