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
      "made_it_worse" => "The model is better without it",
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
      first, now = rounds.first?.try(&.[:before]), current(rounds)
      done = run.status == "finished" ? run.rounds : {run.round - 1, 0}.max
      {
        id: run.id, slug: run.slug, title: run.title, goal: run.goal, model: run.model_name, model_licence: run.model_licence,
        data: run.data_name, data_licence: run.data_licence, status: run.status, round: run.round, rounds: run.rounds,
        percent: done * 100 // {run.rounds, 1}.max, shards: run.shards, adapter: run.adapter, state: run.round_state,
        first_loss: loss(first), last_loss: loss(now), closed: rounds.size, change: first && now ? change(now - first) : "",
        better: (first && now ? now <= first : true),
      }
    end

    # How wrong the model is now. A round that was dropped left it as it was.
    def self.current(rounds) : Int64?
      rounds.last?.try { |last| last[:kept] ? last[:after] : last[:before] }
    end

    # A difference with its sign: less loss is better.
    def self.change(e6 : Int64) : String
      "#{e6 > 0 ? "+" : e6 < 0 ? "−" : ""}#{(e6.abs / 1_000_000).format(decimal_places: 3)}"
    end

    # The rounds that were judged, from the public record.
    def self.closed(run : ::TrainingRun)
      ::RecordEntry.where(chain: run.slug, kind: "round.closed").order(seq: :asc).all.map do |entry|
        body = JSON.parse(entry.body)
        {round: body["round"].as_i, before: body["before_e6"].as_i64, after: body["after_e6"].as_i64, kept: body["kept"].as_bool}
      end
    end

    # The newest work on a run. *me* is who reads the page, to mark what is theirs.
    def self.contributions(run : ::TrainingRun, me : ::User? = nil, most : Int32 = 100)
      works = ::Contribution.where(training_run_id: run.id!).order(id: :desc).limit(most).all
      names = names(works.map(&.user_id) + works.compact_map(&.repeated_by))
      before = closed(run).to_h { |round| {round[:round], round[:before]} }
      concerns = ::Flag.where(training_run_id: run.id!).all.map(&.contribution_id).tally
      entries = submissions(run, most)
      works.map do |work|
        waiting = work.status == "waiting"
        difference = before[work.round]?.try { |loss| work.loss_e6 - loss } unless waiting || work.loss_e6 == 0
        entry = entries[work.public_id]?
        {id: work.public_id, round: work.round, shard: work.position, name: names[work.user_id]? || "Former member", mine: me.try(&.id) == work.user_id,
         examples: work.examples, size: Blobs.size(work.sha256).try(&.humanize_bytes(format: :JEDEC)) || "", status: work.status,
         reason: REASONS[work.reason]? || "Waits for the end of the round", rule: work.reason, sha256: work.sha256,
         loss: waiting || work.loss_e6 == 0 ? "" : loss(work.loss_e6), change: difference ? change(difference) : "", better: (difference || 0) <= 0,
         audited: work.audited, again_by: work.repeated_by.try { |id| names[id]? || "Former member" } || "", concerns: concerns[work.public_id]? || 0, key: work.public_key, seq: entry.try(&.seq) || 0,
         hash: entry.try(&.entry_hash) || "", prev: entry.try(&.prev) || "", at: entry.try(&.at) || ""}
      end
    end

    # The record's entry of each piece of work.
    private def self.submissions(run : ::TrainingRun, most : Int32) : Hash(String, ::RecordEntry)
      ::RecordEntry.where(chain: run.slug, kind: "contribution.submitted").order(seq: :desc).limit(most).all.to_h { |entry| {JSON.parse(entry.body)["id"].as_s, entry} }
    end

    # The quality after each round in a 600 by 200 box, best at the bottom: a loss falls. A round that was dropped is a
    # mark beside the line, because the model stayed as it was.
    def self.chart(run : ::TrainingRun)
      rounds = closed(run)
      values = rounds.map(&.[:after].to_f)
      rounds.first?.try { |first| values.unshift(first[:before].to_f) }
      top = values.max? || 0.0
      step = {(values.size / 12).ceil.to_i, 1}.max
      points = values.map_with_index do |value, index|
        x = values.size < 2 ? 300 : 45 + index * 535 // (values.size - 1)
        y = top <= 0 ? 170 : 20 + ((1 - value / top) * 150).to_i
        {x: x, y: y, round: index, loss: loss(value.to_i64), kept: index == 0 || rounds[index - 1][:kept], label: index % step == 0}
      end
      line = points.select(&.[:kept]).map { |point| "#{point[:x]},#{point[:y]}" }
      line << "#{points.last[:x]},#{points.select(&.[:kept]).last[:y]}" if points.last?.try { |point| !point[:kept] }
      {points: points, line: line.join(' '), top: loss(top.to_i64), half: loss((top / 2).to_i64), end: points.last?.try(&.[:x]) || 0}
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

    # What people and the judge decided about a run, newest first, with who and why.
    def self.decisions(run : ::TrainingRun, most : Int32 = 50)
      kinds = TOLD.keys - ["round.opened", "contribution.submitted", "contribution.judged"]
      ::RecordEntry.where(chain: run.slug, kind: kinds).order(seq: :desc).limit(most).all.map do |entry|
        body = JSON.parse(entry.body)
        {seq: entry.seq, at: entry.at, hash: entry.entry_hash[0, 12], what: what(entry.kind, body), by: by(body), detail: detail(entry.kind, body), tone: tone(entry.kind, body)}
      end
    end

    # The public ids of who proposed and who approved it.
    def self.people(run : ::TrainingRun)
      found = ::RecordEntry.where(chain: run.slug, kind: ["run.proposed", "run.approved"]).all.to_h { |entry| {entry.kind, by(JSON.parse(entry.body))} }
      {proposed: found["run.proposed"]? || "", approved: found["run.approved"]? || ""}
    end

    private def self.by(body : JSON::Any) : String
      who = body["by"]? || body["proposer"]? || return ""
      who.as_a?.try(&.map(&.as_s).join(", ")) || who.as_s
    end

    private def self.what(kind : String, body : JSON::Any) : String
      return TOLD[kind]? || kind unless kind == "round.closed"
      "Round #{body["round"]} #{body["kept"].as_bool ? "merged" : "dropped"}"
    end

    private def self.detail(kind : String, body : JSON::Any) : String
      case kind
      when "run.proposed" then "#{body["model"].as_s} on #{body["data"].as_s}"
      when "round.closed"
        from, to = loss(body["before_e6"].as_i64), loss(body["after_e6"].as_i64)
        body["kept"].as_bool ? "Loss on the hidden test went from #{from} to #{to}." : "The loss would have been #{to} instead of #{from}, so the model stays as it was."
      when "run.finished" then "Anyone can repeat every test now."
      else                     (body["reason"]? || body["answer"]? || body["note"]?).try(&.as_s?) || ""
      end
    end

    private def self.tone(kind : String, body : JSON::Any) : String
      case kind
      when "run.stopped", "model.declined", "model.withdrawn" then "error"
      when "flag.raised"                                      then "warning"
      when "run.approved", "run.finished", "model.released"   then "success"
      when "round.closed"                                     then body["kept"].as_bool ? "success" : "warning"
      else                                                         "plain"
      end
    end

    def self.flags(run : ::TrainingRun)
      ::Flag.where(training_run_id: run.id!).order(id: :desc).limit(50).all.map do |flag|
        {id: flag.id, contribution: flag.contribution_id, reason: flag.reason, answer: flag.answer}
      end
    end
  end
end
