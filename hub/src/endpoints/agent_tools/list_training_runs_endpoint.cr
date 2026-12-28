module Potluck
  # A tool for AI agents: at /mcp by its name, and at /agent/list_training_runs. Both take the agent's token
  # (src/initializers/agents.cr).
  struct AgentTools::ListTrainingRunsEndpoint
    include Azu::Endpoint(AgentTools::ListTrainingRunsRequest, AgentTools::ListTrainingRunsResponse)

    get "/agent/list_training_runs"
    description "The training runs that people are working on now, each with its goal and its round."
    mcp_tool "list_training_runs", title: "List training runs"
    require_delegation "train"

    def call : AgentTools::ListTrainingRunsResponse
      content_type "application/json"
      AgentTools::ListTrainingRunsResponse.new(::TrainingRun.where(status: "running").order(id: :asc).all)
    end
  end
end
