require "cql"

# Migration to add columns to users table
# Generated at 2026-12-28 01:02:22 UTC
class AddProfileToUsers < CQL::Migration(20261228010222_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    add_column :users, :public_id, String, null: true
    add_column :users, :handle, String, null: true
    add_column :users, :role, String, null: true
    # A maintainer lifted a suspension: strikes from before no longer count.
    add_column :users, :cleared_at, Time, null: true
    add_index :users, [:public_id], unique: true
    add_index :users, [:handle], unique: true
    # What a person's computer may do: train, or judge (validators, maintainers only).
    add_column :agents, :kind, String, null: true
    # The key it signs with, bound by its first piece of work.
    add_column :agents, :public_key, String, null: true
  end
end
