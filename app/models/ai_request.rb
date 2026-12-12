class AiRequest < ApplicationRecord
  KINDS = %w[entry_suggestion client_summary].freeze

  belongs_to :user

  validates :kind, inclusion: { in: KINDS }

  scope :today, -> { where(created_at: Time.current.all_day) }
end
