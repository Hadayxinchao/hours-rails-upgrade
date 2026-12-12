# Without JavaScript: asking redirects to the request's page, which refreshes
# until the job is done. Jobs run inline here (perform_enqueued_jobs).
feature "AI-assisted entry and client updates" do
  include ActiveJob::TestHelper
  let(:subdomain) { generate(:subdomain) }
  let(:user) { build(:user) }
  let(:gateway) { instance_double(Ai::Claude) }

  before do
    allow(Hours).to receive(:ai_enabled?).and_return(true)
    allow(Ai::Claude).to receive(:new).and_return(gateway)
    create(:account_with_schema, subdomain: subdomain, owner: user)
    sign_in_user(user, subdomain: subdomain)
    @booking = create(:project, name: "Booking app")
    @fleet = create(:project, name: "Fleet dashboard")
    @dev = create(:category, name: "Development")
  end

  scenario "describes work in a sentence, fixes what the AI couldn't match, and saves" do
    allow(gateway).to receive(:structured).and_return(
      "notes" => "'the map thing' could be either project.",
      "entries" => [{ "project_id" => @booking.id, "category_id" => @dev.id, "hours" => 2, "date" => Date.current.iso8601, "description" => "Reminders #backend" },
                    { "project_id" => 0, "category_id" => @dev.id, "hours" => 0.5, "date" => Date.current.iso8601, "description" => "Map thing" }]
    )
    visit root_url(subdomain: subdomain)
    fill_in "ai_entry_text", with: "2h booking reminders #backend, 30m on the map thing"
    perform_enqueued_jobs { click_button I18n.t("ai.entry.suggest") }

    expect(page).to have_content "'the map thing' could be either project."
    expect(find("#ai_include_0")).to be_checked
    expect(find("#ai_include_1")).not_to be_checked # needs a project first
    expect(Hour.count).to eq 0 # nothing saved yet

    select "Fleet dashboard", from: "ai_project_1"
    check "ai_include_1"
    click_button I18n.t("ai.entry.save")

    expect(page).to have_content I18n.t("ai.entry.saved", count: 2)
    expect(Hour.order(:id).map { |h| [h.project.name, h.value, h.description] })
      .to eq [["Booking app", 2, "Reminders #backend"], ["Fleet dashboard", 0.5, "Map thing"]]
  end

  scenario "drafts a client update with totals computed by Hours" do
    client = create(:client, name: "Northwind")
    @booking.update!(client: client)
    create(:hour, project: @booking, category: @dev, value: 3, date: Date.current - 1, description: "Reminders")
    allow(gateway).to receive(:structured).and_return("summary" => "Reminders are live.", "highlights" => ["SMS reminders"])

    visit client_url(client, subdomain: subdomain)
    perform_enqueued_jobs { click_button I18n.t("ai.summary.draft") }

    expect(page).to have_css(".ai-totals", text: "Booking app")
    expect(page).to have_css(".ai-totals", text: "3 h")
    expect(find(".ai-summary-text").value).to eq "Reminders are live.\n\n- SMS reminders"
  end

  scenario "is hidden when the server has no Claude credentials" do
    allow(Hours).to receive(:ai_enabled?).and_return(false)
    visit root_url(subdomain: subdomain)
    expect(page).to have_no_field("ai_entry_text")
  end
end
