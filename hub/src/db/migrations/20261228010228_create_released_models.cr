require "cql"

# Migration to create released_models table
# Generated at 2026-12-28 01:02:23 UTC
class CreateReleasedModels < CQL::Migration(20261228010228_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :released_models do
      primary :id, Int64, auto_increment: true
      column :training_run_id, Int64
      text :name, unique: true
      text :status
      column :first_by, Int64, null: true
      column :second_by, Int64, null: true
      timestamps
    end
  end
end
