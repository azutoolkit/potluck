require "../agent_tools/device"

module Potluck
  # Takes a file. A contributor's computer may send one only for work it holds, and not one larger than the adapter
  # it works on. A validator sends models, data and merged adapters.
  struct Blobs::PutEndpoint
    include Azu::Endpoint(Blobs::PutRequest, JsonAnswer)
    include AgentTools::Device

    ROOM       =      1_000_000_i64 # what a header may take more
    MOST_JUDGE = 32_000_000_000_i64

    put "/agent/blobs/:sha256"
    description "Uploads a file under its SHA-256."
    require_delegation "files"

    def call : JsonAnswer
      content_type "application/json"
      body = context.request.body || raise Rounds::Refused.new("The file is missing", HTTP::Status::BAD_REQUEST)
      Blobs.put(put_request.sha256, body, limit)
      JsonAnswer.new({sha256: put_request.sha256})
    rescue ex : Blobs::Refused
      raise Rounds::Refused.new(ex.message || "The file was refused", HTTP::Status::UNPROCESSABLE_ENTITY)
    end

    private def limit : Int64
      return MOST_JUDGE if principal!.has_scope?("judge")
      run = Rounds.find(put_request.run)
      agent = device!
      now = Azu::Clock.now.to_utc
      holds = ::Shard.where(training_run_id: run.id!, round: run.round, agent_id: agent.id!, contribution_id: "").where { leased_until > now }.count > 0
      raise Rounds::Refused.new("Take a piece of work first", HTTP::Status::FORBIDDEN) unless holds
      File.size(Blobs.path(run.adapter)) + ROOM
    end
  end
end
