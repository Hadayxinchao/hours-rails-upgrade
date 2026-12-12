# Drafts a client update from the hours logged on the client's projects.
class ClientSummariesController < ApplicationController
  def create
    @client = Client.find(params[:client_id])
    from, to = range
    result = Ai::ClientSummarizer.new(user: current_user, client: @client, from: from, to: to,
                                      language: params[:language]).call
    render_section(result: result, from: from, to: to)
  rescue Ai::Error => e
    render_section(alert: e.message, from: from, to: to)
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

  def render_section(**locals)
    locals = locals.merge(client: @client, language: params[:language])
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace("client-summary", partial: "client_summaries/section", locals: locals) }
      format.html { render "client_summaries/page", locals: locals }
    end
  end
end
