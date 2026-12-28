require "./agent_pages"

module Potluck
  struct Agents::IndexEndpoint
    include Azu::Endpoint(Agents::IndexRequest, Agents::IndexPage)
    include Agents::Pages

    get "/account/agents"
    humans_only!

    def call : Agents::IndexPage
      user = current_user || return sign_in_first
      agents_page(user)
    end
  end
end
