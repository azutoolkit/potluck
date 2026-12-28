module Potluck
  # The released models, for the programs that answer chats.
  struct Training::ModelsEndpoint
    include Azu::Endpoint(Web::NoneRequest, JsonAnswer)

    get "/models.json"
    public!
    description "The names of the community's released models, the newest first."

    def call : JsonAnswer
      content_type "application/json"
      JsonAnswer.new({models: ::ReleasedModel.where(status: "released").order(id: :desc).all.map(&.name)})
    end
  end
end
