class Episode < ApplicationRecord
  belongs_to :edition

  has_one_attached :audio

  validates :title,  presence: true
  validates :script, presence: true
end
