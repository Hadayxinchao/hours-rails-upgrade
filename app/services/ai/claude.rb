require "anthropic"

module Ai
  # The one place that talks to the Claude API. Callers pass a system prompt,
  # the user's input and a JSON schema; they get back a Hash that matches the
  # schema (structured outputs), or an Ai::Error with a message for the UI.
  #
  # - Model: Claude Opus 5.5. Thinking is always on for it; depth is set with
  #   `effort` per feature (low for parsing, medium for writing).
  # - Server-side fallback: if the model declines a request, the API retries
  #   it on a fallback model chosen for the refusal category (`fallbacks:
  #   :default`, beta `server-side-fallback-2026-07-01`).
  # - The system prompt is sent with cache_control so repeat calls reuse it.
  #   Short prompts are below the minimum cacheable size and simply don't cache.
  # - Every call, successful or not, is written to ai_requests (token usage)
  #   and counts against the user's daily limit.
  class Claude
    MODEL = "claude-opus-5-5".freeze
    BETAS = ["server-side-fallback-2026-07-01"].freeze

    class_attribute :client_factory, default: -> { Anthropic::Client.new(max_retries: 2, timeout: 60) }

    def self.client
      @client ||= client_factory.call
    end

    def self.reset_client!
      @client = nil
    end

    def initialize(user:, kind:)
      @user = user
      @kind = kind
    end

    def structured(system:, input:, schema:, effort:, max_tokens: 16_000)
      raise Unavailable, I18n.t("ai.errors.disabled") unless Hours.ai_enabled?
      raise Unavailable, I18n.t("ai.errors.daily_limit", limit: Hours.ai_daily_limit) if over_limit?

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      message = request(system:, input:, schema:, effort:, max_tokens:)
      record(message, started)
      read_structured(message)
    rescue Anthropic::Errors::RateLimitError, Anthropic::Errors::OverloadedError
      log_failure(started)
      raise Unavailable, I18n.t("ai.errors.busy")
    rescue Anthropic::Errors::AuthenticationError, Anthropic::Errors::PermissionDeniedError
      log_failure(started)
      raise Unavailable, I18n.t("ai.errors.disabled")
    rescue Anthropic::Errors::APIConnectionError
      log_failure(started)
      raise Unavailable, I18n.t("ai.errors.unreachable")
    rescue Anthropic::Errors::APIStatusError => e
      log_failure(started)
      Rails.logger.error("[ai] #{@kind} failed: #{e.class} #{e.status}")
      raise Error, I18n.t("ai.errors.failed")
    end

    private

    def request(system:, input:, schema:, effort:, max_tokens:)
      self.class.client.beta.messages.create(
        model: MODEL,
        max_tokens: max_tokens,
        system_: [{ type: "text", text: system, cache_control: { type: "ephemeral" } }],
        messages: [{ role: "user", content: input }],
        output_config: { effort: effort, format: { type: :json_schema, schema: schema } },
        fallbacks: :default,
        betas: BETAS
      )
    end

    def read_structured(message)
      case message.stop_reason
      when :refusal then raise Error, I18n.t("ai.errors.refused")
      when :max_tokens then raise Error, I18n.t("ai.errors.too_long")
      end

      text = message.content.find { |block| block.type == :text }&.text
      raise Error, I18n.t("ai.errors.failed") if text.blank?

      JSON.parse(text)
    rescue JSON::ParserError
      raise Error, I18n.t("ai.errors.failed")
    end

    def over_limit?
      AiRequest.where(user: @user).today.count >= Hours.ai_daily_limit
    end

    def record(message, started)
      usage = message.usage
      AiRequest.create!(
        user: @user, kind: @kind, model: message.model.to_s,
        status: message.stop_reason == :refusal ? "refused" : "ok",
        input_tokens: usage.input_tokens.to_i, output_tokens: usage.output_tokens.to_i,
        cache_read_input_tokens: usage.cache_read_input_tokens.to_i,
        duration_ms: elapsed_ms(started)
      )
    end

    def log_failure(started)
      return unless started

      AiRequest.create!(user: @user, kind: @kind, model: MODEL, status: "error", duration_ms: elapsed_ms(started))
    end

    def elapsed_ms(started)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    end
  end
end
