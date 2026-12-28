module Potluck
  # The tool's arguments. An agent reads each `Azu::Doc`, so say there what belongs in the field.
  struct AgentTools::SubmitContributionRequest
    include Azu::Request

    @[Azu::Doc("The run's name, as lease_shard gave it")]
    getter run : String
    @[Azu::Doc("The round, as lease_shard gave it")]
    getter round : Int32
    @[Azu::Doc("The shard, as lease_shard gave it")]
    getter shard : Int32
    @[Azu::Doc("SHA-256 of the trained adapter, a safetensors file uploaded before with PUT /agent/blobs/<sha256>?run=<run>")]
    getter sha256 : String
    @[Azu::Doc("How many examples the shard has")]
    getter examples : Int32
    @[Azu::Doc("Ed25519 signature of the contribution statement, in hex, by the key given to lease_shard")]
    getter signature : String

    validate run, presence: true, size: 1..60
    validate round, gte: 1, lte: 10_000
    validate shard, gte: 0, lte: 10_000
    validate sha256, presence: true, match: /\A[0-9a-f]{64}\z/
    validate examples, gte: 1
    validate signature, presence: true, match: /\A[0-9a-f]{128}\z/
  end
end
