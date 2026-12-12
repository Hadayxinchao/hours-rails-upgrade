# The Turbo Stream side of AI-assisted entry and client updates (the feature
# spec covers the same flows without JavaScript). Claude is stubbed.
describe "AI assistance with Turbo Streams", type: :request do
  include Devise::Test::IntegrationHelpers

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

  it "requires a signed-in user" do
    post "/entry_suggestion", params: { text: "2h booking" }, headers: turbo
    expect(response).to have_http_status(:unauthorized).or redirect_to(%r{/users/sign_in})
    expect(Ai::Claude).not_to have_received(:new)
  end

  context "when signed in" do
    before { sign_in user }

    let!(:project) { in_tenant { create(:project, name: "Booking app") } }
    let!(:category) { in_tenant { create(:category, name: "Development") } }

    it "replaces the panel with suggestions to review, saving nothing" do
      allow(gateway).to receive(:structured).and_return(
        "notes" => "", "entries" => [{ "project_id" => project.id, "category_id" => category.id, "hours" => 1.5,
                                       "date" => Date.current.iso8601, "description" => "Reminders" }]
      )

      post "/entry_suggestion", params: { text: "1.5h booking reminders" }, headers: turbo

      expect(response.media_type).to eq "text/vnd.turbo-stream.html"
      expect(response.body).to include('<turbo-stream action="replace" target="ai-entry">', 'value="1.5"', "Save entries")
      expect(in_tenant { Hour.count }).to eq 0
    end

    it "shows the reason in place when the AI can't help" do
      allow(gateway).to receive(:structured).and_raise(Ai::Unavailable, I18n.t("ai.errors.busy"))

      post "/entry_suggestion", params: { text: "2h booking" }, headers: turbo

      expect(response.body).to include('target="ai-entry"', I18n.t("ai.errors.busy"), "2h booking")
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

    it "drafts a client update in place" do
      client = in_tenant { create(:client, name: "Northwind") }
      in_tenant { project.update!(client: client) && create(:hour, project: project, category: category, value: 2, date: Date.current) }
      allow(gateway).to receive(:structured).and_return("summary" => "Reminders shipped.", "highlights" => ["SMS reminders"])

      post "/clients/#{client.id}/summary", params: { from: (Date.current - 6).iso8601, to: Date.current.iso8601 }, headers: turbo

      expect(response.body).to include('<turbo-stream action="replace" target="client-summary">', "Reminders shipped.", "2 h")
    end
  end
end
