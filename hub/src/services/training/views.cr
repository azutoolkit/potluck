require "./releases"

module Potluck
  # What the public sees of the training. Names here are the ones people chose; no email, address or computer.
  module Views
    REASONS = {
      "accepted"      => "Made the model better",
      "bad_signature" => "The signature does not fit",
      "wrong_shard"   => "Not the piece that was given out",
      "malformed"     => "The file is not a sound adapter",
      "too_large"     => "The change is far too large",
      "no_work"       => "The file changes nothing",
      "duplicate"     => "The same work was handed in before",
      "made_it_worse" => "The model got worse with it",
      "failed_audit"  => "Doing the work again gave another result",
    }

    def self.names(ids : Array(Int64)) : Hash(Int64, String)
      return {} of Int64 => String if ids.empty?
      ::User.where(id: ids.uniq).all.to_h { |user| {user.id!, name(user)} }
    end

    def self.name(user : ::User) : String
      user.handle || "Former member"
    end

    def self.loss(e6 : Int64?) : String
      e6 ? (e6 / 1_000_000).format(decimal_places: 3) : ""
    end

    def self.run(run : ::TrainingRun)
      rounds = closed(run)
      done = run.status == "finished" ? run.rounds : {run.round - 1, 0}.max
      {
        id: run.id, slug: run.slug, title: run.title, goal: run.goal, model: run.model_name, model_licence: run.model_licence,
        data: run.data_name, data_licence: run.data_licence, status: run.status, round: run.round, rounds: run.rounds,
        percent: done * 100 // {run.rounds, 1}.max, shards: run.shards, adapter: run.adapter, state: run.round_state,
        first_loss: loss(rounds.first?.try(&.[:before])), last_loss: loss(rounds.last?.try(&.[:after])), closed: rounds.size,
      }
    end

    # The rounds that were judged, from the public record.
    def self.closed(run : ::TrainingRun)
      ::RecordEntry.where(chain: run.slug, kind: "round.closed").order(seq: :asc).all.map do |entry|
        body = JSON.parse(entry.body)
        {round: body["round"].as_i, before: body["before_e6"].as_i64, after: body["after_e6"].as_i64, kept: body["kept"].as_bool}
      end
    end

    def self.contributions(run : ::TrainingRun, most : Int32 = 100)
      works = ::Contribution.where(training_run_id: run.id!).order(id: :desc).limit(most).all
      names = names(works.map(&.user_id))
      works.map do |work|
        {id: work.public_id, round: work.round, shard: work.position, name: names[work.user_id]? || "Former member", examples: work.examples,
         status: work.status, reason: REASONS[work.reason]? || "Waits for the end of the round", sha256: work.sha256, short: work.sha256[0, 8],
         loss: work.status == "waiting" ? "" : loss(work.loss_e6), audited: work.audited}
      end
    end

    # The quality after each round as a line in a 600 by 200 box, best at the bottom: a loss falls.
    def self.chart(run : ::TrainingRun)
      rounds = closed(run)
      values = rounds.map(&.[:after].to_f)
      rounds.first?.try { |first| values.unshift(first[:before].to_f) }
      top = values.max? || 0.0
      points = values.map_with_index do |value, index|
        x = values.size < 2 ? 300 : 40 + index * 540 // (values.size - 1)
        y = top <= 0 ? 170 : 15 + ((1 - value / top) * 155).to_i
        {x: x, y: y, round: index, loss: loss(value.to_i64), kept: index == 0 || rounds[index - 1][:kept]}
      end
      {points: points, line: points.map { |point| "#{point[:x]},#{point[:y]}" }.join(' '), top: loss(top.to_i64)}
    end

    # The people who helped most, by accepted examples.
    def self.helpers(run : ::TrainingRun)
      sums = Hash(Int64, Int64).new(0_i64)
      ::Contribution.where(training_run_id: run.id!, status: "accepted").all.each { |work| sums[work.user_id] += work.examples }
      names = names(sums.keys)
      sums.to_a.sort_by! { |(id, sum)| {-sum, id} }.first(10).map { |(id, sum)| {name: names[id]? || "Former member", examples: sum} }
    end

    TOLD = {
      "run.proposed" => "Run proposed", "run.approved" => "Run approved by a second maintainer", "run.stopped" => "Run stopped",
      "round.opened" => "Round opened", "contribution.submitted" => "Work handed in", "contribution.judged" => "Work judged",
      "round.closed" => "Round merged", "run.finished" => "Run finished, hidden test published", "flag.raised" => "Concern raised",
      "flag.answered" => "Concern answered", "model.released" => "Model released by two maintainers", "model.declined" => "Model declined",
      "model.withdrawn" => "Model withdrawn",
    }

    def self.record(run : ::TrainingRun, most : Int32 = 30)
      ::RecordEntry.where(chain: run.slug).order(seq: :desc).limit(most).all.map do |entry|
        {seq: entry.seq, at: entry.at, what: TOLD[entry.kind]? || entry.kind, hash: entry.entry_hash[0, 12]}
      end
    end

    def self.flags(run : ::TrainingRun)
      ::Flag.where(training_run_id: run.id!).order(id: :desc).limit(50).all.map do |flag|
        {id: flag.id, contribution: flag.contribution_id, reason: flag.reason, answer: flag.answer}
      end
    end
  end
end
