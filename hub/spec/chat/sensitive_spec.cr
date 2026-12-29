require "../support/world"
require "../support/whole_app"
require "azu/ai/testing"

private SENSITIVE = "my landlord won't give me my deposit back"
private HARMLESS  = "what is the longest river in africa"

private def letters(letter : Char) : String
  letter.to_s * 64
end

# Two approved computers that are there and have the model.
private def computers : Nil
  model = ReleasedModel.new(World.running.id!, "small", "released")
  model.file = letters('f')
  model.save!
  there = {'a', 'b'}.map do |letter|
    agent, _ = World.computer(World.user, "answer")
    Potluck::Answerers.introduce(agent, letters(letter), "eyJdoor#{letter}0000000")
    Potluck::Answerers.approve(World.user("maintainer"), agent.id!)
    Potluck::Answerers::There.from_json({owner: letters(letter), node: letters(letter), models: ["#{Potluck::Answerers::FILE}#{letters('f')}"]}.to_json)
  end
  center, _ = World.computer(World.user("maintainer"), "mesh")
  Potluck::Answerers.introduce(center, letters('c'), "eyJcenter00000")
  Potluck::Answerers.report(center, there.to_a)
end

private def write(user : User, chat : Chat, message : ChatMessage) : Array(String)
  told = [] of String
  Potluck::Answering.new(user, chat, message, ->(kind : String, _text : String) { told << kind; true }).run
  told
end

private def ask(user : User, question : String, chat : Chat? = nil) : {Chat, Array(String), ChatMessage}
  chat, message = Potluck::Conversations.ask(user, chat, question, "small")
  told = write(user, chat, message)
  {Chat.find!(chat.id!), told, ChatMessage.find!(message.id!)}
end

private def to_members(fake) : Int32
  fake.requests.count(&.model.starts_with?("mesh/"))
end

describe Potluck::Sensitive do
  it "finds what docs/sensitive.md promises, on the everyday questions" do
    {"health", "law", "money", "crisis"}.each do |subject|
      questions = File.read_lines("#{__DIR__}/../../../trainer/experiments/sensitive/#{subject}.txt")
      questions.size.should eq(100)
      questions.count { |question| Potluck::Sensitive.sensitive?(question) }.should be >= 95
    end
  end

  it "says yes to what it cannot read" do
    ["Mein Vermieter zahlt die Kaution nicht zurück", "¿Qué puedo tomar para el dolor de cabeza?", "我的头很疼", "xqzt vrrgl plomf"].each do |text|
      Potluck::Sensitive.sensitive?(text).should be_true
    end
  end

  it "finds one sensitive sentence in a long text" do
    long = "#{HARMLESS}. " * 40
    Potluck::Sensitive.sensitive?(long).should be_false
    Potluck::Sensitive.sensitive?(long + SENSITIVE + ". " + long).should be_true
  end

  it "says no to a greeting, a sum and nothing" do
    ["hello", "Thanks!", "2 + 2 = ?", ""].each { |text| Potluck::Sensitive.sensitive?(text).should be_false }
  end
end

describe "A sensitive question" do
  after_each { Azu::AI.unfake }

  it "never reaches a member's computer, also not later in the same chat" do
    computers
    fake = Azu::AI.fake { |_request| "ok" }
    user = World.user
    chat, told, message = ask(user, SENSITIVE)
    told.first.should eq("kept")
    told.last.should eq("done")
    {chat.sensitive, message.agent_id}.should eq({true, nil})

    3.times { chat = ask(user, HARMLESS, chat)[0] }
    # Neither when the sensitive question itself is changed or gone.
    first = Potluck::Conversations.lines(chat).first
    write(user, chat, Potluck::Conversations.again(user, chat, first.id, HARMLESS, "small"))
    # Nor when it was renamed by a request that had read it before.
    old = Chat.find!(chat.id!)
    old.sensitive = false
    Potluck::Conversations.rename(old, "another title")
    ask(user, HARMLESS, old)
    fake.requests.map(&.model).uniq!.should eq(["small"])
  end

  it "keeps a chat that began harmless from then on" do
    computers
    fake = Azu::AI.fake { |_request| "ok" }
    user = World.user
    chat, told, message = ask(user, HARMLESS)
    told.should_not contain("kept")
    message.agent_id.should_not be_nil
    to_members(fake).should eq(1)
    ask(user, SENSITIVE, chat)
    ask(user, HARMLESS, chat)
    to_members(fake).should eq(1)
  end

  it "waits when the hub's own server is away, and goes to nobody else" do
    computers
    fake = Azu::AI.fake { |request| request.model == "small" ? raise Azu::AI::Unavailable.new("down") : "never" }
    chat, told, message = ask(World.user, SENSITIVE)
    told.last.should eq("away")
    {message.state, message.agent_id, chat.sensitive}.should eq({"away", nil, true})
    to_members(fake).should eq(0)
  end

  it "is also one that stands in the person's instructions, or in an earlier message that nobody checked" do
    computers
    fake = Azu::AI.fake { |_request| "ok" }
    user = World.user
    Potluck::Conversations.instruct(user, "I have diabetes and take insulin")
    ask(user, HARMLESS)
    to_members(fake).should eq(0)

    # A chat from before there was this rule.
    other = World.user
    chat, _ = Potluck::Conversations.ask(other, nil, SENSITIVE, "small")
    ask(other, HARMLESS, chat)
    to_members(fake).should eq(0)
  end

  it "keeps the chat too when only the safety model saw it" do
    computers
    ENV["SAFETY_MODEL"] = "guard"
    fake = Azu::AI.fake { |request| request.model == "guard" ? {category: request.prompt.includes?("river") ? "self_harm" : "ok"}.to_json : "ok" }
    user = World.user
    chat, told, _ = ask(user, HARMLESS)
    told.should eq(["kept", "help"])
    ask(user, "what is the capital of france", chat)
    to_members(fake).should eq(0)
  ensure
    ENV.delete("SAFETY_MODEL")
  end

  it "says so on the page" do
    Azu::AI.fake { |_request| "ok" }
    user = World.user
    kept, _, _ = ask(user, SENSITIVE)
    other, _, _ = ask(user, HARMLESS)
    browser = Azu::Testing::Client.new(handlers: [WholeApp.new] of HTTP::Handler)
    csrf = browser.get("/login").body[/name="_csrf"[^>]*value="([^"]+)"/, 1]
    browser.post("/login", form: {email: user.email, password: "a long password", _csrf: csrf}).status_code.should eq(303)
    browser.get("/chat/#{kept.id}").body.should match(/data-kept\s*>/)
    browser.get("/chat/#{other.id}").body.should match(/data-kept\s+hidden>/)
  end
end
