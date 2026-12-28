require "cql"

# Migration to create training_runs table
# Generated at 2026-12-28 01:02:22 UTC
class CreateTrainingRuns < CQL::Migration(20261228010223_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :training_runs do
      primary :id, Int64, auto_increment: true
      text :slug, unique: true
      text :title
      text :goal, sql_type: :text
      text :model_name
      text :model_licence
      text :data_name
      text :data_licence
      text :job, sql_type: :text
      text :test_commitment
      column :proposer_id, Int64
      text :status
      column :round, Int32
      column :rounds, Int32
      column :shards, Int32
      text :adapter
      text :round_state
      column :round_ends_at, Time, null: true
      column :round_minutes, Int32
      timestamps
    end
  end
end
