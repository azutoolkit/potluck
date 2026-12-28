require "cql"

# How many chats a computer answered on one day (UTC). It does not say which.
class AnswerDay
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :answer_days

  property agent_id : Int64
  property day : String
  property answers : Int32
  property created_at : Time?
  property updated_at : Time?

  def initialize(@agent_id : Int64, @day : String, @answers : Int32)
  end
end
