module Potluck
  module Chats; end

  # What the chat's endpoints share. A chat is only ever looked up together with its person.
  module Chats::Mine
    include WebPage

    private def chat!(id : Int64) : ::Chat
      chat = Conversations.find(user!, id)
      authorize chat, ChatPolicy, :read?, hide: true
      chat
    end

    private def chat_page(chat : ::Chat?) : HtmlPage
      person = user!
      used, most = Conversations.allowance(person)
      lines = chat ? Conversations.lines(chat) : [] of Conversations::Line
      page "chat/show", chats: Conversations.list(person).map { |one| one.merge({day: one[:at][0, 10], now: one[:id] == chat.try(&.id)}) }, chat: chat.try { |one| {id: one.id, title: Conversations.title(one)} },
        lines: lines.map { |line| {id: line.id, mine: line.from_person?, text: line.text, html: line.from_person? ? "" : Markdown.render(line.text), state: line.state, model: line.model} },
        models: ModelList.shown, model: chat.try(&.model) || "auto", used: used, most: most, sharing: Rounds.sharing?(person),
        safety: Settings.safety?, kept: chat ? Conversations.kept?(chat) : false, instructions: Conversations.instructions(person),
        blank_line: {id: "", text: "", html: "", state: "pending", model: ""}, blank_chat: {id: "", title: "", at: "", day: "", now: true}
    end
  end

  struct Chats::IndexEndpoint
    include Azu::Endpoint(Web::NoneRequest, HtmlPage)
    include Chats::Mine

    get "/chat"
    humans_only!

    def call : HtmlPage
      return sign_in_first unless current_user
      chat_page(nil)
    end
  end

  struct Chats::ShowEndpoint
    include Azu::Endpoint(Web::IdRequest, HtmlPage)
    include Chats::Mine

    get "/chat/:id"
    humans_only!

    def call : HtmlPage
      return sign_in_first unless current_user
      chat_page(chat!(id_request.id))
    end
  end

  # Takes a question. The answer is read from the address this gives.
  struct Chats::AskEndpoint
    include Azu::Endpoint(Web::AskRequest, JsonAnswer)
    include Chats::Mine

    post "/chat"
    humans_only!

    def call : JsonAnswer
      content_type "application/json"
      sent = ask_request
      raise Rounds::Refused.new("Write a message first", HTTP::Status::UNPROCESSABLE_ENTITY) if sent.text.blank?
      person = user!
      chat = sent.chat > 0 ? chat!(sent.chat) : nil
      chat, answer = Conversations.ask(person, chat, sent.text, ModelList.pick(sent.model))
      question = ::ChatMessage.where(chat_id: chat.id!, role: "user").order(id: :desc).first
      JsonAnswer.new({chat: chat.id, title: Conversations.title(chat), question: question.try(&.id), answer: answer.id, model: answer.model})
    end
  end

  # Another answer, to the same question or to a changed one.
  struct Chats::AgainEndpoint
    include Azu::Endpoint(Web::AgainRequest, JsonAnswer)
    include Chats::Mine

    post "/chat/:id/again"
    humans_only!

    def call : JsonAnswer
      content_type "application/json"
      sent = again_request
      chat = chat!(sent.id)
      answer = Conversations.again(user!, chat, sent.message, sent.text.presence, ModelList.pick(sent.model))
      JsonAnswer.new({chat: chat.id, answer: answer.id, model: answer.model})
    end
  end

  # Writes the answer while it is read. A closed page or the Stop button ends the work.
  struct Chats::AnswerEndpoint
    include Azu::Endpoint(Web::AnswerRequest, Azu::Response::EventStream)
    include Chats::Mine

    get "/chat/:id/answers/:answer"
    humans_only!

    def call : Azu::Response::EventStream
      person = user!
      chat = chat!(answer_request.id)
      answer = ::ChatMessage.find_by(id: answer_request.answer, chat_id: chat.id!, role: "assistant") ||
               raise Rounds::Refused.new("There is no such answer", HTTP::Status::NOT_FOUND)
      Azu::Response::EventStream.new(heartbeat: 5.seconds) do |source|
        tell = ->(kind : String, text : String) { source.send({kind: kind, text: text}.to_json) }
        Answering.new(person, chat, answer, tell).run
      end
    end
  end

  struct Chats::StopEndpoint
    include Azu::Endpoint(Web::AnswerRequest, JsonAnswer)
    include Chats::Mine

    post "/chat/:id/answers/:answer/stop"
    humans_only!

    def call : JsonAnswer
      content_type "application/json"
      chat = chat!(answer_request.id)
      ::ChatMessage.find_by(id: answer_request.answer, chat_id: chat.id!).try { |answer| Answering.stop(answer.id!) }
      JsonAnswer.new({ok: true})
    end
  end

  struct Chats::ReportEndpoint
    include Azu::Endpoint(Web::ReportRequest, JsonAnswer)
    include Chats::Mine

    post "/chat/:id/answers/:answer/report"
    humans_only!

    def call : JsonAnswer
      content_type "application/json"
      Reports.add(user!, chat!(report_request.id), report_request.answer, report_request.reason.strip)
      JsonAnswer.new({ok: true})
    end
  end

  struct Chats::RenameEndpoint
    include Azu::Endpoint(Web::TitleRequest, JsonAnswer)
    include Chats::Mine

    post "/chat/:id/title"
    humans_only!

    def call : JsonAnswer
      content_type "application/json"
      Conversations.rename(chat!(title_request.id), title_request.title.strip)
      JsonAnswer.new({ok: true})
    end
  end

  struct Chats::DeleteEndpoint
    include Azu::Endpoint(Web::IdRequest, Azu::Response::Empty)
    include Chats::Mine

    post "/chat/:id/delete"
    humans_only!

    def call : Azu::Response::Empty
      Conversations.delete(chat!(id_request.id))
      go "/chat"
    end
  end

  struct Chats::TextEndpoint
    include Azu::Endpoint(Web::IdRequest, JsonAnswer)
    include Chats::Mine

    get "/chat/:id/text"
    humans_only!

    def call : JsonAnswer
      chat = chat!(id_request.id)
      content_type "text/plain; charset=utf-8"
      header "Content-Disposition", %(attachment; filename="potluck-chat-#{chat.id}.txt")
      header "Cache-Control", "no-store"
      JsonAnswer.raw(Conversations.text(chat))
    end
  end

  # What the person wants every model to know, saved from the chat page.
  struct Chats::InstructionsEndpoint
    include Azu::Endpoint(Web::InstructionsRequest, JsonAnswer)
    include Chats::Mine

    post "/account/instructions"
    humans_only!

    def call : JsonAnswer
      content_type "application/json"
      Conversations.instruct(user!, instructions_request.instructions.strip)
      JsonAnswer.new({ok: true})
    end
  end

  # All chats as one file, for the person to keep.
  struct Chats::ExportEndpoint
    include Azu::Endpoint(Web::NoneRequest, JsonAnswer)
    include Chats::Mine

    get "/account/chats.json"
    humans_only!

    def call : JsonAnswer
      person = user!
      content_type "application/json"
      header "Content-Disposition", %(attachment; filename="potluck-chats.json")
      header "Cache-Control", "no-store"
      chats = ::Chat.where(user_id: person.id!).order(id: :asc).all.map do |chat|
        {title: Conversations.title(chat), messages: Conversations.lines(chat).map { |line| {role: line.role, text: line.text, model: line.model} }}
      end
      JsonAnswer.new({chats: chats})
    end
  end
end
