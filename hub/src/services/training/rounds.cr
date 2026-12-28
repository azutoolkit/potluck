require "../../models/*"
require "./*"

module Potluck
  # A training run, from its proposal to the model. Every change happens in one transaction that holds the lock of the
  # run's row, so two processes, a late upload and the end of a round cannot get between each other.
  module Rounds
    class Refused < Azu::Response::Error
      def initialize(message : String, status : HTTP::Status = HTTP::Status::CONFLICT)
        super(message, status, [] of String)
      end
    end

    LEASE = 30.minutes
    # Pieces of work one person can hold at a time, over all their computers.
    MOST_LEASES = 4
    # Refusals that honest work does not get. This many in a week without a maintainer's word, and it is a pause.
    STRIKES = %w(duplicate failed_audit bad_signature malformed too_large no_work wrong_shard)
    MOST    = 3

    record Verdict, id : String, accepted : Bool, reason : String, loss_e6 : Int64?, audited : Bool, scale_e6 : Int64, repeat : String? = nil do
      include JSON::Serializable
      REASONS = STRIKES + %w(accepted made_it_worse)

      def problem? : Bool
        accepted != (reason == "accepted") || !REASONS.includes?(reason) || !scale_e6.in?(0_i64..1_000_000_i64) || (!accepted && scale_e6 != 0) || (!repeat.nil? && !(accepted && audited))
      end
    end

    # --- the run ---

    def self.propose(proposer : ::User, run : ::TrainingRun) : ::TrainingRun
      job = JobSpec.from_json(run.job)
      job.problem.try { |problem| raise Refused.new(problem, HTTP::Status::UNPROCESSABLE_ENTITY) }
      missing = (job.files << run.adapter).reject { |sha| Blobs.has?(sha) }
      raise Refused.new("Upload these files first: #{missing.join(", ")}") unless missing.empty?
      Potluck.atomically do
        raise Refused.new("There is a run with this name") if ::TrainingRun.find_by(slug: run.slug)
        run.save!
        PublicRecord.append(run.slug, "run.proposed", {
          title: run.title, goal: run.goal, proposer: proposer.public_id!,
          model: run.model_name, data: run.data_name,
          licences: {model: run.model_licence, data: run.data_licence},
          job: JSON.parse(run.job), adapter: run.adapter, test_commitment: run.test_commitment,
        })
      end
      run
    end

    # Another maintainer than the proposer says yes, and the first round opens.
    def self.approve(approver : ::User, id : Int64) : Nil
      change(id) do |run|
        raise Refused.new("This run does not wait for an approval") unless run.status == "proposed"
        raise Refused.new("Someone else than the person who proposed it must approve it", HTTP::Status::FORBIDDEN) if run.proposer_id == approver.id
        PublicRecord.append(run.slug, "run.approved", {by: approver.public_id!})
        run.status = "running"
        open(run, 1)
      end
    end

    def self.stop(maintainer : ::User, id : Int64, reason : String) : Nil
      change(id) do |run|
        raise Refused.new("This run is over") unless run.status.in?("proposed", "running")
        PublicRecord.append(run.slug, "run.stopped", {by: maintainer.public_id!, reason: reason})
        run.status = "stopped"
        run.round_state = "done"
      end
    end

    # --- contributors ---

    record Work, run : ::TrainingRun, shard : ::Shard

    # Gives the computer a piece of the current round: the one it holds already, or a free one. Nil when all are taken.
    def self.lease(agent : ::Agent, slug : String, public_key : String) : Work?
      person = ::User.find!(agent.user_id)
      paused!(person)
      change(find(slug).id!) do |run|
        contributing!(run)
        bind_key(agent, public_key)
        now = Azu::Clock.now.to_utc
        shards = ::Shard.where(training_run_id: run.id!, round: run.round).all
        mine = shards.find { |shard| shard.agent_id == agent.id && shard.contribution_id.empty? && shard.leased_until > now }
        next Work.new(run, mine) if mine

        held = ::Shard.where(user_id: person.id!, contribution_id: "").where { leased_until > now }.count
        raise Refused.new("You have #{MOST_LEASES} pieces of work open", HTTP::Status::TOO_MANY_REQUESTS) if held >= MOST_LEASES
        take(run, shards, agent, now).try { |shard| Work.new(run, shard) }
      end
    end

    private def self.take(run : ::TrainingRun, shards : Array(::Shard), agent : ::Agent, now : Time) : ::Shard?
      if lost = shards.find { |shard| shard.contribution_id.empty? && shard.leased_until <= now }
        lost.agent_id, lost.user_id, lost.public_key, lost.leased_until = agent.id!, agent.user_id, agent.public_key || "", now + LEASE
        lost.save!
        return lost
      end
      taken = shards.map(&.position).to_set
      position = (0...run.shards).find { |number| !taken.includes?(number) } || return
      shard = ::Shard.new(run.id!, run.round, position, agent.id!, agent.user_id, agent.public_key || "", now + LEASE, "")
      shard.save!
      shard
    end

    # The first piece of work binds the key. A stolen token alone cannot sign as this computer after that.
    private def self.bind_key(agent : ::Agent, public_key : String) : Nil
      raise Refused.new("The key must be 64 hex digits", HTTP::Status::UNPROCESSABLE_ENTITY) unless public_key.matches?(Blobs::HEX)
      if bound = agent.public_key
        raise Refused.new("This computer signs with another key. Add it as a new computer", HTTP::Status::FORBIDDEN) unless bound == public_key
      else
        agent.public_key = public_key
        ::Agent.update_by({:id => agent.id!} of Symbol => DB::Any, {:public_key => public_key} of Symbol => DB::Any)
      end
    end

    def self.submit(agent : ::Agent, slug : String, round : Int32, position : Int32, sha256 : String, examples : Int32, signature : String) : ::Contribution
      person = ::User.find!(agent.user_id)
      raise Refused.new("Upload the file first") unless Blobs.has?(sha256)
      change(find(slug).id!) do |run|
        contributing!(run)
        raise Refused.new("Round #{round} is over") unless run.round == round
        shard = ::Shard.find_by(training_run_id: run.id!, round: round, position: position)
        unless shard && shard.agent_id == agent.id && shard.contribution_id.empty? && shard.leased_until > Azu::Clock.now.to_utc
          raise Refused.new("This piece of work is not yours, or your time for it ran out")
        end
        raise Refused.new("This shard has another number of examples", HTTP::Status::UNPROCESSABLE_ENTITY) unless examples == JobSpec.from_json(run.job).examples_of(position)
        text = Signature.statement(run.slug, round, position, run.adapter, sha256, examples)
        raise Refused.new("The signature is wrong", HTTP::Status::UNPROCESSABLE_ENTITY) unless Signature.valid?(shard.public_key, signature, text)

        work = ::Contribution.new("w_#{Random::Secure.hex(8)}", run.id!, round, position, person.id!, agent.id!, sha256, examples,
          shard.public_key, signature, "waiting", "", 0_i64, 0_i64, false)
        work.save!
        shard.contribution_id = work.public_id
        shard.save!
        PublicRecord.append(run.slug, "contribution.submitted", {
          id: work.public_id, round: round, contributor: person.public_id!, key: work.public_key, signature: signature,
          shard: position, sha256: sha256, examples: examples,
        })
        done = ::Shard.where(training_run_id: run.id!, round: round).all.count { |item| !item.contribution_id.empty? }
        run.round_state = "ready" if done == run.shards
        work
      end
    end

    # --- the validator ---

    # A round that waits for its judge, now closed to contributors. The same one again until it is judged, so a
    # validator that crashed goes on. A round whose time is over is judged with what came in. Only for computers of the
    # person who proposed the run: the hidden test is there.
    def self.next_round(judge : Int64, skip : Array(String) = [] of String) : ::TrainingRun?
      ::TrainingRun.where(status: "running", proposer_id: judge).order(id: :asc).all.each do |candidate|
        next if skip.includes?(candidate.slug)
        due = change(candidate.id!) do |run|
          run.round_state = "ready" if run.round_state == "open" && over?(run)
          run.round_state = "judging" if run.round_state == "ready"
          run.round_state.in?("judging", "finishing")
        end
        return ::TrainingRun.find!(candidate.id!) if due
      end
    end

    private def self.over?(run : ::TrainingRun) : Bool
      ends = run.round_ends_at || return false
      return false if ends > Azu::Clock.now.to_utc
      return true if ::Contribution.where(training_run_id: run.id!, round: run.round).count > 0
      run.round_ends_at = Azu::Clock.now.to_utc + run.round_minutes.minutes # nobody came: the round goes on
      false
    end

    def self.close(judge : Int64, slug : String, round : Int32, verdicts : Array(Verdict), adapter : String, before_e6 : Int64, after_e6 : Int64, kept : Bool) : Nil
      raise Refused.new("Upload the adapter first") unless Blobs.has?(adapter)
      change(find(slug).id!) do |run|
        judging!(run, judge, round)
        works = ::Contribution.where(training_run_id: run.id!, round: round).order(id: :asc).all
        check(works, verdicts)
        repeats = Repeats.results(run)
        unless verdicts.all? { |verdict| verdict.repeat.nil? || verdict.repeat == repeats[verdict.id]?.try(&.sha256) }
          raise Refused.new("Nobody handed in this repeat", HTTP::Status::UNPROCESSABLE_ENTITY)
        end
        raise Refused.new("A dropped round cannot change the model") if !kept && adapter != run.adapter
        by_id = verdicts.index_by(&.id)
        works.each { |work| record(run, work, by_id[work.public_id], repeats[work.public_id]?) }
        Repeats.clear(run)
        PublicRecord.append(run.slug, "round.closed", {round: round, adapter: adapter, before_e6: before_e6, after_e6: after_e6, kept: kept})
        run.adapter = adapter
        round < run.rounds ? open(run, round + 1) : (run.round_state = "finishing")
      end
    end

    private def self.check(works : Array(::Contribution), verdicts : Array(Verdict)) : Nil
      unless verdicts.map(&.id).sort! == works.map(&.public_id).sort! && verdicts.none?(&.problem?)
        raise Refused.new("There must be one sound verdict for each contribution", HTTP::Status::UNPROCESSABLE_ENTITY)
      end
      raise Refused.new("The shares add up to more than all") if verdicts.sum(&.scale_e6) > 1_000_000
    end

    # Only the judge of the run, and only while the round is judged.
    def self.judging!(run : ::TrainingRun, judge : Int64, round : Int32) : Nil
      raise Refused.new("Only the computer this run was proposed from can judge it", HTTP::Status::FORBIDDEN) unless run.proposer_id == judge
      raise Refused.new("Round #{round} does not wait for a judge") unless run.running? && run.round == round && run.round_state == "judging"
    end

    private def self.record(run : ::TrainingRun, work : ::Contribution, verdict : Verdict, repeat : ::Repeat?) : Nil
      work.status = verdict.accepted ? "accepted" : "rejected"
      work.reason, work.loss_e6, work.scale_e6, work.audited = verdict.reason, verdict.loss_e6 || 0_i64, verdict.scale_e6, verdict.audited
      body = {
        id: verdict.id, accepted: verdict.accepted, reason: verdict.reason, loss_e6: verdict.loss_e6,
        audited: verdict.audited, scale_e6: verdict.scale_e6,
      }
      if repeat && verdict.repeat
        work.repeated_by = repeat.user_id
        body = body.merge({repeat: {sha256: repeat.sha256, by: ::User.find!(repeat.user_id).public_id!}})
      end
      work.save!
      PublicRecord.append(run.slug, "contribution.judged", body)
    end

    # The hidden test is published, and the model waits for two maintainers.
    def self.finish(judge : Int64, slug : String, test : String, salt : String, file : String = "") : ::ReleasedModel
      raise Refused.new("Upload the test first") unless Blobs.has?(test)
      raise Refused.new("Upload the model's file first") unless file.empty? || Blobs.has?(file)
      change(find(slug).id!) do |run|
        raise Refused.new("Only the computer this run was proposed from can end it", HTTP::Status::FORBIDDEN) unless run.proposer_id == judge
        raise Refused.new("This run is not at its end") unless run.running? && run.round_state == "finishing"
        raise Refused.new("This is not the test the run began with") unless Canonical.sha256("#{salt}:#{test}") == run.test_commitment
        PublicRecord.append(run.slug, "run.finished", {adapter: run.adapter, file: file, test: test, salt: salt})
        run.status = "finished"
        run.round_state = "done"
        model = ::ReleasedModel.new(run.id!, run.slug, "waiting")
        model.file = file
        model.save!
        model
      end
    end

    # --- people ---

    def self.strikes(user : ::User) : Int32
      since = {Azu::Clock.now.to_utc - 7.days, user.cleared_at || Time::UNIX_EPOCH}.max
      ::Contribution.where(user_id: user.id!, status: "rejected").where { created_at > since }.all.count { |work| STRIKES.includes?(work.reason) }
    end

    def self.paused?(user : ::User) : Bool
      strikes(user) >= MOST
    end

    private def self.paused!(user : ::User) : Nil
      return unless paused?(user)
      raise Refused.new("Your computers are paused: #{MOST} contributions were refused this week. See the reasons on the run's page, or ask a maintainer to look at it",
        HTTP::Status::FORBIDDEN)
    end

    # Accepted examples of the last 30 days: what "sharing" means for who goes first in the chat.
    def self.shared(user : ::User) : Int64
      since = Azu::Clock.now.to_utc - 30.days
      ::Contribution.where(user_id: user.id!, status: "accepted").where { created_at > since }.all.sum(0_i64, &.examples)
    end

    # Whether this person's computers helped in the last 30 days: with training, or by answering chats.
    def self.sharing?(user : ::User) : Bool
      shared(user) > 0 || Answerers.answers(user, lately: true) > 0
    end

    # --- helpers ---

    def self.find(slug : String) : ::TrainingRun
      ::TrainingRun.find_by(slug: slug) || raise Refused.new("There is no such run", HTTP::Status::NOT_FOUND)
    end

    private def self.contributing!(run : ::TrainingRun) : Nil
      raise Refused.new("This run takes no contributions now") unless run.running? && run.round_state == "open"
    end

    private def self.open(run : ::TrainingRun, round : Int32) : Nil
      run.round = round
      run.round_state = "open"
      run.round_ends_at = Azu::Clock.now.to_utc + run.round_minutes.minutes
      PublicRecord.append(run.slug, "round.opened", {round: round, start: run.adapter})
    end

    # Runs the block with the run's row locked, saves the run, and gives what the block gave.
    def self.change(id : Int64, & : ::TrainingRun -> T) : T forall T
      Potluck.atomically do
        run = ::TrainingRun.lock(:update).where(id: id).first || raise Refused.new("There is no such run", HTTP::Status::NOT_FOUND)
        result = yield run
        run.save!
        result
      end
    end
  end
end
