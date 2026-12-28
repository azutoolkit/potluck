require "../support/world"
require "azu/testing"
require "azu/ai/testing"

# The app's own chain, built once: a handler belongs to one chain. Each client in front of it is a browser of its own.
class WholeApp
  include HTTP::Handler
  CHAIN = Azu::App.default.dispatcher(Potluck.handlers)

  def call(context : HTTP::Server::Context)
    CHAIN.call(context)
  end
end

private def client : Azu::Testing::Client
  Azu::Testing::Client.new(handlers: [WholeApp.new] of HTTP::Handler)
end

# Each value of a page's hidden form token.
private def token(answer) : String
  answer.body[/name="_csrf"[^>]*value="([^"]+)"/, 1]
end

private def signed_in(user : User) : {Azu::Testing::Client, String}
  browser = client
  form = browser.get("/login")
  browser.post("/login", form: {email: user.email, password: "a long password", _csrf: token(form)}).status_code.should eq(303)
  {browser, token(browser.get("/account"))}
end

describe "The public pages" do
  it "open without an account and show no email" do
    user = World.user
    run = World.running(shards: 1)
    World.work(run, World.computer(user)[0], World::Key.new, "a")
    ["/", "/training", "/training/first-run", "/training/first-run/live", "/training/first-run/record.json", "/training/first-run/checkpoint.json", "/safety", "/login", "/register"].each do |path|
      answer = client.get(path)
      {path, answer.status_code}.should eq({path, 200})
      answer.body.should_not contain("example.test")
    end
    client.get("/training/first-run").body.should contain(user.handle.not_nil!)
    # The record is for good, so it holds no name either.
    client.get("/training/first-run/record.json").body.should_not contain(user.handle.not_nil!)
    client.get("/training/nothing-here").status_code.should eq(404)
  end

  it "load nothing from elsewhere" do
    policy = client.get("/").headers["Content-Security-Policy"]
    policy.should contain("default-src 'none'")
    policy.should_not match(/unsafe|https?:|\*/)
  end

  it "give a file only as a download" do
    sha = World.file("<script>alert(1)</script>")
    answer = client.get("/blobs/#{sha}")
    answer.headers["Content-Type"].should eq("application/octet-stream")
    answer.headers["Content-Disposition"].should contain("attachment")
    client.get("/blobs/#{"a" * 64}").status_code.should eq(404)
    client.get("/blobs/..%2f..%2fshard.yml").status_code.should_not eq(200)
  end

  it "escape what people write" do
    run = World.running(shards: 1)
    browser, csrf = signed_in(World.user)
    browser.post("/training/first-run/flags", form: {reason: "<script>alert(1)</script>", _csrf: csrf}).status_code.should eq(303)
    client.get("/training/first-run").body.should contain("&lt;script&gt;alert(1)")
    client.get("/training/first-run").body.should_not contain("<script>alert(1)")
    Potluck::PublicRecord.broken(run.slug).should be_nil
  end
end

describe "The page of a run" do
  it "shows a dropped round beside the line, and the loss the model really has" do
    run = World.running(shards: 1, rounds: 2)
    agent, _ = World.computer(World.user)
    key = World::Key.new
    first = World.work(run, agent, key, "a")
    Potluck::Rounds.next_round
    Potluck::Rounds.close(run.slug, 1, [World.verdict(first)], World.file("adapter 1"), 900_000_i64, 800_000_i64, true)
    second = World.work(TrainingRun.find!(run.id!), agent, key, "b")
    Potluck::Rounds.next_round
    Potluck::Rounds.close(run.slug, 2, [World.verdict(second, "made_it_worse")], World.file("adapter 1"), 800_000_i64, 950_000_i64, false)
    run = TrainingRun.find!(run.id!)
    shown = Potluck::Views.run(run)
    {shown[:first_loss], shown[:last_loss], shown[:change]}.should eq({"0.900", "0.800", "−0.100"})
    points = Potluck::Views.chart(run)
    points[:points].map(&.[:kept]).should eq([true, true, false])
    points[:line].should_not contain("#{points[:points].last[:x]},#{points[:points].last[:y]}")
    page = client.get("/training/first-run").body
    page.should contain("Round 2 dropped")
    page.should contain("The loss would have been 0.950 instead of 0.800")
  end

  it "gives each piece of work with its place in the record, and marks the reader's own" do
    user = World.user
    run = World.running(shards: 1)
    work = World.work(run, World.computer(user)[0], World::Key.new, "a")
    Potluck::Flags.raise(World.user, run, work.public_id, "Why so small?")
    entry = RecordEntry.find_by(chain: run.slug, kind: "contribution.submitted").not_nil!
    page = client.get("/training/first-run/live").body
    [entry.entry_hash, entry.prev, work.sha256, work.public_key, "With concerns"].each { |text| page.should contain(text) }
    page.should_not contain(">You</span>")
    signed_in(user)[0].get("/training/first-run/live").body.should contain(">You</span>")
  end
end

describe "Help train" do
  it "shows a person's own computers and work, and nobody else's" do
    user = World.user
    run = World.running(shards: 2)
    agent, _ = World.computer(user)
    key = World::Key.new
    World.work(run, agent, key, "a")
    Potluck::Rounds.lease(agent, run.slug, key.public)
    browser, _ = signed_in(user)
    page = browser.get("/account/agents").body
    ["Help train: off", "Handed in", "Taken: round 1, piece 2"].each { |text| page.should contain(text) }
    agent.used
    browser.get("/account/agents").body.should contain("Help train: on")
    other = signed_in(World.user)[0].get("/account/agents").body
    ["Help train: off", "Nothing yet"].each { |text| other.should contain(text) }
  end
end

describe "Accounts" do
  it "need an age, a name of their own and a form of ours" do
    browser = client
    csrf = token(browser.get("/register"))
    person = {email: "new@example.test", password: "a long password", handle: "New Person"}
    browser.post("/register", form: person.merge({_csrf: csrf})).status_code.should eq(422)
    browser.post("/register", form: person.merge({old_enough: "yes"})).status_code.should eq(403)
    User.find_by(email: "new@example.test").should be_nil
    browser.post("/register", form: person.merge({_csrf: csrf, old_enough: "yes"})).status_code.should eq(303)
    made = User.find_by(email: "new@example.test").not_nil!
    made.maintainer?.should be_false
    made.public_id.to_s.should start_with("c_")
  end

  it "go when their person wants, and take the chats with them" do
    user = World.user
    agent, _ = World.computer(user)
    Potluck::Conversations.ask(user, nil, "secret", "small")
    browser, csrf = signed_in(user)
    browser.post("/account/delete", form: {password: "wrong", _csrf: csrf})
    User.find!(user.id!).email.should eq(user.email)
    browser.post("/account/delete", form: {password: "a long password", _csrf: csrf}).status_code.should eq(303)
    gone = User.find!(user.id!)
    {gone.handle, gone.email.includes?(user.email), Chat.count, ChatMessage.count}.should eq({nil, false, 0, 0})
    Agent.find!(agent.id!).revoked_at.should_not be_nil
    browser.get("/account").status_code.should eq(303)
  end
end

describe "The chat's pages" do
  after_each { Azu::AI.unfake }

  it "belong to one person" do
    ENV["CHAT_MODELS"] = "small"
    owner = World.user
    chat, answer = Potluck::Conversations.ask(owner, nil, "mine alone", "small")
    browser, csrf = signed_in(World.user)
    browser.get("/chat/#{chat.id}").status_code.should eq(404)
    browser.get("/chat/#{chat.id}/answers/#{answer.id}").status_code.should eq(404)
    {"delete" => {} of String => String, "title" => {"title" => "x"}, "again" => {"message" => "1"}, "answers/#{answer.id}/stop" => {} of String => String,
     "answers/#{answer.id}/report" => {"reason" => "bad"}}.each do |path, values|
      {path, browser.post("/chat/#{chat.id}/#{path}", form: values.merge({"_csrf" => csrf})).status_code}.should eq({path, 404})
    end
    browser.get("/chat/#{chat.id}/text").status_code.should eq(404)
    browser.post("/chat", form: {text: "hello", chat: chat.id.to_s, _csrf: csrf}).status_code.should eq(404)
    browser.get("/account/chats.json").body.should_not contain("mine alone")
    client.get("/chat/#{chat.id}").status_code.should eq(303)

    own, _ = signed_in(owner)
    own.get("/chat/#{chat.id}").body.should contain("mine alone")
    own.get("/account/chats.json").body.should contain("mine alone")
    saved = own.get("/chat/#{chat.id}/text")
    saved.headers["Content-Type"].should start_with("text/plain")
    saved.headers["Content-Disposition"].should contain("attachment")
    saved.body.should contain("You:\nmine alone")
  ensure
    ENV.delete("CHAT_MODELS")
  end

  it "keep what the models should know, for one person and encrypted" do
    user = World.user
    browser, csrf = signed_in(user)
    browser.post("/account/instructions", form: {instructions: "Short answers", _csrf: csrf}).status_code.should eq(200)
    User.find!(user.id!).instructions.to_s.should_not contain("Short")
    browser.get("/chat").body.should contain("Short answers</textarea>")
    signed_in(World.user)[0].get("/chat").body.should_not contain("Short answers")
    browser.post("/account/instructions", form: {instructions: "x" * 2001, _csrf: csrf}).status_code.should eq(422)
    browser.post("/account/instructions", form: {instructions: "", _csrf: csrf})
    User.find!(user.id!).instructions.should be_nil
  end

  it "stream an answer" do
    ENV["CHAT_MODELS"] = "small"
    Azu::AI.fake { |_request| "Hello there" }
    browser, csrf = signed_in(World.user)
    made = browser.post("/chat", form: {text: "hello", _csrf: csrf}).json
    stream = browser.get("/chat/#{made["chat"]}/answers/#{made["answer"]}")
    stream.headers["Content-Type"].should start_with("text/event-stream")
    stream.body.should contain(%("kind":"done"))
    browser.get("/chat/#{made["chat"]}").body.should contain("Hello there")
  ensure
    ENV.delete("CHAT_MODELS")
  end
end

describe "The maintainer desk" do
  it "is closed to everyone else" do
    World.proposed(World.user("maintainer"))
    run = TrainingRun.first!
    browser, csrf = signed_in(World.user)
    browser.get("/maintainer").status_code.should eq(403)
    browser.post("/maintainer/runs/#{run.id}/approve", form: {_csrf: csrf}).status_code.should eq(403)
    browser.post("/account/agents", form: {name: "x", kind: "judge", _csrf: csrf}).status_code.should eq(403)
    TrainingRun.find!(run.id!).status.should eq("proposed")
  end

  it "approves a run, answers a concern and stops a run, all in the record" do
    World.proposed(World.user("maintainer"))
    run = TrainingRun.first!
    Potluck::Flags.raise(World.user, run, "", "Is this data ok?")
    browser, csrf = signed_in(World.user("maintainer"))
    browser.get("/maintainer").status_code.should eq(200)
    browser.post("/maintainer/runs/#{run.id}/approve", form: {_csrf: csrf}).status_code.should eq(303)
    browser.post("/maintainer/flags/#{Flag.first!.id}/answer", form: {reason: "Yes, we wrote it", _csrf: csrf})
    browser.post("/maintainer/runs/#{run.id}/stop", form: {reason: "", _csrf: csrf})
    TrainingRun.find!(run.id!).status.should eq("running")
    browser.post("/maintainer/runs/#{run.id}/stop", form: {reason: "Found a mistake", _csrf: csrf})
    Potluck::PublicRecord.entries(run.slug).map(&.kind).should eq(%w(run.proposed flag.raised run.approved round.opened flag.answered run.stopped))
  end
end

describe "Members' computers" do
  others = AgentAccess.lookup
  before_each do
    others = AgentAccess.lookup
    AgentAccess.lookup = ->(digest : String) { Agent.admit(digest) }
  end
  after_each { AgentAccess.lookup = others }

  it "work through the tools, and only on their own kind of work" do
    run = World.running(shards: 1)
    _, token = World.computer(World.user)
    computer = client.as_agent(token)
    computer.get("/agent/list_training_runs").json["runs"][0]["run"].should eq("first-run")
    key = World::Key.new
    sha = Digest::SHA256.hexdigest("mine")
    computer.request("PUT", "/agent/blobs/#{sha}?run=first-run", body: "mine").status_code.should eq(403)
    lease = computer.post("/agent/lease_shard", json: {run: "first-run", public_key: key.public}).json
    lease["work"].should be_true
    computer.request("PUT", "/agent/blobs/#{sha}?run=first-run", body: "other").status_code.should eq(422)
    computer.request("PUT", "/agent/blobs/#{Digest::SHA256.hexdigest("x" * 1_100_000)}?run=first-run", body: "x" * 1_100_000).status_code.should eq(422)
    computer.request("PUT", "/agent/blobs/#{sha}?run=first-run", body: "mine").status_code.should eq(200)
    signature = key.sign(Potluck::Signature.statement("first-run", 1, 0, lease["start"].as_s, sha, 10))
    computer.post("/agent/submit_contribution", json: {run: "first-run", round: 1, shard: 0, sha256: sha, examples: 10, signature: signature}).json["status"].should eq("waiting")
    {"next", "close", "finish", "runs"}.each { |path| computer.post("/agent/judging/#{path}", json: {run: run.slug}).status_code.should eq(403) }
    {"/chat", "/account", "/maintainer"}.each { |path| computer.get(path).status_code.should_not eq(200) }
  end

  it "judge only for a maintainer, and no longer than that" do
    maintainer = World.user("maintainer")
    _, token = World.computer(maintainer, "judge")
    client.as_agent(token).post("/agent/judging/next", json: {} of String => String).json["waiting"].should be_false
    maintainer.role = nil
    maintainer.save!
    client.as_agent(token).post("/agent/judging/next", json: {} of String => String).status_code.should eq(401)
  end
end
