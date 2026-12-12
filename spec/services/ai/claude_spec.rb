# The gateway against a faked Claude API endpoint (WebMock): checks the request
# the SDK actually sends and how responses and errors are handled. No network.
describe Ai::Claude do
  let(:user) { create(:user) }
  let(:schema) { { type: "object", additionalProperties: false, required: ["ok"], properties: { ok: { type: "boolean" } } } }
  let(:api) { %r{\Ahttps://api\.anthropic\.com/v1/messages} }

  before do
    stub_const("ENV", ENV.to_h.merge("ANTHROPIC_API_KEY" => "test-key"))
    described_class.client_factory = -> { Anthropic::Client.new(api_key: "test-key", max_retries: 0) }
    described_class.reset_client!
  end

  after { described_class.reset_client! }

  def reply(text: '{"ok":true}', stop_reason: "end_turn", status: 200)
    body = { id: "msg_1", type: "message", role: "assistant", model: "claude-opus-5-5",
             content: [{ type: "text", text: text }], stop_reason: stop_reason, stop_sequence: nil,
             usage: { input_tokens: 812, output_tokens: 41, cache_read_input_tokens: 700, cache_creation_input_tokens: 0 } }
    stub_request(:post, api).to_return(status: status, body: body.to_json, headers: { "Content-Type" => "application/json" })
  end

  def call
    described_class.new(user: user, kind: "entry_suggestion")
                   .structured(system: "You parse notes.", input: "2h booking", schema: schema, effort: :low)
  end

  it "sends a structured-output request to Claude Opus 5.5 with refusal fallback, and parses the JSON" do
    reply

    expect(call).to eq("ok" => true)

    expect(a_request(:post, api).with { |req|
      body = JSON.parse(req.body)
      body["model"] == "claude-opus-5-5" &&
        body["output_config"] == { "effort" => "low", "format" => { "type" => "json_schema", "schema" => JSON.parse(schema.to_json) } } &&
        body["fallbacks"] == "default" &&
        body["system"] == [{ "type" => "text", "text" => "You parse notes.", "cache_control" => { "type" => "ephemeral" } }] &&
        body["messages"] == [{ "role" => "user", "content" => "2h booking" }] &&
        !body.key?("thinking") &&
        req.headers["Anthropic-Beta"].to_s.include?("server-side-fallback-2026-07-01")
    }).to have_been_made.once
  end

  it "records token usage for each call" do
    reply
    call
    expect(AiRequest.last).to have_attributes(user: user, kind: "entry_suggestion", status: "ok", model: "claude-opus-5-5",
                                              input_tokens: 812, output_tokens: 41, cache_read_input_tokens: 700)
  end

  it "turns a refusal into a message for the user" do
    reply(text: "", stop_reason: "refusal")
    expect { call }.to raise_error(Ai::Error, I18n.t("ai.errors.refused"))
    expect(AiRequest.last.status).to eq "refused"
  end

  it "reports a truncated answer instead of parsing half a JSON document" do
    reply(text: '{"ok":', stop_reason: "max_tokens")
    expect { call }.to raise_error(Ai::Error, I18n.t("ai.errors.too_long"))
  end

  it "maps rate limits and bad credentials to temporary, explained errors" do
    stub_request(:post, api).to_return(status: 429, body: { type: "error", error: { type: "rate_limit_error", message: "slow down" } }.to_json,
                                       headers: { "Content-Type" => "application/json" })
    expect { call }.to raise_error(Ai::Unavailable, I18n.t("ai.errors.busy"))

    stub_request(:post, api).to_return(status: 401, body: { type: "error", error: { type: "authentication_error", message: "bad key" } }.to_json,
                                       headers: { "Content-Type" => "application/json" })
    expect { call }.to raise_error(Ai::Unavailable, I18n.t("ai.errors.disabled"))
    expect(AiRequest.where(status: "error").count).to eq 2
  end

  it "stops at the daily limit without calling the API" do
    stub_const("ENV", ENV.to_h.merge("AI_DAILY_LIMIT" => "2"))
    2.times { AiRequest.create!(user: user, kind: "entry_suggestion", status: "ok") }
    reply

    expect { call }.to raise_error(Ai::Unavailable, I18n.t("ai.errors.daily_limit", limit: 2))
    expect(a_request(:post, api)).not_to have_been_made
  end

  it "is off without credentials" do
    stub_const("ENV", ENV.to_h.except("ANTHROPIC_API_KEY", "AI_ENABLED"))
    expect { call }.to raise_error(Ai::Unavailable, I18n.t("ai.errors.disabled"))
  end
end
