require "opentelemetry-sdk"

describe Observability do
  describe Observability::RequestAndJobSampler do
    let(:tracer) { OpenTelemetry::SDK::Trace::TracerProvider.new(sampler: Observability.sampler).tracer("spec") }

    it "keeps traces that start with a request or a job, with everything inside them" do
      request = tracer.start_root_span("GET /", kind: :server)
      job = tracer.start_root_span("AiRequestJob process", kind: :consumer)
      query = OpenTelemetry::Trace.with_span(request) { tracer.start_span("SELECT hours", kind: :client) }

      expect([request, job, query]).to all(be_recording)
      expect(query.context.trace_flags).to be_sampled
    end

    it "drops queries that don't belong to a request or a job (queue and cable polling)" do
      polling = tracer.start_root_span("SELECT hours_production_queue", kind: :client)
      internal = tracer.start_root_span("ActiveRecord.transaction", kind: :internal)

      expect([polling, internal]).to all(satisfy { !_1.recording? })
    end
  end

  it "takes the release from Kamal, then from the image" do
    stub_const("ENV", ENV.to_h.merge("KAMAL_VERSION" => "", "GIT_REVISION" => "abc"))
    expect(described_class.release).to eq "abc"
    stub_const("ENV", ENV.to_h.merge("KAMAL_VERSION" => "def"))
    expect(described_class.release).to eq "def"
  end
end
