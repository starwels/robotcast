class CreateTechpressoEditions < ActiveRecord::Migration[8.0]
  def change
    create_table :editions do |t|
      t.string   :source,       null: false
      t.text     :edition_url,  null: false
      t.datetime :published_at, null: false
      t.datetime :fetched_at,   null: false, default: -> { "CURRENT_TIMESTAMP" }

      t.timestamps
    end
    add_index :editions, :edition_url, unique: true
    add_index :editions, :published_at
  end
end
