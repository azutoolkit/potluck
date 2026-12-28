require "./rounds"

module Potluck
  # Concerns about a run or a contribution. The concern and its answer are public; who raised it is not.
  module Flags
    MOST_OPEN = 5

    def self.raise(user : ::User, run : ::TrainingRun, contribution : String, reason : String) : Nil
      unless contribution.empty? || ::Contribution.find_by(public_id: contribution, training_run_id: run.id!)
        ::raise Rounds::Refused.new("There is no such contribution", HTTP::Status::NOT_FOUND)
      end
      if ::Flag.where(user_id: user.id!, answer: "").count >= MOST_OPEN
        ::raise Rounds::Refused.new("#{MOST_OPEN} of your concerns still wait for an answer", HTTP::Status::TOO_MANY_REQUESTS)
      end
      Potluck.atomically do
        ::TrainingRun.lock(:update).where(id: run.id!).first!
        flag = ::Flag.new(run.id!, contribution, user.id!, reason, "")
        flag.save!
        PublicRecord.append(run.slug, "flag.raised", {flag: flag.id!, contribution: contribution, reason: reason})
      end
    end

    def self.answer(maintainer : ::User, id : Int64, answer : String) : Nil
      ::raise Rounds::Refused.new("Write an answer", HTTP::Status::UNPROCESSABLE_ENTITY) if answer.blank?
      Potluck.atomically do
        flag = ::Flag.lock(:update).where(id: id).first || ::raise Rounds::Refused.new("There is no such concern", HTTP::Status::NOT_FOUND)
        ::raise Rounds::Refused.new("This concern was answered") unless flag.answer.empty?
        run = ::TrainingRun.lock(:update).where(id: flag.training_run_id).first!
        flag.answer = answer
        flag.save!
        PublicRecord.append(run.slug, "flag.answered", {flag: id, by: maintainer.public_id!, answer: answer})
      end
    end
  end
end
