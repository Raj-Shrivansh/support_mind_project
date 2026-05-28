# frozen_string_literal: true

require "rails_helper"

# Phase 6.1 — Smoke specs for the GraphQL endpoint.
#
# Coverage at this sub-phase is intentionally tiny — we're proving the
# scaffolding works end-to-end:
#
#   * Schema boots without raising (load-order regression alarm).
#   * Schema knows about `Query.me` and `UserType` (catches accidental
#     removal of a field that other sub-phases will depend on).
#   * POST /graphql with a valid query + signed-in user returns 200 +
#     the expected JSON shape.
#   * POST /graphql with no auth returns the GraphQL-spec error shape
#     (NOT a Devise redirect to HTML).
#
# What this spec does NOT cover yet:
#   - JWT auth path (Phase 6.2)
#   - Cross-tenant IDOR (Phase 6.10 wrap spec — there's nothing
#     cross-tenant about `me` yet)
#   - Anything Pundit-related (no `authorized?` hooks ship in 6.1)

RSpec.describe "GraphQL API (Phase 6.1)", type: :request do
  let!(:org)  { create(:organization, slug: "gql-acme-#{SecureRandom.hex(3)}", name: "Acme") }
  let!(:user) { create(:user, organization: org, name: "Taylor Kim", email: "taylor@acme.test") }

  describe "schema introspection" do
    it "boots without raising (SDL serialization is the cheap full-load probe)" do
      expect { SupportMindSchema.to_definition }.not_to raise_error
    end

    it "exposes Query.me returning UserType" do
      me_field = SupportMindSchema.query.fields["me"]
      expect(me_field).to be_present
      expect(me_field.type.unwrap.graphql_name).to eq("User")
    end

    it "limits query depth to 10 (DoS defense)" do
      expect(SupportMindSchema.max_depth).to eq(10)
    end

    it "limits query complexity to 200 (DoS defense)" do
      expect(SupportMindSchema.max_complexity).to eq(200)
    end
  end

  describe "POST /graphql (authenticated)" do
    before { sign_in user }

    it "returns 200 with the current user's id, email, name, role" do
      post "/graphql", params: { query: "{ me { id email name role } }" }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["errors"]).to be_blank
      expect(json.dig("data", "me", "id")).to    eq(user.id.to_s)
      expect(json.dig("data", "me", "email")).to eq("taylor@acme.test")
      expect(json.dig("data", "me", "name")).to  eq("Taylor Kim")
      expect(json.dig("data", "me", "role")).to  eq(user.role) # the enum string ("agent" / "org_admin" / ...)
    end

    it "accepts variables as a JSON string (Apollo-client default)" do
      # `me` takes no arguments but the variables-string path needs
      # explicit coverage so the controller's prepare_variables doesn't
      # silently break for clients that always send a stringified blob.
      post "/graphql",
           params: { query: "{ me { id } }", variables: "{}" }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json.dig("data", "me", "id")).to eq(user.id.to_s)
    end

    it "rejects queries that exceed max_depth with a structured error" do
      # Introspection field chain — `__schema.types[].fields[].type.fields[]...`
      # validates against the spec (every link is a real GraphQL field)
      # but walks well past max_depth=10. Confirms the depth guard fires
      # BEFORE the resolver pipeline runs.
      deep = <<~GQL
        {
          __schema {
            queryType {
              fields {
                type {
                  fields {
                    type {
                      fields {
                        type {
                          fields {
                            type {
                              fields {
                                name
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      GQL

      post "/graphql", params: { query: deep }

      expect(response).to have_http_status(:ok)
      json = JSON.parse(response.body)
      expect(json["errors"]).to be_present
      expect(json["errors"].first["message"]).to match(/exceeds max depth/i)
    end
  end

  describe "POST /graphql (unauthenticated)" do
    it "returns a JSON error (NOT an HTML redirect to /sign_in)" do
      post "/graphql", params: { query: "{ me { id } }" }

      # Unauthenticated → 401 with the GraphQL-spec error envelope.
      expect(response).to have_http_status(:unauthorized)
      expect(response.content_type).to start_with("application/json")

      json = JSON.parse(response.body)
      expect(json["errors"]).to be_present
      expect(json["errors"].first["message"]).to match(/Authentication required/)
      expect(json["errors"].first.dig("extensions", "code")).to eq("UNAUTHENTICATED")
    end
  end
end
