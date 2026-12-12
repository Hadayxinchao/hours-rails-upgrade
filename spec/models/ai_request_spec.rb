describe AiRequest do
  let(:user) { create(:user) }

  before { allow(Hours).to receive(:ai_enabled?).and_return(true) }

  it "queues the job when started" do
    ai_request = nil
    expect { ai_request = described_class.start!(user: user, kind: "entry_suggestion", input: { text: "2h" }) }
      .to have_enqueued_job(AiRequestJob)
    expect(ai_request).to have_attributes(status: "pending", input: { "text" => "2h" })
    expect(ai_request.token).to match(/\A\h{8}-/)
  end

  it "stops at the daily limit before queueing anything" do
    stub_const("ENV", ENV.to_h.merge("AI_DAILY_LIMIT" => "2"))
    2.times { described_class.create!(user: user, kind: "entry_suggestion", status: "ok") }
    described_class.create!(user: create(:user), kind: "entry_suggestion", status: "ok") # someone else's

    expect { described_class.start!(user: user, kind: "entry_suggestion", input: {}) }
      .to raise_error(Ai::Unavailable, I18n.t("ai.errors.daily_limit", limit: 2))
    expect(AiRequestJob).not_to have_been_enqueued
  end

  it "is off without credentials" do
    allow(Hours).to receive(:ai_enabled?).and_return(false)
    expect { described_class.start!(user: user, kind: "entry_suggestion", input: {}) }
      .to raise_error(Ai::Unavailable, I18n.t("ai.errors.disabled"))
  end

  it "counts as stale when the job hasn't finished in time" do
    ai_request = described_class.create!(user: user, kind: "entry_suggestion", status: "pending", created_at: 4.minutes.ago)
    expect(ai_request).to be_stale
    expect(ai_request.tap { _1.update!(status: "ok") }).not_to be_stale
  end
end
