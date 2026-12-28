require "cql"

# Migration to create chats table
# Generated at 2026-12-28 01:02:23 UTC
class CreateChats < CQL::Migration(20261228010229_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :chats do
      primary :id, Int64, auto_increment: true
      column :user_id, Int64
      text :title, sql_type: :text
      text :model
      timestamps
    end
    add_index :chats, [:user_id]
  end
end
