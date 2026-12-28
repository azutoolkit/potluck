require "cql"

# Migration to create agents table
# Generated at 2026-12-28 00:52:34 UTC
class CreateAgents < CQL::Migration(20261228005235_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :agents do
      primary :id, Int64, auto_increment: true
      column :user_id, Int64
      text :name
      text :token_digest, unique: true
      text :token_hint
      column :last_used_at, Time, null: true
      column :revoked_at, Time, null: true
      timestamps
      foreign_key [:user_id], references: :users, references_columns: [:id]
    end
  end
end
