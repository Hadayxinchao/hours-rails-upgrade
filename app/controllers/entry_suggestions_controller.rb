# Natural-language time entry: suggest (Claude) → review and edit → confirm.
# Nothing is saved until the user confirms the reviewed rows.
class EntrySuggestionsController < ApplicationController
  def create
    result = Ai::EntrySuggester.new(user: current_user, text: params[:text]).call
    render_panel("entry_suggestions/review", rows: result.suggestions.map(&:to_h), notes: result.notes, text: params[:text])
  rescue Ai::Error => e
    render_panel("entry_suggestions/panel", alert: e.message, text: params[:text])
  end

  def confirm
    rows = Array(params[:entries]).map { |r| r.permit(:include, :project_id, :category_id, :hours, :date, :description).to_h.symbolize_keys }
    chosen = rows.select { |r| r[:include] == "1" }
    return render_panel("entry_suggestions/review", rows: rows, alert: t("ai.entry.none_selected")) if chosen.empty?

    hours = chosen.map do |r|
      current_user.hours.build(project_id: r[:project_id], category_id: r[:category_id], value: r[:hours],
                               date: r[:date], description: r[:description])
    end
    if hours.all?(&:valid?)
      Hour.transaction { hours.each(&:save!) }
      render_panel("entry_suggestions/panel", notice: t("ai.entry.saved", count: hours.size))
    else
      errors = hours.map { |h| h.errors.full_messages.to_sentence.presence }
      render_panel("entry_suggestions/review", rows: rows, errors: errors, alert: t("ai.entry.fix_rows"))
    end
  end

  private

  def render_panel(partial, **locals)
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace("ai-entry", partial: partial, locals: locals) }
      format.html do
        if partial.end_with?("panel") && locals[:notice]
          redirect_to root_path, notice: locals[:notice]
        else
          render "entry_suggestions/page", locals: { partial: partial, locals: locals }
        end
      end
    end
  end
end
