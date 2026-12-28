require "cql"

# Migration to create flags table
# Generated at 2026-12-28 01:02:23 UTC
class CreateFlags < CQL::Migration(20261228010227_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :flags do
      primary :id, Int64, auto_increment: true
      column :training_run_id, Int64
      text :contribution_id
      column :user_id, Int64
      text :reason, sql_type: :text
      text :answer, sql_type: :text
      timestamps
    end
  end
end
