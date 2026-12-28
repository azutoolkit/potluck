require "./views"

module Potluck
  # What a person sees of their own computers and their work. Nobody else sees which computer did what.
  module Computers
    # A computer calls at least this often between two pieces of work. During a long piece it can be silent for longer.
    LATELY = 5.minutes

    def self.of(person : ::User) : Array(::Agent)
      ::Agent.where(user_id: person.id!).order(id: :desc).all.select(&.revoked_at.nil?)
    end

    # The computers that called a moment ago.
    def self.on(person : ::User) : Array(::Agent)
      since = Azu::Clock.now.to_utc - LATELY
      of(person).select { |agent| agent.last_used_at.try { |time| time > since } }
    end

    # Those of them that train or judge.
    def self.training(person : ::User) : Array(::Agent)
      on(person).reject { |agent| {"answer", "mesh"}.includes?(agent.kind) }
    end

    def self.rows(person : ::User)
      working = on(person).map(&.id!)
      of(person).map do |agent|
        {id: agent.id, name: agent.name, kind: agent.kind || "train", created: day(agent.created_at), used: moment(agent.last_used_at), on: working.includes?(agent.id!),
         approved: Answerers.approved?(agent), answering: Answerers.there?(agent), answers: agent.kind == "answer" ? Answerers.answers([agent.id!]) : 0_i64}
      end
    end

    # The pieces of work this person's computers hold now.
    def self.open(person : ::User)
      now = Azu::Clock.now.to_utc
      shards = ::Shard.where(user_id: person.id!, contribution_id: "").where { leased_until > now }.all
      runs = titles(shards.map(&.training_run_id))
      shards.map { |shard| {run: runs[shard.training_run_id], round: shard.round, piece: shard.position + 1, till: moment(shard.leased_until)} }
    end

    # Their newest work, as the public page of the run shows it.
    def self.work(person : ::User, most : Int32 = 6)
      works = ::Contribution.where(user_id: person.id!).order(id: :desc).limit(most).all
      runs = titles(works.map(&.training_run_id))
      works.map do |work|
        {id: work.public_id, run: runs[work.training_run_id], round: work.round, piece: work.position + 1, examples: work.examples,
         status: work.status, reason: Views::REASONS[work.reason]? || "Waits for the end of the round"}
      end
    end

    def self.counts(person : ::User)
      mine = ::Contribution.where(user_id: person.id!)
      {accepted: mine.where(status: "accepted").count, refused: ::Contribution.where(user_id: person.id!, status: "rejected").count}
    end

    private def self.titles(ids : Array(Int64))
      return {} of Int64 => {title: String, slug: String} if ids.empty?
      ::TrainingRun.where(id: ids.uniq).all.to_h { |run| {run.id!, {title: run.title, slug: run.slug}} }
    end

    private def self.day(time : Time?) : String
      time ? time.to_s("%Y-%m-%d") : ""
    end

    private def self.moment(time : Time?) : String
      time ? time.to_utc.to_s("%Y-%m-%dT%H:%M:%SZ") : ""
    end
  end
end
