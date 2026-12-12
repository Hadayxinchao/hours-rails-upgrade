# Drafts a client update from the hours logged on the client's projects
# (queued AI request; the page polls for the result).
class ClientSummariesController < ApplicationController
  include AiResponses

  def create
    @client = Client.find(params[:client_id])
    from, to = range
    Ai::ClientSummarizer.check_period!(@client, from, to)
    ai_request = AiRequest.start!(user: current_user, kind: "client_summary",
                                  input: { client_id: @client.id, from: from.iso8601, to: to.iso8601, language: params[:language] })
    respond_with_ai_request(ai_request)
  rescue Ai::Error => e
    render_ai("client-summary", "client_summaries/section", alert: e.message, client: @client, from: from, to: to, language: params[:language])
  end

  private

  def range
    to = parse_date(params[:to]) || Date.current
    from = parse_date(params[:from]) || (to - 6)
    from, to = to, from if from > to
    [[from, to - 92].max, to] # at most about a quarter
  end

  def parse_date(value)
    Date.iso8601(value.to_s)
  rescue Date::Error
    nil
  end
end
