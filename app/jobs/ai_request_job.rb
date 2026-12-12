# Runs one AI request outside the web request (Rack::Timeout would cut a
# Claude call off). Never retried automatically: each attempt costs money and
# the user can simply ask again.
class AiRequestJob < ApplicationJob
  queue_as :default
  discard_on ActiveJob::DeserializationError

  def perform(ai_request)
    return unless ai_request.pending?

    ai_request.finish!(run(ai_request))
  rescue Ai::Error => e
    ai_request.fail!(e.message, status: ai_request.reload.status == "refused" ? "refused" : "error")
  rescue StandardError
    ai_request.fail!(I18n.t("ai.errors.failed"))
    raise # reaches error tracking
  end

  private

  def run(ai_request)
    input = ai_request.input
    case ai_request.kind
    when "entry_suggestion"
      Ai::EntrySuggester.new(request: ai_request, text: input["text"], today: Date.iso8601(input["today"])).call.to_h
    when "client_summary"
      Ai::ClientSummarizer.new(request: ai_request, client: Client.find(input["client_id"]), from: Date.iso8601(input["from"]),
                               to: Date.iso8601(input["to"]), language: input["language"]).call.to_h
    end
  end
end
