module Potluck
  # What the endpoints of /account/agents share.
  module Agents::Pages
    include Authentication

    # The hub's own address. The name is the one the browser used, so it is right for the person reading the page.
    private def hub_address : String
      host = context.request.headers["Host"]? || "localhost"
      local = host.starts_with?("localhost") || host.starts_with?("127.0.0.1") || host.starts_with?("[::1]")
      "#{local ? "http" : "https"}://#{host}"
    end

    private def agents_of(user : User) : Array(::Agent)
      ::Agent.where(user_id: user.id!).order(id: :desc).all
    end

    # The page can show a token: no browser or proxy may keep it.
    private def agents_page(user : User, token : String? = nil) : Agents::IndexPage
      header "Cache-Control", "no-store"
      Agents::IndexPage.new(agents_of(user), csrf_tag, hub_address, flash_messages, token, user)
    end

    private def sign_in_first : Agents::IndexPage
      status 303
      header "Location", "/login"
      Agents::IndexPage.none
    end
  end
end
