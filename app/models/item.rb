# app/models/techpresso_item.rb
class Item < ApplicationRecord
  belongs_to :edition

  validates :section_title, :section_link, :url, :section_position, :published_at, presence: true
end
