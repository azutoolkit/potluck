module Potluck
  # Who may do what with one training run. An endpoint asks:
  #
  #   authorize training_run, TrainingRunPolicy, :approve?   # 403 unless the answer is yes
  #   allowed?(training_run, TrainingRunPolicy, :approve?)   # the answer itself
  #
  # `principal` asks and `record` is the training run. There are also `role?(:admin)`, and `agent?` and
  # `human?`, which tell an AI agent from a person.
  struct TrainingRunPolicy
    include Azu::Policy(::TrainingRun)

    # Another maintainer than the one who proposed it.
    def approve? : Bool
      maintainer? && record.proposer_id.to_s != principal.id
    end

    # Stop a run, lift a pause, answer a flag.
    def moderate? : Bool
      maintainer?
    end

    # Say whether the finished model goes into the chat. That two different people agree is kept in `Releases`.
    def release? : Bool
      maintainer?
    end

    # An agent never is, whoever it acts for.
    private def maintainer? : Bool
      human? && role?(:maintainer)
    end
  end
end
