module Potluck
  # The tool's arguments. An agent reads each `Azu::Doc`, so say there what belongs in the field.
  struct AgentTools::LeaseShardRequest
    include Azu::Request

    @[Azu::Doc("The run's name, from list_training_runs")]
    getter run : String
    @[Azu::Doc("This computer's Ed25519 public key, in hex. The first one is bound to the computer")]
    getter public_key : String

    validate run, presence: true, size: 1..60
    validate public_key, presence: true, match: /\A[0-9a-f]{64}\z/
  end
end
