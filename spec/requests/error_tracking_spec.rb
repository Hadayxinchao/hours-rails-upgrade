require "sentry/test_helper"

# What a crash sends to Sentry/GlitchTip: the error, tenant, numeric user id
# and request id, but nothing personal. Sentry is initialized here with the
# app's own settings and a dummy transport (nothing leaves the machine).
describe "Error tracking", type: :request do
  include Devise::Test::IntegrationHelpers
  include Sentry::TestHelper

  let(:subdomain) { generate(:subdomain) }
  let(:user) { build(:user, email: "linh.tran@example.com", first_name: "Linh") }
  let!(:account) { create(:account_with_schema, subdomain: subdomain, owner: user) }

  before do
    stub_const("ENV", ENV.to_h.merge("SENTRY_DSN" => Sentry::TestHelper::DUMMY_DSN, "KAMAL_VERSION" => "abc123"))
    Sentry.init { |config| Observability.configure_sentry(config) }
    setup_sentry_test
    host! "#{subdomain}.example.com"
    sign_in user
  end

  after do
    teardown_sentry_test
    Sentry.close
  end

  it "reports a crash with tenant, user id and release, without personal data" do
    allow_any_instance_of(ProjectsController).to receive(:index).and_raise(RuntimeError, "boom")

    expect { get "/", headers: { "X-Forwarded-For" => "198.51.100.23", "Cookie" => "x=1" } }.to raise_error(RuntimeError)

    event = last_sentry_event
    expect(event.exception.values.last.value).to start_with "boom"
    expect(event.tags).to include(tenant: subdomain)
    expect(event.tags[:request_id]).to be_present
    expect(event.user).to eq(id: user.id)
    expect(event.release).to eq "abc123"
    # (the stack trace is left out: its source context quotes this spec's own lines)
    payload = event.to_h.except(:exception, :threads).to_json
    expect(payload).not_to include("linh.tran@example.com", "Linh", "198.51.100.23")
  end

  it "receives errors that the app reports and handles itself" do
    # In production sentry-rails subscribes at boot (register_error_subscriber);
    # the test process boots without a DSN, so subscribe the same way here.
    require "sentry/rails/error_subscriber"
    subscriber = Sentry::Rails::ErrorSubscriber.new
    Rails.error.subscribe(subscriber)

    Rails.error.report(StandardError.new("handled"), handled: true)

    expect(last_sentry_event.exception.values.last.value).to start_with "handled"
  ensure
    Rails.error.unsubscribe(subscriber)
  end
end
