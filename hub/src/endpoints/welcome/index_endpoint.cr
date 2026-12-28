module Potluck
  module Welcome; end

  struct Welcome::IndexEndpoint
    include Azu::Endpoint(Web::NoneRequest, HtmlPage)
    include WebPage

    get "/"
    public!

    def call : HtmlPage
      page "home/index", runs: ::TrainingRun.where(status: ["running", "finished"]).order(id: :desc).limit(3).all.map { |run| Views.run(run) },
        people: ::Contribution.where(status: "accepted").distinct.pluck(:user_id, as: Int64).uniq!.size,
        pieces: ::Contribution.where(status: "accepted").count, models: ::ReleasedModel.where(status: "released").count
    end
  end
end
