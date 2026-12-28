require "./rounds"

module Potluck
  # Finished models: two maintainers let one into the chat, and one is enough to take it out again.
  module Releases
    # A maintainer's decision about a model that waits. The step it answers is the one the durable run waits at.
    def self.decide(maintainer : ::User, model : ::ReleasedModel, approve : Bool, note : String?) : Nil
      raise Rounds::Refused.new("This model does not wait for a decision") unless model.status == "waiting"
      raise Rounds::Refused.new("You decided already: another maintainer has to agree", HTTP::Status::FORBIDDEN) if model.first_by == maintainer.id
      step = model.first_by ? "second" : "first"
      begin
        Azu::Runs.approve(ModelReleaseRun.run_id(model.id!), step, principal: maintainer.principal, approve: approve, note: note)
      rescue Azu::Runs::Refused | Azu::Runs::NotFound
        raise Rounds::Refused.new("The model is still being checked. Try again in a moment")
      end
      if approve
        model.first_by ? (model.second_by = maintainer.id) : (model.first_by = maintainer.id)
      else
        model.status = "declined"
        entry(model, "model.declined", {name: model.name, by: maintainer.public_id!, note: note || ""})
      end
      model.save!
    end

    # The last step of the durable run.
    def self.publish(id : Int64, first : String, second : String) : Nil
      model = ::ReleasedModel.find!(id)
      return if model.status == "released"
      names = {first, second}.map { |user| ::User.find!(user.to_i64).public_id! }
      entry(model, "model.released", {name: model.name, by: names.to_a})
      ::ReleasedModel.update_by({:id => id} of Symbol => DB::Any, {:status => "released"} of Symbol => DB::Any)
    end

    def self.withdraw(maintainer : ::User, model : ::ReleasedModel, reason : String) : Nil
      raise Rounds::Refused.new("This model is not in the chat") unless model.status == "released"
      entry(model, "model.withdrawn", {name: model.name, by: maintainer.public_id!, reason: reason})
      model.status = "withdrawn"
      model.save!
    end

    private def self.entry(model : ::ReleasedModel, kind : String, body) : Nil
      Potluck.atomically do
        run = ::TrainingRun.lock(:update).where(id: model.training_run_id).first!
        PublicRecord.append(run.slug, kind, body)
      end
    end
  end
end
