require "cql"

# Migration to add columns to users table
# Generated at 2026-12-28 01:08:44 UTC
class AddInstructionsToUsers < CQL::Migration(20261228010844_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    add_column :users, :instructions, String, sql_type: :text, null: true
  end
end
