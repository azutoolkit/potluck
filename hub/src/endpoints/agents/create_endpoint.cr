require "./agent_pages"

module Potluck
  # Creates an agent and shows its token, once. It answers with the page instead of a redirect, so that the token is
  # never stored anywhere on its way to the person, not even in the session.
  struct Agents::CreateEndpoint
    include Azu::Endpoint(Agents::CreateRequest, Agents::IndexPage)
    include Agents::Pages

    # How many agents one person can have at a time.
    MOST = 20

    post "/account/agents"
    humans_only!

    def call : Agents::IndexPage
      user = current_user || return sign_in_first
      if agents_of(user).count(&.revoked_at.nil?) >= MOST
        raise Azu::Response::Error.new("You have #{MOST} computers", HTTP::Status::CONFLICT, ["Revoke one you no longer use first"])
      end

      raise Azu::Response::Forbidden.new if create_request.kind == "judge" && !user.maintainer?

      token = Azu::Auth::AgentToken.generate(AgentAccess::PREFIX)
      ::Agent.new(user.id!, create_request.name.strip, Azu::Auth::AgentToken.digest(token), Azu::Auth::AgentToken.hint(token), kind: create_request.kind).save!
      agents_page(user, token)
    end
  end
end
