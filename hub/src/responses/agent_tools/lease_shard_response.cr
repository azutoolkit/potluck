module Potluck
  # What the tool answers. Its fields are the tool's output schema.
  struct AgentTools::LeaseShardResponse
    include Azu::Response
    include JSON::Serializable

    @[Azu::Doc("False when every piece of this round is taken: ask again later")]
    getter? work : Bool
    getter run : String
    getter round : Int32
    getter shard : Int32
    @[Azu::Doc("SHA-256 of the adapter to start from")]
    getter start : String
    @[Azu::Doc("When the work goes to someone else, in seconds since 1970")]
    getter leased_until : Int64

    def initialize(@work : Bool, @run : String, @round : Int32 = 0, @shard : Int32 = 0, @start : String = "", @leased_until : Int64 = 0_i64)
    end

    def render
      to_json
    end
  end
end
