# Natural-language time entry: ask (queued AI request) → review and edit →
# confirm. Nothing is saved until the user confirms the reviewed rows.
class EntrySuggestionsController < ApplicationController
  include AiResponses

  def create
    text = params[:text].to_s.strip
    Ai::EntrySuggester.check_input!(text)
    ai_request = AiRequest.start!(user: current_user, kind: "entry_suggestion",
                                  input: { text: text, today: Date.current.iso8601 })
    respond_with_ai_request(ai_request)
  rescue Ai::Error => e
    render_ai("ai-entry", "entry_suggestions/panel", alert: e.message, text: params[:text])
  end

  def confirm
    rows = Array(params[:entries]).map { |r| r.permit(:include, :project_id, :category_id, :hours, :date, :description).to_h.symbolize_keys }
    chosen = rows.select { |r| r[:include] == "1" }
    return render_ai("ai-entry", "entry_suggestions/review", rows: rows, alert: t("ai.entry.none_selected")) if chosen.empty?

    hours = chosen.map do |r|
      current_user.hours.build(project_id: r[:project_id], category_id: r[:category_id], value: r[:hours],
                               date: r[:date], description: r[:description])
    end
    if hours.all?(&:valid?)
      Hour.transaction { hours.each(&:save!) }
      notice = t("ai.entry.saved", count: hours.size)
      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream.replace("ai-entry", partial: "entry_suggestions/panel", locals: { notice: notice }) }
        format.html { redirect_to root_path, notice: notice }
      end
    else
      errors = hours.map { |h| h.errors.full_messages.to_sentence.presence }
      render_ai("ai-entry", "entry_suggestions/review", rows: rows, errors: errors, alert: t("ai.entry.fix_rows"))
    end
  end
end
