require "sentry/test_helper"

describe "Job errors in error tracking" do
  include Sentry::TestHelper

  before do
    stub_const("ENV", ENV.to_h.merge("SENTRY_DSN" => Sentry::TestHelper::DUMMY_DSN))
    Sentry.init { |config| Observability.configure_sentry(config) }
    setup_sentry_test
  end

  after do
    teardown_sentry_test
    Sentry.close
  end

  it "tags a failing job with the tenant it ran in" do
    stub_const("FailingJob", Class.new(ApplicationJob) { def perform = raise("job broke") })
    job = FailingJob.new.tap { _1.tenant = "acme" }
    allow(Apartment::Tenant).to receive(:switch).and_yield

    expect { job.perform_now }.to raise_error("job broke")
    expect(last_sentry_event.tags).to include(tenant: "acme")
  end
end
