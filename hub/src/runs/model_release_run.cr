module Potluck
  # The durable run `model_release`: a finished training run becomes a model people can chat with, after its record was
  # checked and two different maintainers said yes. No agent can say it (azu/runs refuses them).
  #
  # A step can run twice (delivery is at least once): both steps here give the same result then.
  module ModelReleaseRun
    NAME = "model_release"

    # What the run is started with: the id of the ReleasedModel.
    struct Input
      include JSON::Serializable

      getter id : Int64
    end

    struct PublishInput
      include JSON::Serializable

      getter id : Int64
      getter first : String
      getter second : String
    end

    class CheckStep
      def perform(input : Input, context : JoobQPro::Workflows::ActivityContext) : String
        run = ::TrainingRun.find!(::ReleasedModel.find!(input.id).training_run_id)
        if number = PublicRecord.broken(run.slug)
          raise JoobQPro::Workflows::NonRetryableError.new("the public record is broken at entry #{number}")
        end
        raise JoobQPro::Workflows::NonRetryableError.new("the model's file is missing") unless Blobs.has?(run.adapter)
        run.adapter
      end
    end

    class PublishStep
      def perform(input : PublishInput, context : JoobQPro::Workflows::ActivityContext) : String
        raise JoobQPro::Workflows::NonRetryableError.new("two different maintainers must agree") if input.first == input.second
        Releases.publish(input.id, input.first, input.second)
        "released"
      end
    end

    Azu::Runs.define NAME, timeout: 30.days do
      step :check, CheckStep, input: input, retry: retry_policy(attempts: 3)
      approval :first, timeout: 14.days, by: Azu::Access.role("maintainer")
      approval :second, timeout: 14.days, by: Azu::Access.role("maintainer")
      step :publish, PublishStep, input: {id: input(:id), first: output(:first, :by), second: output(:second, :by)}, retry: retry_policy(attempts: 3)
    end

    # Starting it again for the same model does nothing. The hash of the model's file is part of the name, because runs live
    # in Redis: after a database was restored, or beside another hub, the number alone could meet the approvals of another
    # model.
    def self.run_id(id : Int64) : String
      "#{NAME}-#{id}-#{::TrainingRun.find!(::ReleasedModel.find!(id).training_run_id).adapter[0, 32]}"
    end

    def self.start(id : Int64, principal : Azu::Auth::Principal) : String
      Azu::Runs.start(NAME, {id: id}, principal: principal, id: run_id(id))
    end
  end
end
