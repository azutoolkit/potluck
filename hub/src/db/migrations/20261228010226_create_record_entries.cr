require "cql"

# Migration to create record_entries table
# Generated at 2026-12-28 01:02:23 UTC
class CreateRecordEntries < CQL::Migration(20261228010226_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :record_entries do
      primary :id, Int64, auto_increment: true
      text :chain
      column :seq, Int32
      text :prev
      text :kind
      text :at
      text :body, sql_type: :text
      text :entry_hash
      timestamps
    end
    # Two entries can never take the same place in a chain.
    add_index :record_entries, [:chain, :seq], unique: true
  end
end
