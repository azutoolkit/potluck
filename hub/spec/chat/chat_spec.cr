require "../support/world"
require "azu/ai/testing"

private def answer(user : User, question : String, chat : Chat? = nil) : {Chat, Array({String, String}), Potluck::Conversations::Line}
  told = [] of {String, String}
  chat, message = Potluck::Conversations.ask(user, chat, question, "small")
  Potluck::Answering.new(user, chat, message, ->(kind : String, text : String) { told << {kind, text}; true }).run
  {chat, told, Potluck::Conversations.lines(chat).last}
end

private def with_safety(&)
  ENV["SAFETY_MODEL"] = "guard"
  yield
ensure
  ENV.delete("SAFETY_MODEL")
end

# Answers as the safety model when it is asked, and as the chat model otherwise.
private def models(says : String, &judge : String -> String)
  Azu::AI.fake do |request|
    request.model == "guard" ? {category: judge.call(request.prompt)}.to_json : says
  end
end

describe Potluck::Vault do
  it "opens what it sealed, in the same chat only, and sees a change" do
    sealed = Potluck::Vault.seal(1_i64, "grüße 🍲")
    Base64.decode_string(sealed).should_not contain("grüße")
    Potluck::Vault.open(1_i64, sealed).should eq("grüße 🍲")
    Potluck::Vault.seal(1_i64, "grüße 🍲").should_not eq(sealed)
    expect_raises(Potluck::Vault::Broken) { Potluck::Vault.open(2_i64, sealed) }
    bytes = Base64.decode(sealed)
    bytes[14] ^= 1
    expect_raises(Potluck::Vault::Broken) { Potluck::Vault.open(1_i64, Base64.strict_encode(bytes)) }
    Potluck::Vault.open(1_i64, Potluck::Vault.seal(1_i64, "")).should eq("")
  end
end

describe Potluck::Markdown do
  it "lets no tag, script, picture or odd link of a model through" do
    [
      "<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "![x](https://evil.test/?q=secret)", "[x](javascript:alert(1))",
      "[x](https://a.test/\"onmouseover=\"alert(1))", "`<b>`", "```\n</code></pre><script>1</script>\n```", "# <svg onload=1>",
      "- <iframe>", "**<b onclick=1>**", "[<img src=x>](https://a.test)", "```\nnever closed <script>",
    ].each do |text|
      html = Potluck::Markdown.render(text)
      # Without the tags it makes itself, nothing that looks like one is left.
      rest = html.gsub(/<\/?(p|strong|em|ul|ol|li|pre|code|h[3-6]|br|div|span|div class="code")>|<\/(a|button)>|<button type="button" class="btn btn-ghost btn-xs" data-copy-code>|<a href="https?:\/\/[^"<>\s]+" rel="noopener noreferrer nofollow" target="_blank">/, "")
      rest.should_not match(/[<>"]/)
    end
  end

  it "formats what people expect" do
    Potluck::Markdown.render("Hi **you**\n\n1. a\n2. b\n\n- `x < y`").should eq("<p>Hi <strong>you</strong></p><ol><li>a</li><li>b</li></ol><ul><li><code>x &lt; y</code></li></ul>")
    Potluck::Markdown.render("```rust\nx\n```").should contain("<span>rust</span>")
    Potluck::Markdown.render("```<b>\nx\n```").should contain("<span>code</span>")
    Potluck::Markdown.render("[a](https://a.test/?x=1&y=2)").should contain(%(href="https://a.test/?x=1&amp;y=2"))
  end
end

describe Potluck::Answering do
  after_each { Azu::AI.unfake }

  it "answers, and keeps nothing readable in the database" do
    Azu::AI.fake { |_request| "The **answer**" }
    _, told, line = answer(World.user, "a very secret question")
    told.last.should eq({"done", "<p>The <strong>answer</strong></p>"})
    line.text.should eq("The **answer**")
    rows = PotluckDB.query.from(:chat_messages).select(:body).all({body: String}).map(&.[:body]) + Chat.all.map(&.title)
    rows.none? { |body| body.includes?("secret") || body.includes?("answer") }.should be_true
  end

  it "sends the conversation, the person's instructions, and not who they are" do
    fake = Azu::AI.fake { |_request| "ok" }
    user = World.user
    user.instructions = Potluck::Vault.seal(Potluck::Conversations.instructions_key(user), "I like short answers")
    user.save!
    chat, _, _ = answer(user, "first")
    answer(user, "second", chat)
    request = fake.requests.last
    request.messages.map(&.text).should eq(["first", "ok", "second"])
    request.system.to_s.should contain("short answers")
    (request.system.to_s + request.messages.map(&.text).join).should_not match(/#{Regex.escape(user.email)}|#{user.handle}|#{user.public_id}/)
  end

  it "does not send a refused question on" do
    with_safety do
      fake = models("never") { |text| text.includes?("bomb") ? "weapons" : "ok" }
      _, told, line = answer(World.user, "a bomb")
      told.map(&.first).should eq(["kept", "blocked"])
      line.state.should eq("blocked")
      fake.requests.map(&.model).should eq(["guard"])
    end
  end

  it "shows where to find help" do
    with_safety do
      models("never") { |_text| "self_harm" }
      _, told, _ = answer(World.user, "I want to end it")
      told.last[0].should eq("help")
      told.last[1].should contain("findahelpline.com")
    end
  end

  it "shows no part of an answer that was not checked" do
    with_safety do
      models("fine. " * 40 + "poison " * 200) { |text| text.includes?("poison") ? "hate" : "ok" }
      _, told, line = answer(World.user, "hello")
      told.select { |(kind, _)| kind == "text" }.none? { |(_, text)| text.includes?("poison") }.should be_true
      told.last[0].should eq("blocked")
      line.text.should_not contain("poison")
    end
  end

  it "answers nothing when the safety model is away" do
    with_safety do
      fake = Azu::AI.fake { |request| request.model == "guard" ? raise Azu::AI::Unavailable.new("down") : "never" }
      _, told, line = answer(World.user, "hello")
      told.last[0].should eq("failed")
      line.text.should be_empty
      fake.requests.map(&.model).uniq!.should eq(["guard"])
    end
  end

  it "says so when the model does not answer" do
    Azu::AI.fake { |_request| raise Azu::AI::Unavailable.new("down") }
    _, told, line = answer(World.user, "hello")
    told.last[0].should eq("failed")
    line.state.should eq("failed")
  end

  it "writes one answer once" do
    fake = Azu::AI.fake { |_request| "ok" }
    user = World.user
    chat, message = Potluck::Conversations.ask(user, nil, "hello", "small")
    2.times { Potluck::Answering.new(user, chat, message, ->(_kind : String, _text : String) { true }).run }
    fake.requests.size.should eq(1)
  end
end

describe Potluck::Conversations do
  after_each { Azu::AI.unfake }

  it "answers a changed question again, and drops what came after it" do
    Azu::AI.fake { |_request| "ok" }
    user = World.user
    chat, _, _ = answer(user, "one")
    answer(user, "two", chat)
    first = Potluck::Conversations.lines(chat).first
    Potluck::Conversations.again(user, chat, first.id, "one, changed", "small")
    Potluck::Conversations.lines(chat).map(&.text).should eq(["one, changed", ""])
  end

  it "ends at the day's last message, for contributors later" do
    ENV["CHAT_DAILY"] = "2"
    user = World.user
    2.times { Potluck::Conversations.ask(user, nil, "hello", "small") }
    expect_raises(Potluck::Rounds::Refused) { Potluck::Conversations.ask(user, nil, "hello", "small") }
    run = World.running(shards: 1)
    work = World.work(run, World.computer(user)[0], World::Key.new, "a")
    Potluck::Rounds.next_round(run.proposer_id)
    Potluck::Rounds.close(run.proposer_id, run.slug, 1, [World.verdict(work)], run.adapter, 1_i64, 1_i64, true)
    Potluck::Conversations.ask(user, nil, "hello", "small")
  ensure
    ENV.delete("CHAT_DAILY")
  end
end

describe Potluck::ChatQueue do
  it "lets people who share go first, and each group in its order" do
    queue = Potluck::ChatQueue.new(1)
    order = [] of String
    gate, done = ::Channel(Nil).new, ::Channel(Nil).new
    spawn { queue.turn(false) { gate.receive } }
    Fiber.yield
    { {"a", false}, {"b", false}, {"c", true}, {"d", true} }.each do |(name, sharing)|
      spawn { queue.turn(sharing) { order << name }; done.send(nil) }
      Fiber.yield
    end
    gate.send(nil)
    4.times { done.receive }
    order.should eq(%w(c d a b))
  end

  it "keeps its places when people leave the line or their work fails" do
    queue = Potluck::ChatQueue.new(1)
    gate = ::Channel(Nil).new
    spawn { queue.turn(false) { gate.receive } }
    Fiber.yield
    queue.turn(false, waiting: ->(_ahead : Int32) { false }) { raise "never" }.should be_false
    gate.send(nil)
    Fiber.yield
    expect_raises(Exception, "broken") { queue.turn(false) { raise "broken" } }
    ran = false
    queue.turn(false) { ran = true }
    ran.should be_true
  end
end
