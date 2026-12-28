require "../support/world"

private def refused(message : Regex, &)
  error = expect_raises(Potluck::Rounds::Refused) { yield }
  "#{error.title} #{error.detail}".should match(message)
end

# A run whose first round is being judged, its work, and the computer that judges it.
private def judged(shards : Int32 = 2) : {TrainingRun, Array(Contribution), Agent}
  run = World.running(shards: shards)
  works = Array.new(shards) { |number| World.work(run, World.computer(World.user)[0], World::Key.new, "work #{number}") }
  judge, _ = World.computer(User.find!(run.proposer_id), "judge")
  Potluck::Rounds.next_round(run.proposer_id).not_nil!.slug.should eq(run.slug)
  {TrainingRun.find!(run.id!), works, judge}
end

private def helper : Agent
  World.computer(World.user("maintainer"), "judge")[0]
end

private def ask(run : TrainingRun, judge : Agent, works : Array(Contribution)) : Array(Repeat)
  Potluck::Repeats.ask(judge, run.slug, 1, works.map(&.public_id))
end

private def verdict(work : Contribution, repeat : String?, audited : Bool = true, reason : String = "accepted") : Potluck::Rounds::Verdict
  Potluck::Rounds::Verdict.new(work.public_id, reason == "accepted", reason, 1_i64, audited, reason == "accepted" ? 500_000_i64 : 0_i64, repeat)
end

describe Potluck::Repeats do
  it "gives work to another maintainer's computer, and writes down who did it again" do
    run, works, judge = judged
    ask(run, judge, works[0, 1]).map(&.sha256).should eq([""])
    other = helper
    taken = Potluck::Repeats.take(other).not_nil!
    {taken.run.slug, taken.contribution.public_id}.should eq({run.slug, works[0].public_id})
    Potluck::Repeats.take(other).not_nil!.contribution.public_id.should eq(works[0].public_id) # it goes on after a crash
    Potluck::Repeats.take(helper).should be_nil

    result = World.file("the same training")
    Potluck::Repeats.hand_in(other, works[0].public_id, result)
    ask(run, judge, [] of Contribution).map { |item| {item.sha256, item.user_id} }.should eq([{result, other.user_id}])

    Potluck::Rounds.close(run.proposer_id, run.slug, 1, [verdict(works[0], result), verdict(works[1], nil, false)], run.adapter, 2_i64, 1_i64, true)
    bodies = Potluck::PublicRecord.entries(run.slug).select(&.kind.==("contribution.judged")).map { |entry| JSON.parse(entry.body) }
    bodies[0]["repeat"].should eq(JSON.parse({by: User.find!(other.user_id).public_id, sha256: result}.to_json))
    bodies[1]["repeat"]?.should be_nil
    Contribution.find!(works[0].id!).repeated_by.should eq(other.user_id)
    Repeat.where { id > 0 }.count.should eq(0)
    Potluck::PublicRecord.broken(run.slug).should be_nil
  end

  it "never gives people their own work to repeat, on whatever computer" do
    run, works, judge = judged(shards: 1)
    ask(run, judge, works)
    Potluck::Repeats.take(World.computer(User.find!(works[0].user_id), "judge")[0]).should be_nil
    Potluck::Repeats.take(helper).should_not be_nil
  end

  it "gives a piece to somebody else when a computer goes away, and takes nothing late" do
    run, works, judge = judged(shards: 1)
    ask(run, judge, works)
    result = World.file("the same training")
    with_fake_clock do |clock|
      gone, next_one = helper, helper
      Potluck::Repeats.take(gone).should_not be_nil
      clock.advance(Potluck::Repeats::LEASE + 1.second)
      refused(/not yours/) { Potluck::Repeats.hand_in(gone, works[0].public_id, result) }
      Potluck::Repeats.take(next_one).should_not be_nil
      refused(/not yours/) { Potluck::Repeats.hand_in(gone, works[0].public_id, result) }
      refused(/Upload/) { Potluck::Repeats.hand_in(next_one, works[0].public_id, "a" * 64) }
      Potluck::Repeats.hand_in(next_one, works[0].public_id, result)
      refused(/not yours/) { Potluck::Repeats.hand_in(next_one, works[0].public_id, result) }
    end
  end

  it "gives one piece to one computer when many ask at once" do
    run, works, judge = judged(shards: 3)
    ask(run, judge, works)
    got = ::Channel(String?).new
    10.times do
      other = helper
      spawn { got.send((Potluck::Repeats.take(other).try(&.contribution.public_id) rescue "error")) }
    end
    Array.new(10) { got.receive }.compact.sort!.should eq(works.map(&.public_id).sort!)
  end

  it "takes no list from others than the run's judge, and none of other work or another round" do
    run, works, judge = judged
    refused(/proposed from/) { ask(run, helper, works) }
    refused(/not work of this round/) { Potluck::Repeats.ask(judge, run.slug, 1, ["w_other"]) }
    refused(/does not wait/) { Potluck::Repeats.ask(judge, run.slug, 2, [works[0].public_id]) }
    ask(run, judge, works + works).size.should eq(2)
    ask(run, judge, works).size.should eq(2)
  end

  it "believes no judge that names a repeat nobody handed in" do
    run, works, judge = judged(shards: 1)
    close = ->(verdict : Potluck::Rounds::Verdict) { Potluck::Rounds.close(run.proposer_id, run.slug, 1, [verdict], run.adapter, 1_i64, 1_i64, true) }
    refused(/Nobody handed in/) { close.call(verdict(works[0], World.file("made up"))) }
    ask(run, judge, works)
    refused(/Nobody handed in/) { close.call(verdict(works[0], "")) }
    refused(/one sound verdict/) { close.call(verdict(works[0], "", audited: false)) }
    refused(/one sound verdict/) { close.call(verdict(works[0], "", reason: "failed_audit")) }
  end

  it "stops with the round and with the run" do
    run, works, judge = judged
    other = helper
    ask(run, judge, works[0, 1])
    Potluck::Repeats.take(other).should_not be_nil
    Potluck::Rounds.stop(World.user("maintainer"), run.id!, "Enough")
    Potluck::Repeats.take(other).should be_nil
    refused(/not needed/) { Potluck::Repeats.hand_in(other, works[0].public_id, World.file("x")) }
  end
end

describe "Judging" do
  it "is for the computers of the person who proposed the run" do
    run, works, _ = judged(shards: 1)
    other = World.user("maintainer")
    Potluck::Rounds.next_round(other.id!).should be_nil
    refused(/proposed from/) { Potluck::Rounds.close(other.id!, run.slug, 1, [World.verdict(works[0])], run.adapter, 1_i64, 1_i64, true) }
    Potluck::Rounds.close(run.proposer_id, run.slug, 1, [World.verdict(works[0])], run.adapter, 1_i64, 1_i64, true)
    refused(/proposed from/) { Potluck::Rounds.finish(other.id!, run.slug, World.file("test"), World::SALT) }
  end
end
