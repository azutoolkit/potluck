require "cql"

class ChatMessage
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :chat_messages

  property chat_id : Int64
  property role : String
  property body : String
  property model : String
  property state : String
  property tokens : Int32
  # The member's computer that wrote it, or nil.
  property agent_id : Int64?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@chat_id : Int64, @role : String, @body : String, @model : String, @state : String, @tokens : Int32)
  end
end
