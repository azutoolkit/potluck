# The models the hub asks. Chat goes to the mesh of members' computers (AI_URL: mesh-llm's address on this machine).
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

  # Sends the safety model's questions to its own server, and all others to the mesh.
  class ModelRouter < Azu::AI::Client
    def initialize(@chat : Azu::AI::Client, @safety : Azu::AI::Client, @safety_model : String)
    end

    def ask(request : Azu::AI::Request) : Azu::AI::Reply
      pick(request).ask(request)
    end

    def stream(request : Azu::AI::Request, handle : Azu::AI::Handle, & : String ->) : Azu::AI::Reply
      pick(request).stream(request, handle) { |text| yield text }
    end

    private def pick(request : Azu::AI::Request) : Azu::AI::Client
      request.model == @safety_model ? @safety : @chat
    end

    def self.install : Nil
      url = Azu::Env.fetch("SAFETY_URL", "")
      return if url.empty? || !Settings.safety? || Azu::AI::Configuration.test_process?
      safety = Azu::AI::Configuration.new
      safety.provider = Azu::AI::Provider::Custom
      safety.url = url
      safety.model = Settings.safety_model
      safety.api_key = Azu::Env.fetch("SAFETY_API_KEY", "none")
      config = Azu.current_config.ai
      config.client = new(Azu::AI::Http.new(config), Azu::AI::Http.new(safety), Settings.safety_model)
    end
  end
end
