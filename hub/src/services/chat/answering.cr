require "./conversations"
require "./answerers"

module Potluck
  # Writes one answer: waits for a turn, checks the question, asks the model, checks what it writes, and stores it.
  #
  # Nothing is shown before it was checked: the text is held back and released in pieces. That costs a moment, and
  # nobody sees what the check would have refused.
  class Answering
    FIRST = 160 # characters before the first check
    NEXT  = 700
    SEEN  = 200 # characters that are checked again with the next piece, so nothing hides on the seam

    # Answers being written in this process, for the Stop button.
    @@writing = {} of Int64 => Azu::AI::Handle
    @@lock = Mutex.new

    def self.stop(answer_id : Int64) : Nil
      @@lock.synchronize { @@writing[answer_id]? }.try(&.stop)
    end

    # What the page is told. *kind* is waiting, text, help, blocked, stopped, failed or done.
    alias Tell = (String, String) -> Bool

    HELP = <<-TEXT
      It sounds like you are going through something hard. You do not have to do this alone, and a person can help more than I can.

      If you are in danger now, call your local emergency number. You can find a free, confidential helpline in your country at https://findahelpline.com. In the US and Canada, call or text 988. In the UK and Ireland, call 116 123.
      TEXT
    BLOCKED = "This cannot be answered here. The safety page says what is not allowed and why."

    def initialize(@user : ::User, @chat : ::Chat, @answer : ::ChatMessage, @tell : Tell)
      @handle = Azu::AI::Handle.new
      @kept = ""
      @held = ""
      @computer = nil.as(Int64?)
    end

    def run : Nil
      return unless Conversations.begin?(@chat, @answer.id!)
      @@lock.synchronize { @@writing[@answer.id!] = @handle }
      waiting = ->(ahead : Int32) { @tell.call("waiting", ahead.to_s) && !@handle.stopped? }
      ran = ChatQueue.shared.turn(Rounds.sharing?(@user), waiting: waiting) { write }
      finish("stopped") unless ran
    rescue ex : Azu::AI::Stopped
      finish("stopped")
    rescue ex : Azu::AI::Error
      # What the server said can hold a piece of the prompt, so only the kind of error is logged.
      Log.for("potluck.chat").warn { "No answer (#{ex.class.name})" }
      finish("failed")
    rescue ex
      finish("failed")
      raise ex
    ensure
      @@lock.synchronize { @@writing.delete(@answer.id!) }
    end

    private def write : Nil
      prompt = Conversations.prompt(@chat, @answer.id!)
      question = prompt.last?.try(&.text) || return finish("failed")
      case MessageSafety.new.call(question)
      in .ok?      then stream(prompt)
      in .help?    then instead("help", HELP)
      in .blocked? then instead("blocked", BLOCKED)
      in .unknown? then finish("failed")
      end
    end

    TRIES = 2 # members' computers that are asked before the hub's own server is

    # Asks a member's computer. When it fails before anything was shown, another one is asked, and in the end the hub's server.
    private def ask(prompt : Array(Azu::AI::Message)) : Nil
      tried = [] of Int64
      while tried.size < TRIES && (computer = Answerers.pick(@answer.model, tried))
        tried << computer.id
        @computer = computer.id
        begin
          return Answerers.busy(computer) { receive(prompt, computer.address) }
        rescue ex : Azu::AI::Unavailable | Azu::AI::Unusable | Azu::AI::Rejected
          raise ex if ex.is_a?(Unchecked) || !@kept.empty?
          Log.for("potluck.chat").warn { "Computer #{computer.id} did not answer (#{ex.class.name})" }
          @held = ""
        end
      end
      @computer = nil
      receive(prompt, @answer.model)
    end

    private def receive(prompt : Array(Azu::AI::Message), model : String) : Nil
      Azu::AI.stream(prompt, system: system, model: model, max_tokens: 2048, handle: @handle) do |piece|
        @held += piece
        release if @held.size >= (@kept.empty? ? FIRST : NEXT) || !Settings.safety?
      end
    end

    private def stream(prompt : Array(Azu::AI::Message)) : Nil
      state = "done"
      begin
        ask(prompt)
      rescue Azu::AI::CutOff
        state = "cut" # the longest answer: what came is good
      rescue Azu::AI::Stopped
        state = "stopped" # what was held back is not shown: it was not checked
        @held = ""
      end
      release
      @computer.try { |id| Answerers.answered(id, @user) } if state != "stopped"
      finish(state)
    rescue refused : Refused
      instead(refused.message == "help" ? "help" : "blocked", refused.message == "help" ? HELP : BLOCKED)
    end

    private class Refused < Exception
    end

    # The safety check did not answer. Asking another computer would not help.
    private class Unchecked < Azu::AI::Unavailable
    end

    # Checks what is held back, together with the end of what was shown, and shows it.
    private def release : Nil
      return if @held.empty?
      case MessageSafety.new.call(tail + @held)
      in .ok?
        @kept += @held
        shown = @tell.call("text", @held)
        @held = ""
        @handle.stop unless shown
      in .help?
        @handle.stop
        raise Refused.new("help")
      in .blocked?
        @handle.stop
        raise Refused.new("blocked")
      in .unknown?
        @handle.stop
        raise Unchecked.new("the safety check did not answer")
      end
    end

    private def tail : String
      @kept.size > SEEN ? @kept[-SEEN..] : @kept
    end

    private def instead(kind : String, text : String) : Nil
      Conversations.end(@chat, @answer.id!, text, kind, 0_i64, @computer)
      @tell.call(kind, text)
    end

    private def finish(state : String) : Nil
      Conversations.end(@chat, @answer.id!, @kept, state, @handle.tokens_out, @computer)
      @tell.call(state, Markdown.render(@kept))
    end

    private def system : String?
      return unless knows_system?
      text = "You are a helpful assistant made by a community. Answer in the language of the question. Say so when you are not sure."
      own = @user.instructions.try { |sealed| Vault.open(Conversations.instructions_key(@user), sealed) }
      own ? "#{text}\n\nWhat this person wants you to know:\n#{own}" : text
    end

    # Whether the model's form of a conversation has a place for this. mesh-llm would put it before the question otherwise, and
    # a model that never learned such texts answers with nonsense, or not at all. The judges did not measure it like that either.
    private def knows_system? : Bool
      run = ::ReleasedModel.find_by(name: @answer.model).try { |model| ::TrainingRun.find?(model.training_run_id) } || return true
      base = JSON.parse(run.job)["base"]
      form = {"chat_template.jinja", "tokenizer_config.json"}.compact_map { |name| base[name]?.try(&.as_s) }.map { |sha| Blobs.path(sha) }.find { |path| File.exists?(path) }
      form.nil? || File.read(form).includes?("system")
    end
  end
end
