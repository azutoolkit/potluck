module Potluck::Health
  struct HealthRequest
    include Azu::Request
    # No parameters needed for health check
  end
end
