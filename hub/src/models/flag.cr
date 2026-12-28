require "cql"

class Flag
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :flags

  property training_run_id : Int64
  property contribution_id : String
  property user_id : Int64
  property reason : String
  property answer : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@training_run_id : Int64, @contribution_id : String, @user_id : Int64, @reason : String, @answer : String)
  end
end
