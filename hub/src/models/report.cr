require "cql"

class Report
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :reports

  property user_id : Int64
  property model : String
  property reason : String
  property answer : String
  property state : String
  property agent_id : Int64?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@user_id : Int64, @model : String, @reason : String, @answer : String, @state : String)
  end
end
