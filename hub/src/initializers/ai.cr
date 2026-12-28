# The models the hub asks. Chat goes to members' computers, through the hub's own node in the mesh (MESH_URL, which `potluck mesh`
# opens on this machine), or to a server of the hub's own when none of them can answer (AI_URL).
# The safety check goes to a server of the hub's own (SAFETY_URL), so no member's computer decides what is safe.
# In specs nothing is asked: use `Azu::AI.fake` (azu/ai/testing). See docs/reference/api/ai.md in azu.
require "azu/ai"

module Potluck
  module Settings
    # Without a safety model the check is off, which only development allows: see `check!`.
    def self.safety? : Bool
      !safety_model.empty?
    end

    def self.safety_model : String
      Azu::Env.fetch("SAFETY_MODEL", "")
    end

    # The models that are always offered, by the names the mesh knows them by. Released community models come on top.
    def self.chat_models : Array(String)
      Azu::Env.fetch("CHAT_MODELS", "").split(',').map(&.strip).reject(&.empty?)
    end

    # Answers written at the same time. More wait in line.
    def self.chat_slots : Int32
      Azu::Env.fetch("CHAT_SLOTS", "4").to_i
    end

    # Messages a day: for everybody, and for people whose computers helped in the last 30 days.
    def self.daily(sharing : Bool) : Int32
      Azu::Env.fetch(sharing ? "CHAT_DAILY_SHARING" : "CHAT_DAILY", sharing ? "500" : "50").to_i
    end

    # Production and staging do not start without the safety check.
    def self.check! : Nil
      return unless Azu.strict_environment?
      raise Azu::Configuration::BootError.new("SAFETY_MODEL and SAFETY_URL must be set: the chat does not run unchecked") if !safety? || Azu::Env.fetch("SAFETY_URL", "").empty?
      Vault.secret
    end
  end

  # Asks one computer in the mesh and no other. mesh-llm answers with an error when that computer cannot, instead of choosing
  # another one, and names the one that answered.
  class PinnedMesh < Azu::AI::Http
    TO = "x-mesh-target"
    BY = "x-mesh-served-by"

    def initialize(config : Azu::AI::Configuration, @node : String)
      super(config)
    end

    private def compose(request : Azu::AI::Request, key : Azu::AI::Key?, stream : Bool = false) : Tuple(HTTP::Headers, String)
      headers, body = super
      headers[TO] = @node
      # Always the likeliest word, as `potluck serve` does. mesh-llm would throw dice otherwise.
      fields = JSON.parse(body).as_h
      fields["temperature"] = JSON::Any.new(0_i64)
      body = fields.to_json
      {headers, body}
    end

    private def pieces(response : HTTP::Client::Response, request : Azu::AI::Request, key : Azu::AI::Key?, handle : Azu::AI::Handle, & : String ->) : Azu::AI::Reply
      check(response)
      super(response, request, key, handle) { |text| yield text }
    end

    private def whole(response : HTTP::Client::Response, request : Azu::AI::Request, key : Azu::AI::Key?) : Azu::AI::Reply
      check(response)
      super
    end

    private def check(response : HTTP::Client::Response) : Nil
      return if response.status_code != 200 || response.headers[BY]? == @node
      raise Azu::AI::Unusable.new("Another computer answered than the one that was asked")
    end
  end

  # Sends the safety model's questions to its own server, those for a computer to the mesh, and all others to the hub's server.
  class ModelRouter < Azu::AI::Client
    # `Answerers::Computer#address`
    COMPUTER = /\Amesh\/([0-9a-f]{64})\/([0-9a-f]{64})\z/

    def initialize(@chat : Azu::AI::Http, @safety : Azu::AI::Http?, @safety_model : String, @mesh : Azu::AI::Configuration? = nil)
    end

    def ask(request : Azu::AI::Request) : Azu::AI::Reply
      client, request = pick(request)
      client.ask(request)
    end

    def stream(request : Azu::AI::Request, handle : Azu::AI::Handle, & : String ->) : Azu::AI::Reply
      client, request = pick(request)
      client.stream(request, handle) { |text| yield text }
    end

    private def pick(request : Azu::AI::Request) : {Azu::AI::Http, Azu::AI::Request}
      if found = COMPUTER.match(request.model)
        mesh = @mesh || raise Azu::AI::Unavailable.new("MESH_URL is not set")
        named = Azu::AI::Request.new("#{Answerers::FILE}#{found[2]}", request.messages, request.system, max_tokens: request.max_tokens)
        return {PinnedMesh.new(mesh, found[1]), named}
      end
      safety = @safety if request.model == @safety_model
      {safety || @chat, request}
    end

    def self.install : Nil
      return if Azu::AI::Configuration.test_process?
      url = Azu::Env.fetch("SAFETY_URL", "")
      safety = Azu::AI::Http.new(server(url, Settings.safety_model, Azu::Env.fetch("SAFETY_API_KEY", "none"))) if Settings.safety? && !url.empty?
      mesh = mesh(Azu::Env.fetch("MESH_URL", ""))
      return unless safety || mesh
      config = Azu.current_config.ai
      config.client = new(Azu::AI::Http.new(config), safety, Settings.safety_model, mesh)
    end

    # How the hub's node in the mesh is asked. When a computer fails, `Answering` asks another one, so nothing is tried twice here.
    def self.mesh(url : String) : Azu::AI::Configuration?
      return if url.empty?
      config = server(url, "auto", "none")
      config.retries = 0
      config.deadline = 45.seconds # without a word
      config.stream_deadline = 10.minutes
      config
    end

    private def self.server(url : String, model : String, key : String) : Azu::AI::Configuration
      config = Azu::AI::Configuration.new
      config.provider = Azu::AI::Provider::Custom
      config.url = url
      config.model = model
      config.api_key = key
      config
    end
  end
end
