module Potluck
  # Sends a visitor who opens a page of their own to the sign-in form. Programs get a plain 401 from azu.
  class SignInFirst
    include HTTP::Handler

    def call(context : HTTP::Server::Context)
      request = context.request
      page = request.method == "GET" && AgentAccess::PATHS.none? { |path| request.path.starts_with?(path) }
      if page && !Azu.current_config.router.public_route?(context) && context.principal?.nil? && SignedIn.principal.nil?
        context.response.status = HTTP::Status::SEE_OTHER
        context.response.headers["Location"] = "/login"
        return
      end
      call_next(context)
    end
  end

  # The person of the session's cookie, for the authentication stage.
  module SignedIn
    extend Authentication

    def self.principal : Azu::Auth::Principal?
      current_user.try(&.principal)
    end
  end
end
