describe Ai::EntrySuggester do
  let(:user) { create(:user) }
  let!(:booking) { create(:project, name: "Booking app") }
  let!(:dev) { create(:category, name: "Development") }
  let(:today) { Date.new(2026, 12, 11) }
  let(:gateway) { instance_double(Ai::Claude) }
  let(:ai_request) { AiRequest.create!(user: user, kind: "entry_suggestion", status: "pending", input: {}) }

  before { allow(Ai::Claude).to receive(:new).with(request: ai_request).and_return(gateway) }

  def suggest(text, entries:, notes: "")
    allow(gateway).to receive(:structured).and_return("entries" => entries, "notes" => notes)
    described_class.new(request: ai_request, text: text, today: today).call
  end

  it "keeps Claude's matches after checking them, rounding hours up to quarter hours" do
    result = suggest("50m yesterday booking dev reminders #backend",
                     entries: [{ "project_id" => booking.id, "category_id" => dev.id, "hours" => 0.83,
                                 "date" => "2026-12-10", "description" => "Reminders #backend" }])

    expect(result.suggestions.map(&:to_h)).to eq [{ project_id: booking.id, category_id: dev.id, hours: 1,
                                                    date: Date.new(2026, 12, 10), description: "Reminders #backend", problems: [] }]
  end

  it "flags what it couldn't match instead of guessing" do
    archived = create(:project, name: "Old site", archived: true)
    result = suggest("3h on the website, tomorrow", notes: "Two projects could match 'website'.",
                     entries: [{ "project_id" => 0, "category_id" => 999, "hours" => 30, "date" => "2026-12-12", "description" => "Website" },
                               { "project_id" => archived.id, "category_id" => dev.id, "hours" => 1, "date" => "soon", "description" => "x" }])

    first, second = result.suggestions
    expect(first.problems).to contain_exactly(:project, :category, :hours, :date)
    expect([first.project_id, first.category_id, first.hours, first.date]).to eq [nil, nil, nil, today]
    expect(second.problems).to contain_exactly(:project, :date)
    expect(result.notes).to eq "Two projects could match 'website'."
  end

  it "gives Claude the account's projects and categories, and today's date with the note" do
    create(:project, name: "Archived thing", archived: true)
    suggest("2h booking", entries: [{ "project_id" => booking.id, "category_id" => dev.id, "hours" => 2, "date" => "2026-12-11", "description" => "" }])

    expect(gateway).to have_received(:structured) do |system:, input:, schema:, effort:|
      expect(system).to include("#{booking.id} | Booking app", "#{dev.id} | Development")
      expect(system).not_to include("Archived thing")
      expect(input).to eq "Today is Friday 2026-12-11.\n<note>\n2h booking\n</note>"
      expect(schema).to eq described_class::SCHEMA
      expect(effort).to eq :low
    end
  end

  it "rejects empty or oversized notes before calling the API" do
    expect { described_class.new(request: ai_request, text: " ").call }.to raise_error(Ai::Error, I18n.t("ai.errors.empty_input"))
    expect { described_class.check_input!("x" * 1_001) }.to raise_error(Ai::Error, /under 1000/)
    expect(Ai::Claude).not_to have_received(:new)
  end
end
