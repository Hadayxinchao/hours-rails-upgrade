describe "Health check", type: :request do
  it "answers on any host without signing in" do
    %w[www.example.com acme.example.com 10.0.0.5].each do |host|
      host! host
      get "/up"
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq "ok"
    end
  end

  it "reports 503 when the database doesn't answer" do
    connection = ActiveRecord::Base.connection
    allow(connection).to receive(:select_value).and_call_original
    allow(connection).to receive(:select_value).with("SELECT 1").and_raise(ActiveRecord::ConnectionNotEstablished)
    get "/up"
    expect(response).to have_http_status(:service_unavailable)
  end
end
