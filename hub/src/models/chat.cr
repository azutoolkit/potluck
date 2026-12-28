require "cql"

class Chat
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :chats

  property user_id : Int64
  property title : String
  property model : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@user_id : Int64, @title : String, @model : String)
  end
end
