module Potluck
  # A person's agents. `token` is the token of the agent just created: this one answer is the only place it is shown.
  struct Agents::IndexPage
    include Azu::Response::Negotiable
    include Azu::Templates::Renderable

    def initialize(@agents : Array(::Agent), @csrf_tag : String, @address : String, @messages : Hash(String, String), @token : String? = nil, @user : ::User? = nil)
    end

    # What a visitor who is not signed in gets: the endpoint redirects them.
    def self.none : Agents::IndexPage
      new([] of ::Agent, "", "", {} of String => String)
    end

    def render_html : String
      return "" if @address.empty?
      active, revoked = @agents.partition(&.revoked_at.nil?)
      view data: {
        "agents"     => active.map { |agent| row(agent) },
        "revoked"    => revoked.map { |agent| row(agent) },
        "csrf_tag"   => @csrf_tag,
        "address"    => @address,
        "messages"   => @messages,
        "token"      => @token || "",
        "app_name"   => "potluck",
        "no_agents"  => active.empty?,
        "signed_in"  => true,
        "maintainer" => @user.try(&.maintainer?) || false,
        "judge"      => @token ? @agents.max_by(&.id!).kind == "judge" : false,
      }
    end

    # Never the digest.
    private def row(agent : ::Agent) : Hash(String, String)
      {
        "id"      => agent.id.to_s,
        "name"    => agent.name,
        "kind"    => agent.kind || "train",
        "hint"    => agent.token_hint,
        "created" => day(agent.created_at),
        "used"    => day(agent.last_used_at),
        "revoked" => day(agent.revoked_at),
      }
    end

    private def day(time : Time?) : String
      time ? time.to_s("%Y-%m-%d") : ""
    end
  end
end
