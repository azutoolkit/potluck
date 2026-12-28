require "../../services/connections"

module Potluck
  module Connect::Codes
    # As people type them: small letters, spaces, without the line.
    private def clean(code : String) : String
      letters = code.upcase.gsub(/[^A-Z]/, "")
      letters.size == 8 ? letters.insert(4, '-') : letters
    end

    # Guessing codes is as slow as guessing passwords.
    private def throttle! : Nil
      AuthThrottle.address.attempt!(AuthThrottle.client_address(context.request))
    end
  end

  # A computer asks to be connected. Anybody can ask: it is a person's decision that gives it anything.
  struct Connect::AskEndpoint
    include Azu::Endpoint(Connect::AskRequest, JsonAnswer)
    include Connect::Codes

    post "/connect/ask"
    description "Asks to connect a computer, and gets the code its owner has to allow."
    public!

    def call : JsonAnswer
      throttle!
      content_type "application/json"
      code = Connections.ask(ask_request.name.strip, Array(Connections::Part).from_json(ask_request.parts))
      JsonAnswer.new({code: code, seconds: Connections::LIFE.total_seconds.to_i})
    rescue JSON::ParseException
      raise Rounds::Refused.new("The list cannot be read", HTTP::Status::UNPROCESSABLE_ENTITY)
    end
  end

  struct Connect::StateEndpoint
    include Azu::Endpoint(Connect::StateRequest, JsonAnswer)

    post "/connect/state"
    description "Whether the owner has decided: waiting, connected or refused."
    public!

    def call : JsonAnswer
      content_type "application/json"
      JsonAnswer.new({state: Connections.state(state_request.digest)})
    end
  end

  # Both have no cookie and no form, so there is nothing another site could abuse.
  {"/connect/ask", "/connect/state"}.each { |path| Azu::Handler::CSRF.exempt(path) }

  # Where a code can be typed.
  struct Connect::CodeEndpoint
    include Azu::Endpoint(Connect::CodeRequest, HtmlPage)
    include Connect::Codes
    include WebPage

    get "/connect"
    humans_only!

    def call : HtmlPage
      code = clean(code_request.code)
      go "/connect/#{code}" if code.matches?(Connections::CODE)
      page "connect/code"
    end
  end

  struct Connect::ShowEndpoint
    include Azu::Endpoint(Connect::CodeRequest, HtmlPage)
    include Connect::Codes
    include WebPage

    get "/connect/:code"
    humans_only!

    def call : HtmlPage
      throttle!
      me = current_user || return sign_in_first
      code = clean(code_request.code)
      wanted = Connections.find(code)
      page "connect/show", code: code, known: !wanted.nil?, name: wanted.try(&.name) || "", kinds: wanted.try(&.parts.map(&.kind)) || [] of String,
        careful: wanted.try(&.careful?) || false, allowed: wanted ? !wanted.careful? || me.maintainer? : false
    end
  end

  struct Connect::DecideEndpoint
    include Azu::Endpoint(Connect::DecideRequest, Azu::Response::Empty)
    include Connect::Codes
    include WebPage

    post "/connect/:code"
    humans_only!

    def call : Azu::Response::Empty
      throttle!
      me = current_user || return go("/login")
      code = clean(decide_request.code)
      if decide_request.decision == "refuse"
        Connections.refuse(code)
        notice "Refused. That computer cannot do anything"
        return go "/account/agents"
      end
      begin
        wanted = Connections.find(code)
        if wanted && wanted.careful? && clean(decide_request.typed) != code
          Session.session.flash["error"] = "That is not the code of this request. Type the one your own terminal shows"
          return go "/connect/#{code}"
        end
        name = decide_request.name.strip.presence || wanted.try(&.name) || "Computer"
        Connections.allow(me, code, name)
        notice "#{name} is connected. It goes on by itself now"
      rescue ex : Rounds::Refused
        Session.session.flash["error"] = ex.title
      end
      go "/account/agents"
    end
  end
end
