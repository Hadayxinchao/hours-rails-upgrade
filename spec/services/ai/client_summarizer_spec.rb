describe Ai::ClientSummarizer do
  let(:author) { create(:user, first_name: "Linh", last_name: "Tran", email: "linh@example.com") }
  let(:client) { create(:client, name: "Northwind") }
  let(:project) { create(:project, name: "Webshop", client: client) }
  let(:dev) { create(:category, name: "Development") }
  let(:gateway) { instance_double(Ai::Claude) }

  before do
    allow(Ai::Claude).to receive(:new).and_return(gateway)
    allow(gateway).to receive(:structured).and_return("summary" => "Checkout is faster.", "highlights" => ["Faster checkout", " "])
  end

  def summarize
    ai_request = AiRequest.create!(user: author, kind: "client_summary", status: "pending", input: {})
    described_class.new(request: ai_request, client: client, from: Date.new(2026, 12, 1), to: Date.new(2026, 12, 7), language: "vi").call
  end

  it "computes the totals itself and sends only work descriptions, never people" do
    create(:hour, user: author, project: project, category: dev, value: 2.5, date: "2026-12-02", description: "Checkout speed #perf")
    create(:hour, user: author, project: project, category: dev, value: 1, date: "2026-12-03", description: "Checkout speed #perf")
    create(:hour, user: author, project: project, category: dev, value: 4, date: "2026-11-20", description: "Outside the range")
    create(:hour, user: author, project: create(:project), category: dev, value: 3, date: "2026-12-02", description: "Other client")

    result = summarize

    expect([result.totals, result.total_hours]).to eq [[["Webshop", "Development", 3.5]], 3.5]
    expect(result.highlights).to eq ["Faster checkout"]
    expect(result.text).to eq "Checkout is faster.\n\n- Faster checkout"
    expect(gateway).to have_received(:structured) do |input:, effort:, **|
      expect(input).to include("Write the update in Vietnamese.", "Webshop | Development | 3.5 h", "2026-12-02, 2026-12-03 | Webshop | Development | Checkout speed #perf")
      expect(input).not_to include("Linh", "Tran", "linh@example.com", "Outside the range", "Other client")
      expect(input.scan("Checkout speed").size).to eq 1 # repeated descriptions are sent once
      expect(effort).to eq :medium
    end
  end

  it "doesn't call the API when nothing was logged" do
    expect { summarize }.to raise_error(Ai::Error, I18n.t("ai.errors.no_entries"))
    expect(gateway).not_to have_received(:structured)
  end
end
