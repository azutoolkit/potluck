require "../spec_helper"

describe Potluck::TrainingRunPolicy do
  record = TrainingRun.new("slug", "title", "goal", "model", "licence", "data", "licence", "{}", "test", 1_i64, "proposed", 0, 1, 1, "adapter", 60)
  maintainer = ->(id : String) { Azu::Auth::Identity.new(id, nil, ["maintainer"]) }

  it "lets another maintainer than the proposer approve, and nobody else" do
    Potluck::TrainingRunPolicy.new(maintainer.call("2"), record).approve?.should be_true
    Potluck::TrainingRunPolicy.new(maintainer.call("1"), record).approve?.should be_false
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("2"), record).approve?.should be_false
  end

  it "lets no agent decide, not even one that acts for a maintainer" do
    agent = Azu::Auth::Agent.new("agent-1", nil, ["maintainer"], delegator: maintainer.call("2"))
    policy = Potluck::TrainingRunPolicy.new(agent, record)
    {policy.approve?, policy.moderate?, policy.release?}.should eq({false, false, false})
  end

  it "lets maintainers moderate and release" do
    policy = Potluck::TrainingRunPolicy.new(maintainer.call("1"), record)
    {policy.moderate?, policy.release?}.should eq({true, true})
    other = Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("1"), record)
    {other.moderate?, other.release?}.should eq({false, false})
  end
end
