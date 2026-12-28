require "../support/world"
require "azu/ai/testing"
require "../support/whole_app"

alias Answerers = Potluck::Answerers

private def key(letter : Char) : String
  letter.to_s * 64
end

private MODEL_FILE = "f" * 64

private def released(file : String? = MODEL_FILE) : ReleasedModel
  run = World.running
  model = ReleasedModel.new(run.id!, "small", "released")
  model.file = file
  model.save!
  model
end

private def fresh(agent : Agent) : Agent
  Agent.find!(agent.id!)
end

private def there(letter : Char, node : Char, file : String = MODEL_FILE) : Answerers::There
  Answerers::There.from_json({owner: key(letter), node: key(node), models: ["#{Answerers::FILE}#{file}"]}.to_json)
end

private def center : Agent
  known = Agent.find_by(kind: "mesh")
  return known if known
  agent, _ = World.computer(World.user("maintainer"), "mesh")
  Answerers.introduce(agent, key('c'), "eyJcenter00000")
  fresh(agent)
end

# A computer that called, and was approved unless *approved* is false.
private def computer(letter : Char, user : User = World.user, approved : Bool = true) : Agent
  agent, _ = World.computer(user, "answer")
  Answerers.introduce(agent, key(letter), "eyJdoor#{letter}0000000")
  Answerers.approve(World.user("maintainer"), agent.id!) if approved
  fresh(agent)
end

private def ask(user : User, question : String = "hello") : {Array({String, String}), ChatMessage}
  told = [] of {String, String}
  chat, message = Potluck::Conversations.ask(user, nil, question, "small")
  Potluck::Answering.new(user, chat, message, ->(kind : String, text : String) { told << {kind, text}; true }).run
  {told, ChatMessage.find!(message.id!)}
end

private def client : Azu::Testing::Client
  Azu::Testing::Client.new(handlers: [WholeApp.new] of HTTP::Handler)
end

describe Potluck::Answerers do
  after_each { Azu::AI.unfake }

  it "asks approved computers that are there and have the model, and nobody else" do
    released
    waiting = computer('a', approved: false)
    ready = computer('b')
    other = computer('d')
    away = computer('e')
    Answerers.report(center, [there('a', '1'), there('b', '2'), there('d', '3', "0" * 64), there('9', '4')])
    Answerers.free("small").map(&.id).should eq([ready.id])
    Answerers.free("another").should be_empty
    {waiting, away}.each { |agent| fresh(agent).mesh_node.should be_nil }
    Answerers.there?(fresh(other)).should be_true

    # Whoever is no longer there is not asked, and neither is anybody when the hub's node went silent.
    Answerers.report(center, [there('d', '3')])
    Answerers.free("small").map(&.id).should eq([other.id])
    with_fake_clock do |clock|
      Answerers.report(center, [there('b', '2')])
      Answerers.free("small").size.should eq(1)
      clock.advance(31.seconds)
      Answerers.free("small").should be_empty
    end
  end

  it "asks a removed computer nothing from that moment on" do
    released
    owner = World.user
    agent = computer('a', owner)
    Answerers.report(center, [there('a', '1')])
    Answerers.free("small").size.should eq(1)
    Answerers.remove(agent.id!)
    Answerers.free("small").should be_empty
    Answerers.approved.should be_empty
    # The mesh may know it for some seconds more. That changes nothing.
    Answerers.report(center, [there('a', '1')])
    Answerers.free("small").should be_empty
    expect_raises(Potluck::Rounds::Refused) { Answerers.approve(World.user("maintainer"), agent.id!) }
  end

  it "binds a computer's key once" do
    agent = computer('a')
    expect_raises(Potluck::Rounds::Refused, "another key") { Answerers.introduce(agent, key('b'), "") }
    second, _ = World.computer(World.user, "answer")
    expect_raises(Potluck::Rounds::Refused, "Another computer") { Answerers.introduce(second, key('a'), "") }
    expect_raises(Potluck::Rounds::Refused, "not called") { Answerers.approve(World.user("maintainer"), second.id!) }
  end

  it "sends the least busy one" do
    released
    computer('a')
    computer('b')
    Answerers.report(center, [there('a', '1'), there('b', '2')])
    first = Answerers.free("small").first
    Answerers.busy(first) do
      10.times { Answerers.free("small").first.id.should_not eq(first.id) }
    end
  end

  it "notes who answered, for the maintainers and not for the computer's owner" do
    released
    owner, asker = World.user, World.user
    agent = computer('a', owner)
    Answerers.report(center, [there('a', '1')])
    fake = Azu::AI.fake { |_request| "an answer" }
    told, message = ask(asker)
    told.last[0].should eq("done")
    message.agent_id.should eq(agent.id)
    fake.requests.map(&.model).should eq(["mesh/#{key('1')}/#{MODEL_FILE}"])
    Answerers.answers(owner).should eq(1)
    Potluck::Rounds.sharing?(owner).should be_true
    Potluck::Rounds.sharing?(asker).should be_false
    # Only a number is kept for the owner, and what they ask their own computer does not count.
    ask(owner)
    Answerers.answers(owner).should eq(1)
    AnswerDay.all.map(&.answers).should eq([1])

    Potluck::Reports.add(asker, Chat.find!(message.chat_id), message.id!, "it is rude")
    Answerers.desk.map { |row| {row[:id], row[:reported]} }.should eq([{agent.id, 1}])
  end

  it "waits while the hub's node starts anew" do
    released
    agent = computer('a')
    Answerers.report(center, [there('a', '1')], [key('a')])
    Answerers.report(center, [] of Answerers::There, [] of String)
    # Connected again, but its model is not there yet.
    Answerers.report(center, [Answerers::There.from_json({owner: key('a'), node: key('2'), models: [] of String}.to_json)], [key('a')])
    spawn do
      sleep 300.milliseconds
      Answerers.report(center, [there('a', '2')], [key('a')])
    end
    Answerers.pick("small", [] of Int64).try(&.node).should eq(key('2'))
    # Whoever was tried is not asked again, and nobody waits when nothing is about to come.
    Answerers.pick("small", [agent.id!]).should be_nil
  end

  it "gives instructions only to a model whose conversations have a place for them" do
    model = released
    fake = Azu::AI.fake { "ok" }
    forms = {"{{ message.content }}" => false, "{% if message.role == 'system' %}" => true}
    forms.each do |form, wanted|
      run = TrainingRun.find!(model.training_run_id)
      job = JSON.parse(run.job).as_h
      job["base"] = JSON.parse({"chat_template.jinja" => World.file(form), "tokenizer_config.json" => World.file("system")}.to_json)
      run.job = job.to_json
      run.save!
      ask(World.user)
      fake.requests.last.system.nil?.should eq(!wanted)
    end
  end

  it "asks another computer when one fails, then the hub's own server" do
    released
    2.times { |number| computer("ab"[number]) }
    Answerers.report(center, [there('a', '1'), there('b', '2')])
    failed = 1
    fake = Azu::AI.fake { |_request| (failed -= 1) >= 0 ? raise Azu::AI::Unavailable.new("gone") : "ok" }
    told, message = ask(World.user)
    told.last.should eq({"done", "<p>ok</p>"})
    fake.requests.map(&.model).uniq!.size.should eq(2)
    message.agent_id.should_not be_nil

    failed = 2
    told, message = ask(World.user)
    told.last[0].should eq("done")
    fake.requests.last.model.should eq("small")
    message.agent_id.should be_nil
  end
end

describe Potluck::Mesh::ComputerEndpoint do
  others = AgentAccess.lookup
  before_each { AgentAccess.lookup = ->(digest : String) { Agent.admit(digest) } }
  after_each { AgentAccess.lookup = others }

  it "tells a computer nothing before it is approved" do
    released
    center
    agent, token = World.computer(World.user, "answer")
    computer = client.as_agent(token)
    first = computer.post("/agent/answering/state", json: {owner: key('a')})
    first.status_code.should eq(200)
    first.body.should eq(%({"approved":false}))
    Answerers.approve(World.user("maintainer"), agent.id!)
    # Not yet let in by the hub's node, so it is not told where that is.
    computer.post("/agent/answering/state", json: {owner: key('a')}).json["center"].raw.should be_nil
    Answerers.report(center, [] of Answerers::There, [key('a')])
    after = computer.post("/agent/answering/state", json: {owner: key('a'), door: "eyJhere000000000"}).json
    after["center"]["owner"].should eq(key('c'))
    after["model"]["file"].should eq(MODEL_FILE)
    Answerers.remove(agent.id!)
    computer.post("/agent/answering/state", json: {owner: key('a')}).status_code.should eq(401)
  end

  it "lets no computer approve, or do another kind's work" do
    agent, token = World.computer(World.user, "answer")
    Answerers.introduce(agent, key('a'), "")
    computer = client.as_agent(token)
    # Approving is for a person who is signed in.
    computer.post("/maintainer/computers/#{agent.id}/approve").status_code.should_not eq(200)
    computer.post("/agent/mesh/state", json: {owner: key('a')}).status_code.should eq(403)
    fresh(agent).approved_at.should be_nil
    Agent::KINDS.each do |kind|
      user = World.user("maintainer")
      World.computer(user, kind)[0].principal.not_nil!.permissions.should_not contain(kind == "answer" ? "train" : "answer")
    end
  end

  it "takes the hub's own node from maintainers only" do
    person = World.user("maintainer")
    _, token = World.computer(person, "mesh")
    computer('a')
    computer('b', approved: false)
    node = client.as_agent(token)
    answer = JSON.parse(node.post("/agent/mesh/state", json: {owner: key('c'), door: "eyJcenter00000", there: "[]"}).body)
    answer["computers"].as_a.map(&.["owner"]).should eq([key('a')])
    node.post("/agent/mesh/state", json: {owner: key('c'), there: "nonsense"}).status_code.should eq(422)
    person.role = nil
    person.save!
    node.post("/agent/mesh/state", json: {owner: key('c')}).status_code.should eq(401)
  end

  it "refuses an address that is none" do
    _, token = World.computer(World.user, "answer")
    ["--auto", "eyJ x", "eyJ" + "a" * 9000].each do |door|
      client.as_agent(token).post("/agent/answering/state", json: {owner: key('a'), door: door}).status_code.should be >= 400
    end
  end
end

describe Potluck::PinnedMesh do
  # Stands in for the hub's own node.
  it "names the computer, and takes no answer of another one" do
    asked = [] of {String?, String?}
    by = key('1')
    server = HTTP::Server.new do |context|
      body = JSON.parse(context.request.body.not_nil!)
      body["temperature"].should eq(0)
      asked << {context.request.headers["x-mesh-target"]?, body["model"].as_s}
      context.response.headers["x-mesh-served-by"] = by
      context.response.content_type = "text/event-stream"
      context.response.print %(data: {"choices":[{"index":0,"delta":{"content":"hi"}}]}\n\ndata: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n)
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen }
    mesh = Potluck::ModelRouter.mesh("http://127.0.0.1:#{address.port}/v1")
    router = Potluck::ModelRouter.new(Azu::AI::Http.new(Azu::AI::Configuration.new), nil, "guard", mesh)
    request = Azu::AI::Request.new("mesh/#{key('1')}/#{MODEL_FILE}", [Azu::AI::Message.user("hello")], max_tokens: 10)
    said = ""
    router.stream(request, Azu::AI::Handle.new) { |text| said += text }
    said.should eq("hi")
    asked.should eq([{key('1'), "local-gguf/sha256-#{MODEL_FILE}"}])

    by, said = key('2'), ""
    expect_raises(Azu::AI::Unusable) { router.stream(request, Azu::AI::Handle.new) { |text| said += text } }
    said.should be_empty
  ensure
    server.try &.close
  end
end
