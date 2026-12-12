# Error tracking and tracing settings (phase 2, step 6), shared by the
# initializers and the specs. Both are off unless their env vars are set:
#
#   SENTRY_DSN                    Sentry, or a self-hosted GlitchTip
#   OTEL_EXPORTER_OTLP_ENDPOINT   any OTLP backend (Grafana Tempo, Honeycomb,
#                                 Jaeger, an OpenTelemetry Collector...)
#
# What leaves the server: tenant (subdomain), numeric user id, request id,
# release. No names, emails, IP addresses, cookies or request bodies.
module Observability
  module_function

  def release
    ENV["KAMAL_VERSION"].presence || ENV["GIT_REVISION"].presence
  end

  def environment
    ENV["SENTRY_ENVIRONMENT"].presence || (Hours.demo_mode? ? "demo" : Rails.env.to_s)
  end

  def sentry_enabled? = ENV["SENTRY_DSN"].present?

  def tracing_enabled? = ENV["OTEL_EXPORTER_OTLP_ENDPOINT"].present?

  def configure_sentry(config)
    config.dsn = ENV["SENTRY_DSN"]
    config.environment = environment
    config.release = release if release
    config.send_default_pii = false # no IP, cookies or request bodies
    config.traces_sample_rate = 0.0 # tracing is OpenTelemetry's job
    config.rails.register_error_subscriber = true # Rails.error.report → Sentry
    config.rails.report_rescued_exceptions = true
  end

  def configure_tracing(config)
    config.service_name = ENV.fetch("OTEL_SERVICE_NAME", "hours")
    config.service_version = release if release
    config.use_all("OpenTelemetry::Instrumentation::PG" => { db_statement: :obfuscate })
  end

  # Keeps traces that start with a web request (:server) or a job (:consumer),
  # and everything inside them. Drops root spans with no such parent, mainly
  # the queries Solid Queue and Solid Cable poll with every second, which
  # would otherwise be most of the traces (and of a hosted backend's bill).
  class RequestAndJobSampler
    KEEP = %i[server consumer].freeze

    def should_sample?(trace_id:, parent_context:, links:, name:, kind:, attributes:)
      samplers = OpenTelemetry::SDK::Trace::Samplers
      decision = KEEP.include?(kind) ? samplers::Decision::RECORD_AND_SAMPLE : samplers::Decision::DROP
      tracestate = OpenTelemetry::Trace.current_span(parent_context).context.tracestate
      samplers::Result.new(decision: decision, tracestate: tracestate)
    end

    def description = "RequestAndJobSampler"
  end

  def sampler
    OpenTelemetry::SDK::Trace::Samplers.parent_based(root: RequestAndJobSampler.new)
  end

  # Per request and per job: who and where, without personal data.
  def tag(tenant:, user_id: nil, request_id: nil)
    tenant = tenant.presence || "public"
    if defined?(Sentry) && Sentry.initialized?
      Sentry.set_tags({ tenant: tenant, request_id: request_id }.compact)
      Sentry.set_user(id: user_id) if user_id
    end
    return unless defined?(OpenTelemetry::Trace)

    span = OpenTelemetry::Trace.current_span
    span.set_attribute("hours.tenant", tenant)
    span.set_attribute("enduser.id", user_id.to_s) if user_id
  end
end
