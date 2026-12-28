require "crypto/bcrypt/password"
require "../../services/auth_telemetry"

module Potluck
  struct Registrations::CreateEndpoint
    include Azu::Endpoint(Registrations::CreateRequest, Azu::Response::Empty)
    include Authentication

    post "/register"
    public!

    def call : Azu::Response::Empty
      throttle_register!
      email = create_request.email.strip.downcase
      return email_taken if User.find_by(email: email)
      return name_taken if User.find_by(handle: create_request.handle)

      begin
        User.new(email: email, password_digest: Crypto::Bcrypt::Password.create(create_request.password).to_s, handle: create_request.handle).save!
      rescue ex
        # another request registered the same email or name first
        return email_taken if User.find_by(email: email)
        return name_taken if User.find_by(handle: create_request.handle)
        raise ex
      end

      AzuAuthTelemetry.record("sign-up", "accepted")
      Session.session.flash["notice"] = "Account created: sign in"
      redirect to: "/login", status: 303
    rescue ex : Azu::Response::RateLimitError
      AzuAuthTelemetry.record("sign-up", "throttled")
      raise ex
    end

    # Saying so reveals which emails are registered; that is accepted here for a usable form.
    private def email_taken : Azu::Response::Empty
      AzuAuthTelemetry.record("sign-up", "rejected")
      Session.session.flash["error"] = "That email is already registered"
      redirect to: "/register", status: 303
    end

    private def name_taken : Azu::Response::Empty
      AzuAuthTelemetry.record("sign-up", "rejected")
      Session.session.flash["error"] = "Someone has this name already"
      redirect to: "/register", status: 303
    end
  end
end
