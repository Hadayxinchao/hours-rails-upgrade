# Health check for kamal-proxy (deploys wait for it) and uptime monitors.
# Outside the app's stack on purpose: no session, tenant or sign-in. Answers
# 200 when the app is booted and the primary database answers, 503 otherwise.
class HealthController < ActionController::Base
  protect_from_forgery with: :exception # GET only; keeps the CSRF default explicit
  def show
    ActiveRecord::Base.connection.select_value("SELECT 1")
    render plain: "ok"
  rescue StandardError => e
    Rails.logger.error("[health] #{e.class}: #{e.message}")
    render plain: "database unavailable", status: :service_unavailable
  end
end
