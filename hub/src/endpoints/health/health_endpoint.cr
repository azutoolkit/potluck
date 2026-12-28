module Potluck::Health
  struct HealthEndpoint
    include Azu::Endpoint(HealthRequest, HealthPage)

    get "/health"
    public!

    def call : HealthPage
      HealthPage.new(
        status: "ok",
        version: Potluck::VERSION,
        timestamp: Time.utc
      )
    end
  end
end
