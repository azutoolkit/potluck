require "../agent_tools/device"
require "../../services/chat/answerers"

module Potluck
  # A member's computer that wants to answer chats. Before a maintainer approved it, it learns only that it has to wait: neither
  # how to reach the hub's node nor anything else.
  struct Mesh::ComputerEndpoint
    include Azu::Endpoint(Mesh::ComputerRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/answering/state"
    description "Says who this computer is, and gets the model to serve once a maintainer approved it."
    require_delegation "answer"

    def call : JsonAnswer
      content_type "application/json"
      Answerers.introduce(device!, computer_request.owner, computer_request.door)
      return JsonAnswer.new({approved: false}) unless Answerers.approved?(device!)
      center = Answerers.center if Answerers.let_in?(device!)
      model = ::ReleasedModel.where(status: "released").order(id: :desc).all.find(&.file.presence)
      JsonAnswer.new({
        approved: true,
        center:   center ? {owner: center.mesh_owner, door: center.mesh_door} : nil,
        model:    model ? {name: model.name, file: model.file} : nil,
      })
    end
  end

  # The hub's own node, which a maintainer runs beside the hub.
  struct Mesh::CenterEndpoint
    include Azu::Endpoint(Mesh::CenterRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/mesh/state"
    description "Says who is connected with the hub's node, and gets the computers it may let in."
    require_delegation "mesh"

    def call : JsonAnswer
      content_type "application/json"
      Answerers.introduce(device!, center_request.owner, center_request.door)
      Answerers.report(device!, Array(Answerers::There).from_json(center_request.there),
        Array(String).from_json(center_request.lets_in))
      JsonAnswer.new({computers: Answerers.approved.map { |agent| {owner: agent.mesh_owner, door: agent.mesh_door || ""} }})
    rescue ex : JSON::ParseException
      raise Rounds::Refused.new("The list cannot be read", HTTP::Status::UNPROCESSABLE_ENTITY)
    end
  end
end
