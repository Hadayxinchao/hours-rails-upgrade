module Ai
  # Expected and temporary (not configured, daily limit, rate limited): the UI
  # says so instead of failing.
  class Unavailable < Error; end
end
