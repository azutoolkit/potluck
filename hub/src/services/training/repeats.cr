require "../../models/*"
require "./rounds"

module Potluck
  # Training that is done again to see whether somebody did it as agreed. It needs no hidden test, so the judges of other
  # maintainers help the run's own judge with it. They only send a file: what it means, the run's judge says.
  module Repeats
    LEASE = 30.minutes

    # Puts pieces of the round that is being judged on the list, and says how far all of them are.
    def self.ask(judge : ::Agent, slug : String, round : Int32, ids : Array(String)) : Array(::Repeat)
      Rounds.change(Rounds.find(slug).id!) do |run|
        Rounds.judging!(run, judge.user_id, round)
        works = ::Contribution.where(training_run_id: run.id!, round: round).all.map(&.public_id).to_set
        raise Rounds::Refused.new("That is not work of this round", HTTP::Status::UNPROCESSABLE_ENTITY) unless ids.all? { |id| works.includes?(id) }
        known = of(run)
        (ids.uniq - known.map(&.contribution_id)).each { |id| ::Repeat.new(run.id!, round, id).save! }
        of(run)
      end
    end

    record Work, run : ::TrainingRun, contribution : ::Contribution

    # The piece this computer holds already, or a free one of any run. Never one that its own person handed in.
    def self.take(agent : ::Agent) : Work?
      now = Azu::Clock.now.to_utc
      open = ::Repeat.where(sha256: "").order(id: :asc).all
      open.select { |item| item.agent_id == agent.id! || item.leased_until <= now }.sort_by! { |item| item.agent_id == agent.id! ? 0 : 1 }.each do |seen|
        work = ::Contribution.find_by(public_id: seen.contribution_id) || next
        next if work.user_id == agent.user_id
        got = Rounds.change(seen.training_run_id) do |run|
          item = ::Repeat.find_by(id: seen.id!)
          free = item && item.sha256.empty? && (item.agent_id == agent.id! || item.leased_until <= now)
          next unless item && free && current?(run, item)
          item.agent_id, item.user_id, item.leased_until = agent.id!, agent.user_id, now + LEASE
          item.save!
          Work.new(run, work)
        end
        return got if got
      end
    end

    def self.hand_in(agent : ::Agent, id : String, sha256 : String) : Nil
      raise Rounds::Refused.new("Upload the file first") unless Blobs.has?(sha256)
      seen = ::Repeat.find_by(contribution_id: id) || raise late
      Rounds.change(seen.training_run_id) do |run|
        item = ::Repeat.find_by(id: seen.id!)
        raise late unless item && current?(run, item) && item.agent_id == agent.id! && item.sha256.empty? && item.leased_until > Azu::Clock.now.to_utc
        item.sha256 = sha256
        item.save!
      end
    end

    # What was handed in for the round that is judged now, by the piece it repeats.
    def self.results(run : ::TrainingRun) : Hash(String, ::Repeat)
      of(run).reject(&.sha256.empty?).to_h { |item| {item.contribution_id, item} }
    end

    # The record keeps what counted, so the list can go when the round is judged.
    def self.clear(run : ::TrainingRun) : Nil
      of(run).each(&.delete!)
    end

    private def self.of(run : ::TrainingRun) : Array(::Repeat)
      ::Repeat.where(training_run_id: run.id!, round: run.round).order(id: :asc).all
    end

    private def self.current?(run : ::TrainingRun, item : ::Repeat) : Bool
      run.running? && run.round_state == "judging" && run.round == item.round
    end

    private def self.late : Rounds::Refused
      Rounds::Refused.new("This is not yours to repeat, or it is not needed any more")
    end
  end
end
