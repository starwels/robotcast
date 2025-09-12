class Episode < ApplicationRecord
  belongs_to :edition

  validates :title,  presence: true
  validates :script, presence: true
end
