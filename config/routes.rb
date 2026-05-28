Rails.application.routes.draw do
  # ---------------------------------------------------------------------------
  # Health & PWA
  # ---------------------------------------------------------------------------
  get "up"      => "rails/health#show", as: :rails_health_check
  get "healthz" => "health#show",       as: :healthz

  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
  get "manifest"       => "rails/pwa#manifest",        as: :pwa_manifest

  # ---------------------------------------------------------------------------
  # Devise (web — session cookies)
  # ---------------------------------------------------------------------------
  devise_for :users, controllers: {
    registrations: "users/registrations",
    sessions:      "users/sessions",
    passwords:     "users/passwords"
  }

  # ---------------------------------------------------------------------------
  # JSON API (JWT-authenticated)
  # ---------------------------------------------------------------------------
  # /api/v1/auth/login is in devise-jwt's `dispatch_requests` — when a User
  # successfully authenticates here, devise-jwt auto-attaches a freshly
  # minted JWT to the response's `Authorization: Bearer <token>` header.
  # /api/v1/auth/logout is in `revocation_requests` — rotating the user's
  # jti effectively invalidates every prior token for that user.
  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      devise_scope :user do
        post   "auth/login",  to: "auth#create",  as: :user_login
        delete "auth/logout", to: "auth#destroy", as: :user_logout
      end

      get "me", to: "me#show", as: :me

      # Users — index + show only in Phase 1.7. Create/update/destroy arrive
      # in Phase 2 along with the admin team-management UI. Listed users are
      # filtered by UserPolicy::Scope (own org for agent/org_admin; all for
      # super_admin); `show` is double-protected by policy_scope + authorize.
      resources :users, only: %i[index show]

      namespace :widget do
        post "sessions", to: "sessions#create", as: :session
        get  "ping",     to: "ping#show",       as: :ping

        # Phase 2.4 — visitor-scoped chat surface.
        #
        # POST /conversations              → start/resume this visitor's thread
        # POST /conversations/:id/messages → visitor posts a message
        # GET  /conversations/:id/messages → visitor loads the thread (cursor)
        #
        # No :show or :index on conversations — the widget keeps one thread id
        # in localStorage; if it forgets, it calls POST /conversations to
        # resume (idempotent via ConversationStarter). No need for a list.
        resources :conversations, only: %i[create] do
          resources :messages, only: %i[create index]
        end
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Agent dashboard (web — session-cookie auth via Devise)
  # ---------------------------------------------------------------------------
  # Phase 2.6 adds:
  #   /conversations           → index (filtered list)
  #   /conversations/:id       → show (thread view)
  #   /conversations/:id/close, /snooze, /reopen → state transitions
  #   /conversations/:id/escalate                → create a Ticket
  #   /conversations/:id/messages (POST)         → agent posts a reply
  #
  # No JSON shape here — these are session-authenticated HTML+Turbo Frame
  # endpoints. The widget's JSON endpoints (Phase 2.4) live under /api/v1/widget.
  resources :conversations, only: %i[index show] do
    member do
      patch :close
      patch :snooze
      patch :reopen
      post  :escalate
    end

    resources :messages, only: %i[create], controller: "conversation_messages"
  end

  # Phase 2.7 — Tickets UI.
  #   /tickets               → index (filtered list)
  #   /tickets/:id           → show (workflow detail + embedded thread)
  #   /tickets/:id/transition?to=resolved  → state machine driver
  #   /tickets/:id/assign?user_id=...      → ownership
  #   /tickets/:id/unassign
  resources :tickets, only: %i[index show] do
    member do
      patch :transition
      patch :assign
      patch :unassign
    end
  end

  # Phase 5.4 — Customer VIP flag (admin-only).
  #   /customers/:id/mark_vip    → flip vip = true  (org_admin)
  #   /customers/:id/unmark_vip  → flip vip = false (org_admin)
  # No #index / #show / #update yet — a real Customers admin UI is a
  # future phase. These two member routes are enough to surface the
  # toggle button on the conversation sidebar.
  resources :customers, only: [] do
    member do
      patch :mark_vip
      patch :unmark_vip
    end
  end

  # Phase 4.11 — Knowledge sources (admin upload UI).
  #   /knowledge_sources             → index (table w/ status badges)
  #   /knowledge_sources/new         → upload form (kind picker)
  #   /knowledge_sources             → create (POST, enqueues IngestionJob)
  #   /knowledge_sources/:id         → destroy (cascades chunks via FK)
  #   /knowledge_sources/:id/reingest → re-run IngestionJob on existing src
  resources :knowledge_sources, only: %i[index new create destroy] do
    member { post :reingest }
  end

  # ---------------------------------------------------------------------------
  # Phase 6.1 — GraphQL API.
  # ---------------------------------------------------------------------------
  # Single endpoint. GraphQL versions schemas additively (not via URLs),
  # so this is intentionally outside /api/v1/. Auth flows through
  # GraphqlController which uses Devise session today and adds JWT in 6.2.
  post "/graphql", to: "graphql#execute"

  # Phase 5.8 — EscalationRule admin UI (org_admin only for mutations;
  # agents get read-only index/show via EscalationRulePolicy from 5.2).
  #
  #   /escalation_rules            → index (card grid, trigger + action badges)
  #   /escalation_rules/new        → create form (trigger picker w/ Stimulus)
  #   /escalation_rules            → create (POST)
  #   /escalation_rules/:id        → show (read-only detail; agents allowed)
  #   /escalation_rules/:id/edit   → edit form (org_admin only)
  #   /escalation_rules/:id        → PATCH update / DELETE destroy
  #   /escalation_rules/:id/toggle → flip `active` without leaving the index
  #     (one-click on/off — common admin UX for boolean state).
  resources :escalation_rules do
    member { patch :toggle }
  end

  # ---------------------------------------------------------------------------
  # Dev-only mail viewer
  # ---------------------------------------------------------------------------
  if Rails.env.development?
    mount LetterOpenerWeb::Engine, at: "/letter_opener"
  end

  # ---------------------------------------------------------------------------
  # Root routing
  # ---------------------------------------------------------------------------
  authenticated :user do
    root to: "dashboard#show", as: :authenticated_root
  end

  # Phase 4.5.2 — public marketing landing page.
  #
  # Unauthenticated users hit `/` and see the marketing site (nav,
  # hero, pricing, etc.) with "Sign in" / "Start free" links routing
  # to Devise. Authenticated users hit `/` and the `authenticated :user`
  # block above wins, sending them to the dashboard instead.
  #
  # Pre-4.5.2 this was `redirect("/users/sign_in")` — an instant 302
  # for everyone, no way to land prospects on a public page.
  root to: "marketing#show"
end
