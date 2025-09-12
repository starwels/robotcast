# app/models/techpresso_edition.rb
class Edition < ApplicationRecord
  has_many :items, dependent: :destroy

  validates :edition_url, presence: true, uniqueness: true
  validates :published_at, presence: true

  scope :recent, -> { order(published_at: :desc) }
end
