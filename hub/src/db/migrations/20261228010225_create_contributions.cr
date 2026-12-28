require "cql"

# Migration to create contributions table
# Generated at 2026-12-28 01:02:22 UTC
class CreateContributions < CQL::Migration(20261228010225_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :contributions do
      primary :id, Int64, auto_increment: true
      text :public_id, unique: true
      column :training_run_id, Int64
      column :round, Int32
      column :position, Int32
      column :user_id, Int64
      column :agent_id, Int64
      text :sha256
      column :examples, Int32
      text :public_key
      text :signature
      text :status
      text :reason
      column :loss_e6, Int64
      column :scale_e6, Int64
      boolean :audited, default: false
      timestamps
    end
    add_index :contributions, [:training_run_id, :round]
    add_index :contributions, [:user_id]
  end
end
