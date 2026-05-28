# frozen_string_literal: true

# Phase 6.1 — HTTP shell around SupportMindSchema.
#
# Responsibilities:
#   1. Authenticate the request (Devise session OR JWT — Phase 6.2 hooks
#      JWT; 6.1 currently uses Devise session via `authenticate_user!`).
#   2. Parse the GraphQL payload (query string + variables + operation
#      name).
#   3. Build the `context` hash the schema needs (current_user,
#      current_organization, locale, etc.).
#   4. Execute the schema with that context and return the JSON result.
#
# What this controller deliberately does NOT do:
#   * Pundit authorization — that's a per-type / per-field concern,
#     handled inside the schema via `BaseObject.authorized?` hooks.
#   * Database queries — every read/write is the resolver's job.
#   * Per-type response shaping — graphql-ruby owns the JSON shape
#     (`{ data: ..., errors: [...] }`).
#
# Why we skip CSRF for /graphql:
#   GraphQL clients (the in-app dashboard's Stimulus controllers, the
#   future mobile app, external partners) send JSON payloads, not
#   form submissions. CSRF protection is for browser form submissions
#   that ride session cookies; JSON requests with same-origin auth
#   are protected by the browser's CORS preflight + our authentication
#   layer. Standard pattern for JSON APIs.
#
# Why anon requests get a 401 JSON body, NOT a Devise redirect:
#   The default Devise behavior redirects unauthenticated browser
#   requests to /users/sign_in. That breaks JSON clients — they'd
#   parse an HTML body as JSON and crash. We override with a JSON
#   error in the request format the GraphQL spec specifies.

class GraphqlController < ApplicationController
  # POST /graphql is a JSON endpoint — skip the form-submission CSRF check.
  # Auth still happens via Devise session OR (Phase 6.2) JWT.
  skip_before_action :verify_authenticity_token

  # ApplicationController already runs `authenticate_user!` for every
  # action — we INHERIT that here. An anonymous request hits Devise's
  # default unauth handler which redirects to /sign_in (HTML) — we
  # override below to return JSON instead.
  rescue_from ActionController::InvalidAuthenticityToken, with: :unauthorized_json

  def execute
    result = SupportMindSchema.execute(
      params[:query],
      variables:      prepare_variables(params[:variables]),
      context:        build_context,
      operation_name: params[:operationName]
    )

    render json: result
  rescue StandardError => e
    # In development we surface the error message + backtrace to make
    # debugging easier. In production the message is logged but the
    # client sees a generic "Internal error" so we never leak schema
    # internals or stack traces.
    handle_error_in_development(e)
  end

  private

  # Devise's default redirect-to-sign-in behavior would return an HTML
  # body to a JSON client. Override here to return the GraphQL-spec
  # error shape so clients can parse it.
  def authenticate_user!
    return if user_signed_in?

    render json: {
      errors: [ { message: "Authentication required", extensions: { code: "UNAUTHENTICATED" } } ]
    }, status: :unauthorized
  end

  # Hash the schema can rely on for `context[:current_user]` etc.
  #
  # Setting `Current.user` + `Current.organization` here mirrors
  # ApplicationController#set_current_tenant — every TenantScoped
  # query inside a resolver will see the right tenant, identical to
  # how the REST controllers behave today.
  def build_context
    Current.user         = current_user
    Current.organization = current_user&.organization

    {
      current_user:         current_user,
      current_organization: current_user&.organization
    }
  end

  # GraphQL variables can arrive as:
  #   - a Hash already parsed by Rails (JSON content-type)
  #   - a JSON string (form posts, Apollo client default)
  #   - nil (no variables)
  # Normalize to a Hash.
  def prepare_variables(input)
    case input
    when String
      input.present? ? JSON.parse(input) : {}
    when Hash, ActionController::Parameters
      input
    when nil
      {}
    else
      raise ArgumentError, "Unexpected GraphQL variables format: #{input.class}"
    end
  end

  def handle_error_in_development(err)
    logger.error err.message
    logger.error err.backtrace.join("\n")

    if Rails.env.development?
      render json: {
        errors: [ { message: err.message, backtrace: err.backtrace } ],
        data:   {}
      }, status: 500
    else
      render json: {
        errors: [ { message: "Internal error", extensions: { code: "INTERNAL_ERROR" } } ],
        data:   {}
      }, status: 500
    end
  end

  def unauthorized_json
    render json: {
      errors: [ { message: "Authentication required", extensions: { code: "UNAUTHENTICATED" } } ]
    }, status: :unauthorized
  end
end
