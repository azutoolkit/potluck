require "cql"

# Migration to create users table
# Generated at 2026-12-28 00:52:34 UTC
class CreateUsers < CQL::Migration(20261228005234_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :users do
      primary :id, Int64, auto_increment: true
      text :email, unique: true
      text :password_digest
      timestamps
    end
  end
end
