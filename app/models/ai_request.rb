# One AI request by a user: created as "pending" when they ask, completed by
# AiRequestJob, polled by the page through its token. Also the usage log
# (tokens, duration) and the basis of the per-user daily limit.
class AiRequest < ApplicationRecord
  KINDS = %w[entry_suggestion client_summary].freeze
  STATUSES = %w[pending ok refused error].freeze
  # A job that hasn't finished by then is reported as failed to the page.
  STALE_AFTER = 3.minutes

  belongs_to :user

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  scope :today, -> { where(created_at: Time.current.all_day) }

  # Checks that AI is configured and the user is under the daily limit, then
  # records the request and queues the job.
  def self.start!(user:, kind:, input:)
    raise Ai::Unavailable, I18n.t("ai.errors.disabled") unless Hours.ai_enabled?

    limit = Hours.ai_daily_limit
    raise Ai::Unavailable, I18n.t("ai.errors.daily_limit", limit: limit) if where(user: user).today.count >= limit

    create!(user: user, kind: kind, status: "pending", input: input).tap { AiRequestJob.perform_later(_1) }
  end

  def pending? = status == "pending"

  def stale? = pending? && created_at < STALE_AFTER.ago

  def finish!(result)
    update!(status: "ok", result: result, error_message: nil)
  end

  def fail!(message, status: "error")
    update!(status: status, error_message: message)
  end

  def to_param = token
end
