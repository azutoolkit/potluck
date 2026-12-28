require "cql"

class Contribution
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :contributions

  property public_id : String
  property training_run_id : Int64
  property round : Int32
  property position : Int32
  property user_id : Int64
  property agent_id : Int64
  property sha256 : String
  property examples : Int32
  property public_key : String
  property signature : String
  property status : String
  property reason : String
  property loss_e6 : Int64
  property scale_e6 : Int64
  property audited : Bool
  # The maintainer whose computer did the work again, when it was not the run's own judge.
  property repeated_by : Int64?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@public_id : String, @training_run_id : Int64, @round : Int32, @position : Int32, @user_id : Int64, @agent_id : Int64, @sha256 : String, @examples : Int32, @public_key : String, @signature : String, @status : String, @reason : String, @loss_e6 : Int64, @scale_e6 : Int64, @audited : Bool)
  end
end
