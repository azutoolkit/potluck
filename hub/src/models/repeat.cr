require "cql"

class Repeat
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :repeats

  property training_run_id : Int64
  property round : Int32
  property contribution_id : String
  property agent_id : Int64
  property user_id : Int64
  property leased_until : Time
  property sha256 : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@training_run_id : Int64, @round : Int32, @contribution_id : String, @agent_id : Int64 = 0_i64, @user_id : Int64 = 0_i64, @leased_until : Time = Time::UNIX_EPOCH, @sha256 : String = "")
  end
end
