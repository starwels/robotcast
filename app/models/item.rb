# app/models/techpresso_item.rb
class Item < ApplicationRecord
  belongs_to :edition

  validates :section_title, :url, :section_position, :published_at, presence: true
  validates :edition_id, uniqueness: { scope: :url }
end
