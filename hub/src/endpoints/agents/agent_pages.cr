module Potluck
  # What the endpoints of /account/agents share.
  module Agents::Pages
    include WebPage

    # Where the `potluck` command comes from. An archive, so that nobody needs Git or a copy of the project.
    PACKAGE = "https://github.com/azutoolkit/potluck/archive/refs/heads/main.zip#subdirectory=trainer"

    # The page can show a token: no browser or proxy may keep it, which `page` says for everyone who is signed in.
    private def agents_page(user : ::User, token : String = "", kind : String = "train") : HtmlPage
      page "agents/index_page", agents: Computers.rows(user), address: hub_address, package: PACKAGE, token: token, command: kind == "train" ? "join" : kind,
        open: Computers.open(user), work: Computers.work(user), counts: Computers.counts(user), shared: Rounds.shared(user),
        on: Computers.on(user).size, answered: Answerers.answers(user), sharing: Rounds.sharing?(user)
    end
  end
end
