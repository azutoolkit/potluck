require "../support/world"

private def waiting_model : ReleasedModel
  run = World.running(shards: 1)
  work = World.work(run, World.computer(World.user)[0], World::Key.new, "a")
  Potluck::Rounds.next_round(run.proposer_id)
  Potluck::Rounds.close(run.proposer_id, run.slug, 1, [World.verdict(work)], run.adapter, 2_i64, 1_i64, true)
  Potluck::Rounds.finish(run.proposer_id, run.slug, World.file("test"), World::SALT)
end

describe Potluck::Releases do
  it "goes into the chat's list when it is published, and out again" do
    model = waiting_model
    first, second = World.user("maintainer"), World.user("maintainer")
    Potluck::ModelList.names.should be_empty
    2.times { Potluck::Releases.publish(model.id!, first.id.to_s, second.id.to_s) } # a step can run twice
    Potluck::ModelList.names.should eq(["first-run"])
    Potluck::Releases.withdraw(first, ReleasedModel.find!(model.id!), "It says odd things")
    Potluck::ModelList.names.should be_empty
    Potluck::PublicRecord.entries("first-run").map(&.kind).last(2).should eq(%w(model.released model.withdrawn))
    Potluck::PublicRecord.broken("first-run").should be_nil
  end

  it "names the durable run by the model's file, so approvals of another model never fit" do
    model = waiting_model
    Potluck::ModelReleaseRun.run_id(model.id!).should end_with("-#{TrainingRun.find!(model.training_run_id).adapter[0, 32]}")
  end

  it "does not count one maintainer twice" do
    model = waiting_model
    person = World.user("maintainer")
    model.first_by = person.id
    model.save!
    expect_raises(Potluck::Rounds::Refused) { Potluck::Releases.decide(person, model, true, nil) }
  end
end
