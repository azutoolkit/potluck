require "../spec_helper"

describe Potluck::ModelReleaseRun do
  it "has its steps in order" do
    run = Azu::Runs.blueprints.map(&.definition).find! { |definition| definition.name == Potluck::ModelReleaseRun::NAME }
    run.steps.map(&.id).should eq ["check", "first", "first-decision", "second", "second-decision", "publish"]
  end

  it "waits for a person at first" do
    Azu::Runs.gate?(Potluck::ModelReleaseRun::NAME, "first").should_not be_nil
  end

  it "waits for a person at second" do
    Azu::Runs.gate?(Potluck::ModelReleaseRun::NAME, "second").should_not be_nil
  end

  it "has one run for one record" do
    Potluck::ModelReleaseRun.run_id(7_i64).should eq "model_release-7"
  end
end
