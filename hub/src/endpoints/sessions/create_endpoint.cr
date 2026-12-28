require "../../services/auth_telemetry"

module Potluck
  struct Sessions::CreateEndpoint
    include Azu::Endpoint(Sessions::CreateRequest, Azu::Response::Empty)
    include Authentication

    post "/login"
    public!

    def call : Azu::Response::Empty
      email = create_request.email.strip.downcase
      throttle_login!(email)
      unless user = authenticate(email, create_request.password)
        AzuAuthTelemetry.record("sign-in", "rejected")
        Session.session.flash["error"] = "Invalid email or password"
        return redirect to: "/login", status: 303
      end

      Session.session.current_session.user_id = user.id
      Session.session.current_session.csrf = nil # forms from before the sign-in are worth nothing after it
      Session.session.regenerate_id              # a new session id, so a planted one is worthless (session fixation)
      AzuAuthTelemetry.record("sign-in", "accepted")
      wanted = Session.session.current_session.wanted
      Session.session.current_session.wanted = nil
      redirect to: wanted || "/chat", status: 303
    rescue ex : Azu::Response::RateLimitError
      AzuAuthTelemetry.record("sign-in", "throttled")
      raise ex
    end
  end
end
