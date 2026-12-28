require "cql"

# Migration to create chat_messages table
# Generated at 2026-12-28 01:02:23 UTC
class CreateChatMessages < CQL::Migration(20261228010230_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :chat_messages do
      primary :id, Int64, auto_increment: true
      column :chat_id, Int64
      text :role
      text :body, sql_type: :text
      text :model
      text :state
      column :tokens, Int32
      timestamps
    end
    add_index :chat_messages, [:chat_id]
  end
end
