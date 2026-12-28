require "cql"

class Shard
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :shards

  property training_run_id : Int64
  property round : Int32
  property position : Int32
  property agent_id : Int64
  property user_id : Int64
  property public_key : String
  property leased_until : Time
  property contribution_id : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@training_run_id : Int64, @round : Int32, @position : Int32, @agent_id : Int64, @user_id : Int64, @public_key : String, @leased_until : Time, @contribution_id : String)
  end
end
