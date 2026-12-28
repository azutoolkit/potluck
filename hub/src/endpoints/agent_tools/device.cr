module Potluck
  # What the endpoints for people's computers share.
  module AgentTools::Device
    # The computer that calls. The gate knows its token; this is its record.
    private def device! : ::Agent
      ::Agent.of(principal!) || raise Azu::Response::AuthenticationError.new
    end
  end
end
