class CreateEpisodes < ActiveRecord::Migration[8.0]
  def change
    create_table :episodes do |t|
      t.references :edition, null: false, foreign_key: true

      t.string   :title, null: false
      t.text     :caption,    default: ""  # resumo + links
      t.text     :intro,      default: ""  # fala inicial
      t.text     :script,     default: ""  # roteiro completo
      t.text     :finish,     default: ""  # fala final
      t.string   :audio_path
      t.datetime :published_at

      t.timestamps
    end
  end
end
