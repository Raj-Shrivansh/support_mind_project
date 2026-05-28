require "rails_helper"

# Phase 4.2 — pgvector infrastructure smoke spec.
#
# Mirrors spec/initializers/ai_initializer_spec.rb (4.1) and
# spec/channels/action_cable_setup_spec.rb (3.1): no domain code is
# asserted here, only that the database has the `vector` extension
# enabled so 4.3's `vector(1536)` column type + `<=>` cosine operator
# are actually usable.
#
# If this spec goes red, STOP — likely causes:
#   - someone reverted EnablePgvector migration without re-applying
#   - docker-compose.yml's db image was swapped away from
#     `pgvector/pgvector:pg16` to a vanilla postgres image
#   - the test database was created from a stale schema dump that
#     pre-dates the EnablePgvector migration
RSpec.describe "pgvector extension" do
  it "is enabled in the test database" do
    extensions = ActiveRecord::Base.connection.select_values(
      "SELECT extname FROM pg_extension"
    )
    expect(extensions).to include("vector")
  end

  it "registers the `vector` type so 4.3's column migration can use it" do
    types = ActiveRecord::Base.connection.select_values(
      "SELECT typname FROM pg_type WHERE typname = 'vector'"
    )
    expect(types).to eq(["vector"])
  end
end
