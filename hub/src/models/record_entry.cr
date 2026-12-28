require "cql"

class RecordEntry
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :record_entries

  property chain : String
  property seq : Int32
  property prev : String
  property kind : String
  property at : String
  property body : String
  property entry_hash : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@chain : String, @seq : Int32, @prev : String, @kind : String, @at : String, @body : String, @entry_hash : String)
  end
end
