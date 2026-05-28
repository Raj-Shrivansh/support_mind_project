# Phase 4.2 — Enable the pgvector Postgres extension.
#
# The image we run (`pgvector/pgvector:pg16` in docker-compose.yml) bundles
# the extension's shared library; this migration calls `CREATE EXTENSION
# vector` so the cluster actually exposes the `vector` column type +
# `<=>` cosine-distance operator.
#
# Once enabled:
#   - 4.3's DocumentChunk migration can use `vector(1536)` column type.
#   - HNSW indexes (`vector_cosine_ops`) become available.
#   - Specs can do `SELECT * FROM pg_extension WHERE extname='vector'`
#     to assert availability (see spec/db/pgvector_extension_spec.rb).
#
# Safe in production: `enable_extension` is idempotent (Rails maps it to
# `CREATE EXTENSION IF NOT EXISTS`), so re-running this migration on a
# DB where pgvector is already enabled is a no-op.
class EnablePgvector < ActiveRecord::Migration[7.2]
  def change
    enable_extension :vector
  end
end
