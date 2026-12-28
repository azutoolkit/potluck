module Potluck
  # What the tool answers. Its fields are the tool's output schema.
  struct AgentTools::SubmitContributionResponse
    include Azu::Response
    include JSON::Serializable

    @[Azu::Doc("The contribution's id in the public record")]
    getter id : String
    @[Azu::Doc("waiting, until the round is judged")]
    getter status : String

    def initialize(@id : String, @status : String)
    end

    def render
      to_json
    end
  end
end
