require "cql"

class TrainingRun
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :training_runs

  property slug : String
  property title : String
  property goal : String
  property model_name : String
  property model_licence : String
  property data_name : String
  property data_licence : String
  property job : String
  property test_commitment : String
  property proposer_id : Int64
  property status : String
  property round : Int32
  property rounds : Int32
  property shards : Int32
  property adapter : String
  # What the current round waits for: open (contributors), ready or judging (the validator), finishing, done.
  property round_state : String
  property round_ends_at : Time?
  property round_minutes : Int32
  property created_at : Time?
  property updated_at : Time?

  def initialize(@slug : String, @title : String, @goal : String, @model_name : String, @model_licence : String, @data_name : String, @data_licence : String, @job : String, @test_commitment : String, @proposer_id : Int64, @status : String, @round : Int32, @rounds : Int32, @shards : Int32, @adapter : String, @round_minutes : Int32, @round_state : String = "none", @round_ends_at : Time? = nil)
  end

  def running? : Bool
    status == "running"
  end
end
