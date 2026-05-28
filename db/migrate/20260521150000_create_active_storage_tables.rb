# Phase 4.11 — Active Storage tables.
#
# Standard Rails Active Storage schema (`bin/rails active_storage:install`
# generates this; written out manually here so all migrations are in git).
#
# Three tables:
#
#   active_storage_blobs           — one row per uploaded file (key, filename,
#                                    content_type, byte_size, checksum, metadata).
#                                    Lives in `config/storage.yml`-defined
#                                    backend (Disk in dev/test; S3 in Phase 8+).
#
#   active_storage_attachments     — polymorphic join: record_type +
#                                    record_id (e.g. "KnowledgeSource" + id)
#                                    ↔ blob_id. ONE attachment per name per
#                                    record (unique index on
#                                    (record_type, record_id, name, blob_id)).
#
#   active_storage_variant_records — image-variant tracking (resized images).
#                                    We don't ship image variants in Phase 4,
#                                    but the table is part of the standard
#                                    AS schema since Rails 6.1 and we want
#                                    forward compat.
#
# Used by Phase 4.11's KnowledgeSource: `has_one_attached :file` for
# kind: :pdf sources. The blob's IO is opened in TextExtractor.extract_pdf
# via `source.file.open { |io| extract_pdf_io(io) }`.

class CreateActiveStorageTables < ActiveRecord::Migration[7.2]
  def change
    create_table :active_storage_blobs do |t|
      t.string   :key,          null: false
      t.string   :filename,     null: false
      t.string   :content_type
      t.text     :metadata
      t.string   :service_name, null: false
      t.bigint   :byte_size,    null: false
      t.string   :checksum

      t.datetime :created_at, null: false

      t.index [:key], unique: true
    end

    create_table :active_storage_attachments do |t|
      t.string     :name,        null: false
      t.references :record,      null: false, polymorphic: true, index: false
      t.references :blob,        null: false

      t.datetime :created_at, null: false

      t.index [:record_type, :record_id, :name, :blob_id],
              name: "index_active_storage_attachments_uniqueness", unique: true
      t.foreign_key :active_storage_blobs, column: :blob_id
    end

    create_table :active_storage_variant_records do |t|
      t.belongs_to :blob,             null: false, index: false
      t.string     :variation_digest, null: false

      t.index [:blob_id, :variation_digest],
              name: "index_active_storage_variant_records_uniqueness", unique: true
      t.foreign_key :active_storage_blobs, column: :blob_id
    end
  end
end
