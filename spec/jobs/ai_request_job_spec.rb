describe AiRequestJob do
  let(:user) { create(:user) }
  let(:gateway) { instance_double(Ai::Claude) }
  let!(:project) { create(:project) }
  let!(:category) { create(:category) }

  before { allow(Ai::Claude).to receive(:new).and_return(gateway) }

  def entry_request
    AiRequest.create!(user: user, kind: "entry_suggestion", status: "pending", input: { "text" => "2h x", "today" => "2026-12-11" })
  end

  it "stores the suggestions as the result" do
    allow(gateway).to receive(:structured).and_return(
      "notes" => "", "entries" => [{ "project_id" => project.id, "category_id" => category.id, "hours" => 2, "date" => "2026-12-11", "description" => "x" }]
    )
    ai_request = entry_request

    described_class.perform_now(ai_request)

    expect(ai_request.reload).to have_attributes(status: "ok", error_message: nil)
    expect(ai_request.result).to eq("notes" => "", "entries" => [{ "project_id" => project.id, "category_id" => category.id, "hours" => 2,
                                                                  "date" => "2026-12-11", "description" => "x", "problems" => [] }])
  end

  it "keeps the user-facing message when the AI can't help" do
    allow(gateway).to receive(:structured).and_raise(Ai::Unavailable, I18n.t("ai.errors.busy"))
    ai_request = entry_request

    described_class.perform_now(ai_request)

    expect(ai_request.reload).to have_attributes(status: "error", error_message: I18n.t("ai.errors.busy"))
  end

  it "marks unexpected failures and re-raises them for error tracking" do
    allow(gateway).to receive(:structured).and_raise(NoMethodError, "boom")
    ai_request = entry_request

    expect { described_class.perform_now(ai_request) }.to raise_error(NoMethodError)
    expect(ai_request.reload).to have_attributes(status: "error", error_message: I18n.t("ai.errors.failed"))
  end

  it "does nothing for a request that already finished" do
    ai_request = entry_request.tap { _1.finish!({ "entries" => [] }) }
    described_class.perform_now(ai_request)
    expect(Ai::Claude).not_to have_received(:new)
  end
end
