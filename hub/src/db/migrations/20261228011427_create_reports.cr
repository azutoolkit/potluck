require "cql"

# Migration to create reports table
# Generated at 2026-12-28 01:14:27 UTC
class CreateReports < CQL::Migration(20261228011427_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :reports do
      primary :id, Int64, auto_increment: true
      column :user_id, Int64
      text :model
      text :reason, sql_type: :text
      text :answer, sql_type: :text
      text :state
      timestamps
    end
  end
end
