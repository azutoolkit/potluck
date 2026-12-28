module Potluck
  # What the tool answers. Its fields are the tool's output schema.
  struct AgentTools::ListTrainingRunsResponse
    include Azu::Response
    include JSON::Serializable

    struct Item
      include JSON::Serializable
      @[Azu::Doc("The run's name: give it to lease_shard")]
      getter run : String
      getter title : String
      getter goal : String
      getter model : String
      getter round : Int32
      getter rounds : Int32
      @[Azu::Doc("Whether the round takes work now")]
      getter? open : Bool

      def initialize(run : ::TrainingRun)
        @run, @title, @goal, @model = run.slug, run.title, run.goal, run.model_name
        @round, @rounds, @open = run.round, run.rounds, run.round_state == "open"
      end
    end

    getter runs : Array(Item)

    def initialize(runs : Array(::TrainingRun))
      @runs = runs.map { |run| Item.new(run) }
    end

    def render
      to_json
    end
  end
end
