require "../../models/*"
require "./vault"

module Potluck
  # A person's chats. Texts are encrypted on the way to the database, and every query here names the person.
  module Conversations
    ROOM = 12_000 # characters of earlier messages that are sent along

    record Line, id : Int64, role : String, text : String, state : String, model : String do
      def from_person? : Bool
        role == "user"
      end
    end

    def self.find(user : ::User, id : Int64) : ::Chat
      ::Chat.find_by(id: id, user_id: user.id!) || raise Rounds::Refused.new("There is no such chat", HTTP::Status::NOT_FOUND)
    end

    def self.list(user : ::User) : Array({id: Int64, title: String, at: String})
      ::Chat.where(user_id: user.id!).order(updated_at: :desc).limit(200).all.map do |chat|
        {id: chat.id!, title: title(chat), at: chat.updated_at.try(&.to_utc.to_s("%Y-%m-%dT%H:%M:%SZ")) || ""}
      end
    end

    # Instructions belong to a person and not to a chat: a negative number is no chat's id.
    def self.instructions_key(user : ::User) : Int64
      -user.id!
    end

    # What the person wants every model to know. It is encrypted like a chat.
    def self.instructions(user : ::User) : String
      user.instructions.try { |sealed| Vault.open(instructions_key(user), sealed) } || ""
    end

    def self.instruct(user : ::User, text : String) : Nil
      user.instructions = text.empty? ? nil : Vault.seal(instructions_key(user), text)
      user.save!
    end

    # A chat as plain text, for the person to keep.
    def self.text(chat : ::Chat) : String
      ([title(chat)] + lines(chat).map { |line| "#{line.from_person? ? "You" : line.model}:\n#{line.text}" }).join("\n\n---\n\n") + "\n"
    end

    def self.title(chat : ::Chat) : String
      Vault.open(chat.id!, chat.title)
    end

    def self.rename(chat : ::Chat, title : String) : Nil
      chat.title = Vault.seal(chat.id!, title)
      save(chat)
    end

    def self.lines(chat : ::Chat) : Array(Line)
      ::ChatMessage.where(chat_id: chat.id!).order(id: :asc).all.map do |message|
        text = message.body.empty? ? "" : Vault.open(chat.id!, message.body)
        Line.new(message.id!, message.role, text, message.state, message.model)
      end
    end

    # The question and the place for its answer. A chat begins with its first question.
    def self.ask(user : ::User, chat : ::Chat?, text : String, model : String) : {::Chat, ::ChatMessage}
      Potluck.atomically do
        count!(user)
        chat ||= begin
          made = ::Chat.new(user.id!, "", model)
          made.save!
          made
        end
        chat.model = model
        chat.title = Vault.seal(chat.id!, headline(text)) if chat.title.empty?
        save(chat)
        add(chat, "user", text, "done", "")
        {chat, add(chat, "assistant", "", "pending", model)}
      end
    end

    # Another answer to the last question, or to an earlier one after it was changed. What came after it goes.
    def self.again(user : ::User, chat : ::Chat, message_id : Int64, text : String?, model : String) : ::ChatMessage
      Potluck.atomically do
        count!(user)
        question = ::ChatMessage.find_by(id: message_id, chat_id: chat.id!, role: "user") || raise Rounds::Refused.new("There is no such message", HTTP::Status::NOT_FOUND)
        ::ChatMessage.where(chat_id: chat.id!).where { id > message_id }.all.each(&.delete!)
        if text
          question.body = Vault.seal(chat.id!, text)
          question.save!
        end
        chat.model = model
        save(chat)
        add(chat, "assistant", "", "pending", model)
      end
    end

    # Marks the answer as being written, once: a second reader of the same answer gets false.
    def self.begin?(chat : ::Chat, answer_id : Int64) : Bool
      Potluck.atomically do
        answer = ::ChatMessage.lock(:update).where(id: answer_id, chat_id: chat.id!).first
        next false unless answer && answer.state == "pending"
        answer.state = "writing"
        answer.save!
        true
      end
    end

    # *computer* is the member's computer that wrote the text.
    def self.end(chat : ::Chat, answer_id : Int64, text : String, state : String, tokens : Int64, computer : Int64? = nil) : Nil
      ::ChatMessage.update_by({:id => answer_id, :chat_id => chat.id!} of Symbol => DB::Any,
        {:body => text.empty? ? "" : Vault.seal(chat.id!, text), :state => state, :tokens => tokens.to_i, :agent_id => computer} of Symbol => DB::Any)
    end

    # What a model is sent: the last messages that fit, beginning and ending with the person's.
    def self.prompt(chat : ::Chat, before : Int64) : Array(Azu::AI::Message)
      room = ROOM
      picked = [] of Line
      lines(chat).select { |line| line.id < before && !line.text.empty? }.reverse_each do |line|
        break if !picked.empty? && (room -= line.text.size) < 0
        picked << line
      end
      picked.reverse!
      while (line = picked.first?) && !line.from_person?
        picked.shift
      end
      picked.map { |line| line.from_person? ? Azu::AI::Message.user(line.text) : Azu::AI::Message.assistant(line.text) }
    end

    # From now on no member's computer gets anything of this chat. Writes only this column, so that nothing takes it back.
    def self.keep(chat : ::Chat) : Nil
      ::Chat.update_by({:id => chat.id!} of Symbol => DB::Any, {:sensitive => true} of Symbol => DB::Any)
    end

    # As the database has it: another answer in the same chat may have changed it.
    def self.kept?(chat : ::Chat) : Bool
      ::Chat.find?(chat.id!).try(&.sensitive) != false
    end

    def self.delete(chat : ::Chat) : Nil
      Potluck.atomically do
        ::ChatMessage.where(chat_id: chat.id!).all.each(&.delete!)
        chat.delete!
      end
    end

    # How many questions the person asked since midnight (UTC), and how many a day has.
    def self.allowance(user : ::User) : {Int32, Int32}
      Usage.shared.of(user)
    end

    # Saves the title and the model. An answer that is written meanwhile may have marked the chat, and that stays.
    private def self.save(chat : ::Chat) : Nil
      Potluck.atomically do
        chat.sensitive ||= ::Chat.lock(:update).where(id: chat.id!).first.try(&.sensitive) || false
        chat.save!
      end
    end

    private def self.count!(user : ::User) : Nil
      raise Rounds::Refused.new("That was your last message for today. Share your computer to get more", HTTP::Status::TOO_MANY_REQUESTS) unless Usage.shared.take(user)
    end

    private def self.add(chat : ::Chat, role : String, text : String, state : String, model : String) : ::ChatMessage
      message = ::ChatMessage.new(chat.id!, role, text.empty? ? "" : Vault.seal(chat.id!, text), model, state, 0)
      message.save!
      message
    end

    private def self.headline(text : String) : String
      line = text.strip.lines.first? || "New chat"
      line.size > 60 ? "#{line[0, 57].rstrip}..." : line
    end
  end

  # Messages of today, counted in Redis: deleting a chat does not give them back.
  class Usage
    REDIS = Azu::Redis.acquire

    class_getter shared : Usage { new }

    def of(user : ::User) : {Int32, Int32}
      used = REDIS.run(&.get(key(user))).try(&.to_s.to_i?) || 0
      {used, Settings.daily(Rounds.sharing?(user))}
    end

    def take(user : ::User) : Bool
      used, most = of(user)
      return false if used >= most

      REDIS.run { |redis| redis.expire(key(user), 172_800) if redis.incr(key(user)) == 1 }
      true
    end

    private def key(user : ::User) : String
      "potluck:messages:#{Azu::Clock.now.to_utc.to_s("%F")}:#{user.public_id!}"
    end
  end

  # The models people can choose.
  module ModelList
    def self.names : Array(String)
      ::ReleasedModel.where(status: "released").order(id: :desc).all.map(&.name) + Settings.chat_models
    end

    # The models with the public work behind each. A model that no run here made has none.
    def self.shown
      runs = ::TrainingRun.where(id: ::ReleasedModel.where(status: "released").all.map(&.training_run_id)).all.to_h { |run| {run.slug, run} }
      names.map do |name|
        run = runs[name]?
        {name: name, slug: run.try(&.slug) || "", work: run ? ::Contribution.where(training_run_id: run.id!, status: "accepted").count : 0_i64}
      end
    end

    # "auto" is the community's newest model.
    def self.pick(asked : String) : String
      known = names
      raise Rounds::Refused.new("No model is online yet") if known.empty?
      known.includes?(asked) ? asked : known.first
    end
  end
end
