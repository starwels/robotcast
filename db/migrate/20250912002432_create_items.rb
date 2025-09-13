class CreateItems < ActiveRecord::Migration[8.0]
  def change
    create_table :items do |t|
      t.references :edition, null: false, foreign_key: true, index: true

      t.string  :section_title,    null: false
      t.text    :url,              null: false
      t.integer :section_position, null: false
      t.jsonb   :bullets,          null: false, default: []
      t.jsonb   :extra,            null: false, default: {}
      t.datetime :published_at,    null: false

      t.timestamps
    end

    add_index :items, :section_position
    add_index :items, :published_at
    add_index :items, :bullets, using: :gin
    add_index :items, [:edition_id, :url], unique: true, name: :index_items_on_edition_id_and_url
  end
end
