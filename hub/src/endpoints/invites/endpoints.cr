require "../../services/invites"

module Potluck
  struct Connect::InviteEndpoint
    include Azu::Endpoint(Connect::InviteRequest, HtmlPage)
    include WebPage

    get "/invite/:token"
    humans_only!

    def call : HtmlPage
      page "invites/show", token: invite_request.token, known: Invites.open?(invite_request.token)
    end
  end

  struct Connect::AcceptInviteEndpoint
    include Azu::Endpoint(Connect::InviteRequest, Azu::Response::Empty)
    include WebPage

    post "/invite/:token"
    humans_only!

    def call : Azu::Response::Empty
      me = current_user || return go("/login")
      if Invites.accept(me, invite_request.token)
        notice "You are a maintainer now"
        return go "/maintainer"
      end
      Session.session.flash["error"] = "This invitation was used already, or it is older than two days"
      go "/account"
    end
  end
end
