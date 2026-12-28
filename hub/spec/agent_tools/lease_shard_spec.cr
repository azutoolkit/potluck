require "../spec_helper"
require "azu/testing"
require "../support/spec_agent"

describe Potluck::AgentTools::LeaseShardEndpoint do
  # The app's own agent handlers. A chain of its own, because a handler belongs to one chain only.
  chain = -> { [Azu::Handler::Rescuer.new, AgentAccess.gate, AgentAccess.mcp] of HTTP::Handler }

  it "takes nobody without the agent's token" do
    client = Azu::Testing::Client.new(handlers: chain.call)

    client.post("/agent/lease_shard", json: {run: "run", public_key: "public_key"}).status_code.should eq 401
    client.post("/mcp", json: {jsonrpc: "2.0", id: 1, method: "tools/list"}).status_code.should eq 401
    Potluck.handlers.map(&.class).should contain Azu::Handler::AgentGate
  end

  it "is offered to the agent" do
    client = Azu::Testing::Client.new(handlers: chain.call).as_agent(SpecAgent::TOKEN)

    answer = client.post("/mcp", json: {jsonrpc: "2.0", id: 1, method: "tools/list"})
    answer.status_code.should eq 200
    answer.json["result"]["tools"].as_a.map(&.["name"].as_s).should contain "lease_shard"
  end

  # Replace this with what the tool does, once it is written.
  it "says that it is not written yet" do
    client = Azu::Testing::Client.new(handlers: chain.call).as_agent(SpecAgent::TOKEN)

    client.post("/agent/lease_shard", json: {run: "run", public_key: "public_key"}).status_code.should eq 501
  end
end
