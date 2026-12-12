module Hours
  def self.google_analytics_id
    ENV["GOOGLE_ANALYTICS_KEY"]
  end

  def self.helpful_url
    ENV["HELPFUL_URL"]
  end

  def self.helpful_account
    ENV["HELPFUL_ACCOUNT"]
  end

  def self.helpful_enabled?
    if Hours.helpful_url.try(:empty) || Hours.helpful_account.try(:empty?)
      raise <<-MSG
      Helpful account not configured,
      to disable helpful support remove
      the HELPFUL_URL and HELPFUL_ACCOUNT env variables and restart your server.
      If you do wish to enable support, please configure these.
      MSG
    elsif !Hours.helpful_url && !Hours.helpful_account
      false
    else
      true
    end
  end

  def self.single_tenant_mode?
    ENV["SINGLE_TENANT_MODE"] == "true"
  end

  # Public demo deployment: seeds a demo account, resets it nightly and
  # blocks the few actions that would lock other visitors out.
  def self.demo_mode?
    ENV["DEMO_MODE"] == "true"
  end

  # AI features (phase 2, step 5) are off unless the server has Claude API
  # credentials: ANTHROPIC_API_KEY, or AI_ENABLED=true when the SDK finds
  # credentials another way (e.g. `ant auth login` on a developer machine).
  def self.ai_enabled?
    ENV["ANTHROPIC_API_KEY"].present? || ENV["AI_ENABLED"] == "true"
  end

  # Requests per user per day; the public demo gets a lower default.
  def self.ai_daily_limit
    Integer(ENV.fetch("AI_DAILY_LIMIT") { demo_mode? ? 10 : 100 })
  end

  def self.cache_id
    @@cache_id ||= Time.current.to_s
  end
end
