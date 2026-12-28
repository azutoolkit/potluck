require "./device"

module Potluck
  # A tool for AI agents: at /mcp by its name, and at /agent/submit_contribution. Both take the agent's token
  # (src/initializers/agents.cr).
  struct AgentTools::SubmitContributionEndpoint
    include Azu::Endpoint(AgentTools::SubmitContributionRequest, AgentTools::SubmitContributionResponse)
    include AgentTools::Device

    post "/agent/submit_contribution"
    description "Hands in the trained adapter for a piece taken with lease_shard. It is checked before it becomes part of the " \
                "model, and stays in the public record for good, accepted or not."
    mcp_tool "submit_contribution", title: "Hand in training work"
    require_delegation "train"

    def call : AgentTools::SubmitContributionResponse
      content_type "application/json"
      sent = submit_contribution_request
      work = Rounds.submit(device!, sent.run, sent.round, sent.shard, sent.sha256, sent.examples, sent.signature)
      AgentTools::SubmitContributionResponse.new(work.public_id, work.status)
    end
  end
end
