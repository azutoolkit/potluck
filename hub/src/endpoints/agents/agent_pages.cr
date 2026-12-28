module Potluck
  # What the endpoints of /account/agents share.
  module Agents::Pages
    include WebPage

    # The hub's own address. The name is the one the browser used, so it is right for the person reading the page.
    private def hub_address : String
      host = context.request.headers["Host"]? || "localhost"
      local = host.starts_with?("localhost") || host.starts_with?("127.0.0.1") || host.starts_with?("[::1]")
      "#{local ? "http" : "https"}://#{host}"
    end

    # The page can show a token: no browser or proxy may keep it, which `page` says for everyone who is signed in.
    private def agents_page(user : ::User, token : String = "", kind : String = "train") : HtmlPage
      page "agents/index_page", agents: Computers.rows(user), address: hub_address, token: token, command: kind == "train" ? "join" : kind,
        open: Computers.open(user), work: Computers.work(user), counts: Computers.counts(user), shared: Rounds.shared(user),
        on: Computers.on(user).size, answered: Answerers.answers(user), sharing: Rounds.sharing?(user)
    end
  end
end
