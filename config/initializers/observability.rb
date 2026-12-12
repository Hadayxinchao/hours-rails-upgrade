require Rails.root.join("lib/observability")

# Error tracking: Sentry or GlitchTip, only with SENTRY_DSN.
Sentry.init { |config| Observability.configure_sentry(config) } if Observability.sentry_enabled?

# Tracing over OTLP, only with OTEL_EXPORTER_OTLP_ENDPOINT. Exporter settings
# (headers, protocol, sampling) come from the standard OTEL_* variables.
if Observability.tracing_enabled?
  require "opentelemetry-sdk"
  require "opentelemetry-exporter-otlp"
  require "opentelemetry-instrumentation-rails"
  require "opentelemetry-instrumentation-pg"
  require "opentelemetry-instrumentation-net_http"
  OpenTelemetry::SDK.configure { |config| Observability.configure_tracing(config) }
  # Standard OTEL_TRACES_SAMPLER still wins when set.
  OpenTelemetry.tracer_provider.sampler = Observability.sampler unless ENV["OTEL_TRACES_SAMPLER"]
end
