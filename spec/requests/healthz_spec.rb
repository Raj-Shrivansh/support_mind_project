# Smoke test — proves the entire test harness works end-to-end:
#   - Rails boots in :test env
#   - Test DB is set up
#   - Redis is reachable
#   - The health endpoint returns the contract we expect
#
# Lives in spec/requests/ → RSpec auto-infers `type: :request`,
# giving us `get`, `post`, etc. against the real router.

require "rails_helper"

RSpec.describe "GET /healthz" do
  it "responds 200 with status ok when DB and Redis are reachable" do
    get "/healthz"

    expect(response).to have_http_status(:ok)
    expect(response.content_type).to start_with("application/json")

    body = JSON.parse(response.body)
    expect(body["status"]).to eq("ok")
    expect(body["checks"]).to eq("db" => true, "redis" => true)
    expect(body["time"]).to be_present
  end
end
