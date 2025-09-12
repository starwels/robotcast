class SaveItem
  def call(edition:, item_hash:)
    attrs = {
      edition_id:       edition.id,
      section_title:    item_hash[:section_title],
      url:              item_hash[:url],                 # único campo
      section_position: item_hash.dig(:extra, :section_position) || item_hash[:section_position],
      bullets:          item_hash[:bullets],
      extra:            item_hash[:extra],
      published_at:     item_hash[:published_at] || edition.published_at
    }

    # upsert por edição+url para evitar duplicatas
    Item.upsert(attrs, unique_by: :index_items_on_edition_id_and_url)
  end
end
