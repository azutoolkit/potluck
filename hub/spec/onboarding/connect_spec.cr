require "../support/world"
require "../support/whole_app"

private def browser : Azu::Testing::Client
  Azu::Testing::Client.new(handlers: [WholeApp.new] of HTTP::Handler)
end

private def token(answer) : String
  answer.body[/name="_csrf"[^>]*value="([^"]+)"/, 1]
end

private def sign_in(client : Azu::Testing::Client, user : User)
  client.post("/login", form: {email: user.email, password: "a long password", _csrf: token(client.get("/login"))})
end

private def signed_in(user : User) : Azu::Testing::Client
  browser.tap { |client| sign_in(client, user) }
end

# What `potluck` does: it makes the tokens and sends their digests. Returns the code and the tokens.
private def ask(*kinds : String) : {String, Array(String)}
  tokens = kinds.to_a.map { Azu::Auth::AgentToken.generate(AgentAccess::PREFIX) }
  parts = kinds.to_a.zip(tokens).map { |kind, made| {kind: kind, digest: Azu::Auth::AgentToken.digest(made), hint: Azu::Auth::AgentToken.hint(made)} }
  answer = browser.post("/connect/ask", json: {name: "ana-laptop", parts: parts.to_json})
  answer.status_code.should eq(200)
  {JSON.parse(answer.body)["code"].as_s, tokens}
end

private def state(made : String) : String
  JSON.parse(browser.post("/connect/state", json: {digest: Azu::Auth::AgentToken.digest(made)}).body)["state"].as_s
end

private def decide(client, code, decision = "allow", **more)
  client.post("/connect/#{code}", form: {decision: decision, _csrf: token(client.get("/account"))}.merge(more))
end

describe "Connecting a computer" do
  it "works once the person allows it, and not before" do
    ana = World.user
    code, tokens = ask("train")
    Agent.admit(Azu::Auth::AgentToken.digest(tokens[0])).should be_nil
    state(tokens[0]).should eq("waiting")
    client = signed_in(ana)
    page = client.get("/connect/#{code}")
    page.body.should contain(code)
    page.body.should contain("ana-laptop")
    decide(client, code, name: "Living room")
    state(tokens[0]).should eq("connected")
    agent = Agent.where(user_id: ana.id!).all.first
    {agent.name, agent.kind, agent.token_digest}.should eq({"Living room", "train", Azu::Auth::AgentToken.digest(tokens[0])})
  end

  it "comes back to the code after signing in, and only to such links" do
    ana = World.user
    code, _ = ask("train")
    client = browser
    client.get("/connect/#{code}").headers["Location"].should eq("/login")
    sign_in(client, ana).headers["Location"].should eq("/connect/#{code}")
    other = browser
    other.get("/account")
    sign_in(other, ana).headers["Location"].should eq("/chat")
  end

  it "takes a code once" do
    ana, ben = World.user, World.user
    code, _ = ask("train")
    decide(signed_in(ana), code)
    decide(signed_in(ben), code)
    Agent.where(user_id: ben.id!).count.should eq(0)
  end

  it "ends when the person refuses" do
    ana = World.user
    code, tokens = ask("train")
    client = signed_in(ana)
    decide(client, code, "refuse")
    client.get("/connect/#{code}").body.should contain("not known")
    decide(client, code)
    Agent.where(user_id: ana.id!).count.should eq(0)
    Potluck::Connections.state(Azu::Auth::AgentToken.digest(tokens[0])).should_not eq("connected")
  end

  it "gives a maintainer's work to maintainers only, who type the code" do
    member, maintainer = World.user, World.user("maintainer")
    code, _ = ask("judge", "mesh")
    client = signed_in(member)
    client.get("/connect/#{code}").body.should contain("Only maintainers")
    decide(client, code, typed: code)
    Agent.where(user_id: member.id!).count.should eq(0)

    client = signed_in(maintainer)
    shown = client.get("/connect/#{code}").body
    shown.gsub("/connect/#{code}", "").should_not contain(code)
    decide(client, code)
    decide(client, code, typed: "BBBB-BBBB")
    Agent.where(user_id: maintainer.id!).count.should eq(0)
    decide(client, code, typed: code.downcase.delete('-'))
    Agent.where(user_id: maintainer.id!).all.compact_map(&.kind).sort!.should eq(["judge", "mesh"])
  end

  it "refuses requests that make no sense" do
    digest = "a" * 64
    ["[]", "nothing", %([{"kind":"admin","digest":"#{digest}","hint":"abcd"}]), %([{"kind":"train","digest":"short","hint":"abcd"}]),
     %([{"kind":"train","digest":"#{digest}","hint":"abcd"},{"kind":"train","digest":"#{digest}","hint":"abcd"}])].each do |parts|
      {parts, browser.post("/connect/ask", json: {name: "x", parts: parts}).status_code}.should eq({parts, 422})
    end
  end

  it "needs the page's own form to allow anything" do
    ana = World.user
    code, _ = ask("train")
    signed_in(ana).post("/connect/#{code}", form: {decision: "allow"}).status_code.should eq(403)
    Agent.where(user_id: ana.id!).count.should eq(0)
  end
end

describe "An invitation" do
  it "makes one person a maintainer, once" do
    ana, ben = World.user, World.user
    link = "/invite/#{Potluck::Invites.make}"
    client = browser
    client.get(link).headers["Location"].should eq("/login")
    sign_in(client, ana).headers["Location"].should eq(link)
    client.post(link, form: {_csrf: token(client.get(link))}).headers["Location"].should eq("/maintainer")
    User.find!(ana.id!).maintainer?.should be_true

    other = signed_in(ben)
    other.get(link).body.should contain("over")
    other.post(link, form: {_csrf: token(other.get("/account"))})
    User.find!(ben.id!).maintainer?.should be_false
  end

  it "does nothing when somebody makes one up" do
    ana = World.user
    link = "/invite/#{"a" * 43}"
    client = signed_in(ana)
    client.post(link, form: {_csrf: token(client.get("/account"))})
    User.find!(ana.id!).maintainer?.should be_false
  end
end

describe "The maintainers' first steps" do
  it "are shown until they are done" do
    maintainer = World.user("maintainer")
    body = signed_in(maintainer).get("/maintainer").body
    body.should contain("Get this hub going")
    body.should contain("A second maintainer")
  end
end
