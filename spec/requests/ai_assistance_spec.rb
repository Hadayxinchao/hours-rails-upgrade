# The Turbo Stream side of AI-assisted entry and client updates: asking queues
# a request and shows a polling "thinking" state; polling returns the outcome.
# The feature spec covers the same flows without JavaScript. Claude is stubbed.
describe "AI assistance with Turbo Streams", type: :request do
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  let(:subdomain) { generate(:subdomain) }
  let(:user) { build(:user) }
  let!(:account) { create(:account_with_schema, subdomain: subdomain, owner: user) }
  let(:turbo) { { "Accept" => "text/vnd.turbo-stream.html, text/html" } }
  let(:gateway) { instance_double(Ai::Claude) }

  before do
    host! "#{subdomain}.example.com"
    allow(Hours).to receive(:ai_enabled?).and_return(true)
    allow(Ai::Claude).to receive(:new).and_return(gateway)
  end

  def in_tenant(&) = Apartment::Tenant.switch(subdomain, &)

  def last_request = in_tenant { AiRequest.last }

  it "requires a signed-in user" do
    post "/entry_suggestion", params: { text: "2h booking" }, headers: turbo
    expect(response).to have_http_status(:unauthorized).or redirect_to(%r{/users/sign_in})
    expect(in_tenant { AiRequest.count }).to eq 0
  end

  context "when signed in" do
    before { sign_in user }

    let!(:project) { in_tenant { create(:project, name: "Booking app") } }
    let!(:category) { in_tenant { create(:category, name: "Development") } }

    it "answers at once with a polling state, then the suggestions to review, saving nothing" do
      allow(gateway).to receive(:structured).and_return(
        "notes" => "", "entries" => [{ "project_id" => project.id, "category_id" => category.id, "hours" => 1.5,
                                       "date" => Date.current.iso8601, "description" => "Reminders" }]
      )

      post "/entry_suggestion", params: { text: "1.5h booking reminders" }, headers: turbo

      ai_request = last_request
      expect(response.media_type).to eq "text/vnd.turbo-stream.html"
      expect(response.body).to include('<turbo-stream action="replace" target="ai-entry">', "data-controller='ai-poll'",
                                       "/ai_requests/#{ai_request.token}", "1.5h booking reminders")
      expect(gateway).not_to have_received(:structured) # not in the web request

      get "/ai_requests/#{ai_request.token}", headers: turbo
      expect(response.body).to include("data-controller='ai-poll'") # still pending

      perform_enqueued_jobs
      get "/ai_requests/#{ai_request.token}", headers: turbo

      expect(response.body).to include('target="ai-entry"', 'value="1.5"', "Save entries").and(exclude("ai-poll"))
      expect(in_tenant { Hour.count }).to eq 0
    end

    it "shows the reason when the AI couldn't help, and gives up on a request that never finished" do
      allow(gateway).to receive(:structured).and_raise(Ai::Unavailable, I18n.t("ai.errors.busy"))
      post "/entry_suggestion", params: { text: "2h booking" }, headers: turbo
      perform_enqueued_jobs

      get "/ai_requests/#{last_request.token}", headers: turbo
      expect(response.body).to include(I18n.t("ai.errors.busy"), "2h booking", "Suggest entries")

      stuck = in_tenant { AiRequest.create!(user: User.last, kind: "entry_suggestion", status: "pending", created_at: 5.minutes.ago, input: { text: "x" }) }
      get "/ai_requests/#{stuck.token}", headers: turbo
      expect(response.body).to include(ERB::Util.h(I18n.t("ai.errors.timed_out"))).and(exclude("ai-poll"))
    end

    it "checks the note and the daily limit before queueing anything" do
      post "/entry_suggestion", params: { text: " " }, headers: turbo
      expect(response.body).to include(I18n.t("ai.errors.empty_input"))

      stub_const("ENV", ENV.to_h.merge("AI_DAILY_LIMIT" => "0"))
      post "/entry_suggestion", params: { text: "2h booking" }, headers: turbo
      expect(response.body).to include(ERB::Util.h(I18n.t("ai.errors.daily_limit", limit: 0)))
      expect(enqueued_jobs).to be_empty
    end

    it "doesn't show another user's request" do
      other = in_tenant { create(:user) }
      theirs = in_tenant { AiRequest.create!(user: other, kind: "entry_suggestion", status: "ok", result: { entries: [] }, input: {}) }

      # RecordNotFound is a 404 in production (tests raise instead of rendering it)
      expect { get "/ai_requests/#{theirs.token}", headers: turbo }.to raise_error(ActiveRecord::RecordNotFound)
      sign_in user # the raised request didn't keep the session
      expect { get "/ai_requests/not-a-token", headers: turbo }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it "saves the reviewed rows that are ticked, all or nothing" do
      row = { project_id: project.id, category_id: category.id, hours: "1.5", date: Date.current.iso8601, description: "Reminders" }

      post "/entry_suggestion/confirm", headers: turbo, params: { entries: [row.merge(include: "1"), row.merge(include: "1", hours: ""),
                                                                            row.merge(include: "0")] }
      expect(response.body).to include("Some rows need fixing", "ai-row-error")
      expect(in_tenant { Hour.count }).to eq 0

      post "/entry_suggestion/confirm", headers: turbo, params: { entries: [row.merge(include: "1"), row.merge(include: "0")] }
      expect(response.body).to include('target="ai-entry"', "Saved 1 entry.")
      expect(in_tenant { Hour.pluck(:value, :description) }).to eq [[1.5, "Reminders"]]
    end

    it "asks for at least one ticked row" do
      post "/entry_suggestion/confirm", headers: turbo,
                                        params: { entries: [{ include: "0", project_id: project.id, hours: "1" }] }
      expect(response.body).to include(I18n.t("ai.entry.none_selected"))
    end

    it "drafts a client update through the same queue" do
      client = in_tenant { create(:client, name: "Northwind") }
      in_tenant { project.update!(client: client) && create(:hour, project: project, category: category, value: 2, date: Date.current) }
      allow(gateway).to receive(:structured).and_return("summary" => "Reminders shipped.", "highlights" => ["SMS reminders"])

      post "/clients/#{client.id}/summary", params: { from: (Date.current - 6).iso8601, to: Date.current.iso8601 }, headers: turbo
      expect(response.body).to include('<turbo-stream action="replace" target="client-summary">', "data-controller='ai-poll'")

      perform_enqueued_jobs
      get "/ai_requests/#{last_request.token}", headers: turbo
      expect(response.body).to include('target="client-summary"', "Reminders shipped.", "2 h")
    end

    it "doesn't queue a client update for a period without hours" do
      client = in_tenant { create(:client) }
      post "/clients/#{client.id}/summary", params: { from: "2020-01-01", to: "2020-01-07" }, headers: turbo
      expect(response.body).to include(I18n.t("ai.errors.no_entries"))
      expect(in_tenant { AiRequest.count }).to eq 0
    end
  end
end
