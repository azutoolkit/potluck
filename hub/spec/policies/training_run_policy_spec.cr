require "../spec_helper"

describe Potluck::TrainingRunPolicy do
  it "lets the owner approve, and nobody else" do
    record = TrainingRun.new(slug: "slug", title: "title", goal: "goal", model_name: "model_name", model_licence: "model_licence", data_name: "data_name", data_licence: "data_licence", job: "job", test_commitment: "test_commitment", proposer_id: 1_i64, status: "status", round: 1, rounds: 1, shards: 1, adapter: "adapter")
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("1"), record).approve?.should be_true
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("2"), record).approve?.should be_false
    Potluck::TrainingRunPolicy.new(Azu::Auth::Agent.new("1"), record).approve?.should be_false
  end

  it "lets the owner judge, and nobody else" do
    record = TrainingRun.new(slug: "slug", title: "title", goal: "goal", model_name: "model_name", model_licence: "model_licence", data_name: "data_name", data_licence: "data_licence", job: "job", test_commitment: "test_commitment", proposer_id: 1_i64, status: "status", round: 1, rounds: 1, shards: 1, adapter: "adapter")
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("1"), record).judge?.should be_true
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("2"), record).judge?.should be_false
    Potluck::TrainingRunPolicy.new(Azu::Auth::Agent.new("1"), record).judge?.should be_false
  end

  it "lets the owner release, and nobody else" do
    record = TrainingRun.new(slug: "slug", title: "title", goal: "goal", model_name: "model_name", model_licence: "model_licence", data_name: "data_name", data_licence: "data_licence", job: "job", test_commitment: "test_commitment", proposer_id: 1_i64, status: "status", round: 1, rounds: 1, shards: 1, adapter: "adapter")
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("1"), record).release?.should be_true
    Potluck::TrainingRunPolicy.new(Azu::Auth::Identity.new("2"), record).release?.should be_false
    Potluck::TrainingRunPolicy.new(Azu::Auth::Agent.new("1"), record).release?.should be_false
  end
end
