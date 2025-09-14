# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.0].define(version: 2025_09_14_002003) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "editions", force: :cascade do |t|
    t.string "source", null: false
    t.text "edition_url", null: false
    t.datetime "published_at", null: false
    t.datetime "fetched_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["edition_url"], name: "index_editions_on_edition_url", unique: true
    t.index ["published_at"], name: "index_editions_on_published_at"
  end

  create_table "episodes", force: :cascade do |t|
    t.bigint "edition_id", null: false
    t.string "title", null: false
    t.text "caption", default: ""
    t.text "intro", default: ""
    t.text "script", default: ""
    t.text "finish", default: ""
    t.string "audio_path"
    t.datetime "published_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["edition_id"], name: "index_episodes_on_edition_id"
  end

  create_table "items", force: :cascade do |t|
    t.bigint "edition_id", null: false
    t.string "section_title", null: false
    t.text "url", null: false
    t.integer "section_position", null: false
    t.jsonb "bullets", default: [], null: false
    t.jsonb "extra", default: {}, null: false
    t.datetime "published_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["bullets"], name: "index_items_on_bullets", using: :gin
    t.index ["edition_id", "url"], name: "index_items_on_edition_id_and_url", unique: true
    t.index ["edition_id"], name: "index_items_on_edition_id"
    t.index ["published_at"], name: "index_items_on_published_at"
    t.index ["section_position"], name: "index_items_on_section_position"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "episodes", "editions"
  add_foreign_key "items", "editions"
end
