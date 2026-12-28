require "cql"

class ReleasedModel
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :released_models

  property training_run_id : Int64
  property name : String
  property status : String
  # The model as one file, for the computers that answer chats. Empty when its kind has none.
  property file : String?
  # The two maintainers who released it.
  property first_by : Int64?
  property second_by : Int64?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@training_run_id : Int64, @name : String, @status : String)
  end
end
