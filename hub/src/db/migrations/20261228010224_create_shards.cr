require "cql"

# Migration to create shards table
# Generated at 2026-12-28 01:02:22 UTC
class CreateShards < CQL::Migration(20261228010224_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :shards do
      primary :id, Int64, auto_increment: true
      column :training_run_id, Int64
      column :round, Int32
      column :position, Int32
      column :agent_id, Int64
      column :user_id, Int64
      text :public_key
      column :leased_until, Time
      text :contribution_id
      timestamps
    end
    # One lease for one piece of work, whatever two processes do at the same moment.
    add_index :shards, [:training_run_id, :round, :position], unique: true
  end
end
