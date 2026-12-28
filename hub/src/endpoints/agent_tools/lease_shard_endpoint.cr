require "./device"

module Potluck
  # A tool for AI agents: at /mcp by its name, and at /agent/lease_shard. Both take the agent's token
  # (src/initializers/agents.cr).
  struct AgentTools::LeaseShardEndpoint
    include Azu::Endpoint(AgentTools::LeaseShardRequest, AgentTools::LeaseShardResponse)
    include AgentTools::Device

    post "/agent/lease_shard"
    description "Takes one piece of the current round of a training run for this computer. Gives the round, the shard and the " \
                "adapter to start from. The job itself is in the run's public record. A computer that holds a piece gets the same one."
    mcp_tool "lease_shard", title: "Take a piece of training work", idempotent: true
    require_delegation "train"

    def call : AgentTools::LeaseShardResponse
      content_type "application/json"
      work = Rounds.lease(device!, lease_shard_request.run, lease_shard_request.public_key)
      return AgentTools::LeaseShardResponse.new(false, lease_shard_request.run) unless work
      AgentTools::LeaseShardResponse.new(true, work.run.slug, work.run.round, work.shard.position, work.run.adapter, work.shard.leased_until.to_unix)
    end
  end
end
