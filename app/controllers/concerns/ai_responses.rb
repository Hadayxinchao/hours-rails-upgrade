# Shared responses for the AI panels: Turbo Stream replaces the panel in
# place; plain HTML renders it on its own page.
module AiResponses
  private

  # A queued request: show the "thinking" state, which polls for the outcome
  # (with JavaScript), or the request's own page, which refreshes (without).
  def respond_with_ai_request(ai_request)
    respond_to do |format|
      format.turbo_stream { render_ai_request(ai_request) }
      format.html { redirect_to ai_request_path(ai_request) }
    end
  end

  def render_ai(target, partial, **locals)
    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace(target, partial: partial, locals: locals) }
      format.html { render "ai_requests/show", locals: { partial: partial, locals: locals, refresh: locals[:pending].present? } }
    end
  end

  def render_ai_request(ai_request)
    target, partial, locals = view_for(ai_request)
    render_ai(target, partial, **locals)
  end

  def view_for(ai_request)
    input = ai_request.input
    pending = ai_request if ai_request.pending? && !ai_request.stale?
    alert = ai_request.status == "ok" || pending ? nil : (ai_request.error_message || t("ai.errors.timed_out"))

    if ai_request.kind == "entry_suggestion"
      if ai_request.status == "ok"
        ["ai-entry", "entry_suggestions/review", { rows: ai_request.result["entries"], notes: ai_request.result["notes"] }]
      else
        ["ai-entry", "entry_suggestions/panel", { pending: pending, alert: alert, text: input["text"] }]
      end
    else
      result = Ai::ClientSummarizer::Result.from_h(ai_request.result) if ai_request.status == "ok"
      ["client-summary", "client_summaries/section",
       { client: Client.find(input["client_id"]), from: Date.iso8601(input["from"]), to: Date.iso8601(input["to"]),
         language: input["language"], pending: pending, alert: alert, result: result }]
    end
  end
end
