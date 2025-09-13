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

ActiveRecord::Schema[8.0].define(version: 2025_09_12_020446) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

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

  add_foreign_key "episodes", "editions"
  add_foreign_key "items", "editions"
end
