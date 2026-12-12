# The page polls here (Turbo Stream) for the outcome of a queued AI request;
# without JavaScript it is a page that refreshes itself while pending.
class AiRequestsController < ApplicationController
  include AiResponses

  def show
    ai_request = AiRequest.where(user: current_user).find_by!(token: params[:token])
    render_ai_request(ai_request)
  end
end
