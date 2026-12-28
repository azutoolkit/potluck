require "../support/world"

private def refused(message : Regex, &)
  error = expect_raises(Potluck::Rounds::Refused) { yield }
  "#{error.title} #{error.detail}".should match(message)
end

private def kinds(run : TrainingRun) : Array(String)
  Potluck::PublicRecord.entries(run.slug).map(&.kind)
end

describe Potluck::Rounds do
  it "goes from a proposal to a model that waits for two people" do
    run = World.running(shards: 2, rounds: 1)
    ana, _ = World.computer(World.user)
    ben, _ = World.computer(World.user)
    works = [World.work(run, ana, World::Key.new, "a"), World.work(run, ben, World::Key.new, "b")]
    works.map(&.position).sort!.should eq([0, 1])

    due = Potluck::Rounds.next_round(run.proposer_id).not_nil!
    due.round_state.should eq("judging")
    merged = World.file("adapter 1")
    Potluck::Rounds.close(run.proposer_id, run.slug, 1, works.map { |work| World.verdict(work) }, merged, 2_000_000_i64, 1_000_000_i64, true)
    model = Potluck::Rounds.finish(run.proposer_id, run.slug, World.file("test"), World::SALT)

    model.status.should eq("waiting")
    TrainingRun.find!(run.id!).adapter.should eq(merged)
    kinds(run).should eq(%w(run.proposed run.approved round.opened contribution.submitted contribution.submitted
      contribution.judged contribution.judged round.closed run.finished))
    Potluck::PublicRecord.broken(run.slug).should be_nil
  end

  it "needs someone else than the proposer to approve" do
    proposer = World.user("maintainer")
    run = World.proposed(proposer)
    refused(/Someone else/) { Potluck::Rounds.approve(proposer, run.id!) }
    Potluck::Rounds.approve(World.user("maintainer"), run.id!)
    refused(/does not wait/) { Potluck::Rounds.approve(World.user("maintainer"), run.id!) }
  end

  it "gives a computer the piece it holds already, and nothing when all are taken" do
    run = World.running(shards: 1)
    ana, _ = World.computer(World.user)
    key = World::Key.new
    first = Potluck::Rounds.lease(ana, run.slug, key.public).not_nil!
    Potluck::Rounds.lease(ana, run.slug, key.public).not_nil!.shard.id.should eq(first.shard.id)
    ben, _ = World.computer(World.user)
    Potluck::Rounds.lease(ben, run.slug, World::Key.new.public).should be_nil
  end

  it "gives a lost piece to someone else, and takes nothing for it from the first computer" do
    run = World.running(shards: 1)
    with_fake_clock do |clock|
      ana, _ = World.computer(World.user)
      key = World::Key.new
      lease = Potluck::Rounds.lease(ana, run.slug, key.public).not_nil!
      clock.advance(Potluck::Rounds::LEASE + 1.second)
      ben, _ = World.computer(World.user)
      Potluck::Rounds.lease(ben, run.slug, World::Key.new.public).not_nil!.shard.position.should eq(lease.shard.position)
      sha = World.file("late")
      signature = key.sign(Potluck::Signature.statement(run.slug, 1, 0, run.adapter, sha, 10))
      refused(/not yours/) { Potluck::Rounds.submit(ana, run.slug, 1, 0, sha, 10, signature) }
    end
  end

  it "refuses a wrong signature, another key, a missing file and a second hand-in" do
    run = World.running(shards: 1)
    ana, _ = World.computer(World.user)
    key = World::Key.new
    Potluck::Rounds.lease(ana, run.slug, key.public)
    sha = World.file("x")
    good = key.sign(Potluck::Signature.statement(run.slug, 1, 0, run.adapter, sha, 10))
    refused(/signature is wrong/) { Potluck::Rounds.submit(ana, run.slug, 1, 0, sha, 10, World::Key.new.sign("x")) }
    refused(/another key/) { Potluck::Rounds.lease(Agent.find!(ana.id!), run.slug, World::Key.new.public) }
    refused(/Upload/) { Potluck::Rounds.submit(ana, run.slug, 1, 0, "a" * 64, 10, good) }
    refused(/number of examples/) { Potluck::Rounds.submit(ana, run.slug, 1, 0, sha, 11, good) }
    Potluck::Rounds.submit(ana, run.slug, 1, 0, sha, 10, good).status.should eq("waiting")
    refused(/takes no contributions|not yours/) { Potluck::Rounds.submit(ana, run.slug, 1, 0, sha, 10, good) }
  end

  it "pauses a person after three refused contributions, until a maintainer looks" do
    person = World.user
    run = World.running(shards: 3, rounds: 2)
    works = Array.new(3) { |number| World.work(run, World.computer(person)[0], World::Key.new, "bad #{number}") }
    Potluck::Rounds.next_round(run.proposer_id)
    Potluck::Rounds.close(run.proposer_id, run.slug, 1, works.map { |work| World.verdict(work, "duplicate") }, run.adapter, 1_i64, 1_i64, false)
    agent, _ = World.computer(person)
    refused(/paused/) { Potluck::Rounds.lease(agent, run.slug, World::Key.new.public) }
    person = User.find!(person.id!)
    person.cleared_at = Azu::Clock.now + 1.second
    person.save!
    Potluck::Rounds.lease(agent, run.slug, World::Key.new.public).should_not be_nil
  end

  it "limits the pieces one person holds, over all their computers" do
    person = World.user
    run = World.running(shards: 8)
    Potluck::Rounds::MOST_LEASES.times { Potluck::Rounds.lease(World.computer(person)[0], run.slug, World::Key.new.public).should_not be_nil }
    refused(/open/) { Potluck::Rounds.lease(World.computer(person)[0], run.slug, World::Key.new.public) }
  end

  it "takes verdicts only for every contribution, and shares that add up" do
    run = World.running(shards: 1)
    work = World.work(run, World.computer(World.user)[0], World::Key.new, "a")
    refused(/does not wait/) { Potluck::Rounds.close(run.proposer_id, run.slug, 1, [World.verdict(work)], run.adapter, 1_i64, 1_i64, true) }
    Potluck::Rounds.next_round(run.proposer_id)
    refused(/one sound verdict/) { Potluck::Rounds.close(run.proposer_id, run.slug, 1, [] of Potluck::Rounds::Verdict, run.adapter, 1_i64, 1_i64, true) }
    contradiction = Potluck::Rounds::Verdict.new(work.public_id, true, "duplicate", 1_i64, false, 1_i64)
    refused(/one sound verdict/) { Potluck::Rounds.close(run.proposer_id, run.slug, 1, [contradiction], run.adapter, 1_i64, 1_i64, true) }
    refused(/dropped round/) { Potluck::Rounds.close(run.proposer_id, run.slug, 1, [World.verdict(work)], World.file("other"), 1_i64, 1_i64, false) }
  end

  it "keeps the hidden test it promised" do
    run = World.running(shards: 1)
    work = World.work(run, World.computer(World.user)[0], World::Key.new, "a")
    refused(/not at its end/) { Potluck::Rounds.finish(run.proposer_id, run.slug, World.file("test"), World::SALT) }
    Potluck::Rounds.next_round(run.proposer_id)
    Potluck::Rounds.close(run.proposer_id, run.slug, 1, [World.verdict(work)], run.adapter, 1_i64, 1_i64, true)
    refused(/not the test/) { Potluck::Rounds.finish(run.proposer_id, run.slug, World.file("an easier test"), World::SALT) }
  end

  it "leaves a run to the judge who has its hidden test" do
    run = World.running(shards: 1)
    World.work(run, World.computer(World.user)[0], World::Key.new, "a")
    Potluck::Rounds.next_round(run.proposer_id, skip: ["another", run.slug]).should be_nil
    TrainingRun.find!(run.id!).round_state.should_not eq("judging")
    Potluck::Rounds.next_round(run.proposer_id, skip: ["another"]).not_nil!.slug.should eq(run.slug)
  end

  it "judges a round whose time is over with what came, and waits on when nothing came" do
    run = World.running(shards: 2)
    with_fake_clock do |clock|
      clock.advance(3.hours)
      Potluck::Rounds.next_round(run.proposer_id).should be_nil
      World.work(run, World.computer(World.user)[0], World::Key.new, "a")
      Potluck::Rounds.next_round(run.proposer_id).should be_nil
      clock.advance(3.hours)
      Potluck::Rounds.next_round(run.proposer_id).not_nil!.round_state.should eq("judging")
    end
  end

  it "gives one piece to one computer when many ask at once" do
    run = World.running(shards: 3)
    asked = ::Channel(Int32?).new
    10.times do
      agent, _ = World.computer(World.user)
      key = World::Key.new.public
      spawn { asked.send((Potluck::Rounds.lease(agent, run.slug, key).try(&.shard.position) rescue -1)) }
    end
    got = Array.new(10) { asked.receive }
    got.compact.sort!.should eq([0, 1, 2])
  end
end

describe Potluck::JobSpec do
  it "refuses fields it does not know, code, and sizes that make no sense" do
    job = JSON.parse(World.job).as_h
    expect_raises(JSON::ParseException) { Potluck::JobSpec.from_json(job.merge({"run" => JSON::Any.new("rm -rf")}).to_json) }
    code = job.merge({"base" => JSON.parse(%({"modeling.py":"#{"a" * 64}"}))})
    Potluck::JobSpec.from_json(code.to_json).problem.should eq("base names a file that is not allowed")
    up = job.merge({"base" => JSON.parse(%({"../x.json":"#{"a" * 64}"}))})
    Potluck::JobSpec.from_json(up.to_json).problem.should eq("base names a file that is not allowed")
    Potluck::JobSpec.from_json(job.merge({"rank" => JSON::Any.new(100_000_i64)}).to_json).problem.to_s.should contain("rank")
  end
end

describe Potluck::Blobs do
  it "keeps only a file that is what it says and not too long" do
    expect_raises(Potluck::Blobs::Refused) { Potluck::Blobs.put("a" * 64, IO::Memory.new("x"), 10_i64) }
    expect_raises(Potluck::Blobs::Refused) { Potluck::Blobs.put(Digest::SHA256.hexdigest("x" * 11), IO::Memory.new("x" * 11), 10_i64) }
    expect_raises(Potluck::Blobs::Refused) { Potluck::Blobs.path("../../etc/passwd") }
    Dir.children(Potluck::Blobs.folder).none?(&.ends_with?(".part")).should be_true
  end

  it "reads a file to the end that is there already" do
    text = "x" * 200_000
    sha = World.file(text)
    again = IO::Memory.new(text)
    Potluck::Blobs.put(sha, again, 1_000_000_i64)
    again.pos.should eq(text.size)
    File.size(Potluck::Blobs.path(sha)).should eq(text.size)
    expect_raises(Potluck::Blobs::Refused) { Potluck::Blobs.put(sha, IO::Memory.new(text), 10_i64) }
  end
end
