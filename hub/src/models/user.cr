require "cql"

class User
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :users

  property email : String
  property password_digest : String
  # Who this is in public: a random id that never says more, and a name the person chose.
  property public_id : String?
  property handle : String?
  # "maintainer" or nothing.
  property role : String?
  property cleared_at : Time?
  # What the models should know, encrypted like a chat.
  property instructions : String?
  property created_at : Time?
  property updated_at : Time?

  def initialize(@email : String, @password_digest : String, @handle : String? = nil, @role : String? = nil)
    @public_id = "c_#{Random::Secure.hex(8)}"
  end

  def maintainer? : Bool
    role == "maintainer"
  end

  # The account was deleted (`Potluck::Accounts.delete`): nobody is signed in with it any more.
  def gone? : Bool
    password_digest == "!"
  end

  def public_id! : String
    public_id || raise "user #{id} has no public id"
  end

  # The person as a principal. The email stays out of it: a principal's name can end up in logs and answers.
  def principal : Azu::Auth::Identity
    Azu::Auth::Identity.new(id.to_s, handle, maintainer? ? ["maintainer"] : [] of String)
  end
end
