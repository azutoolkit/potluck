require "cql"

# Members' computers that answer chats.
class AddAnswering < CQL::Migration(20261228150000_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    # Who the computer is in the mesh: a public key, set by its first call and never changed. The hub's own node has one too.
    add_column :agents, :mesh_owner, String, null: true
    # How its node is reached at the moment. Only the hub's own node is told.
    add_column :agents, :mesh_door, String, sql_type: :text, null: true
    # What the hub's own node saw: where the computer is, which file it serves, and when it was last there.
    add_column :agents, :mesh_node, String, null: true
    add_column :agents, :mesh_file, String, null: true
    add_column :agents, :mesh_seen_at, Time, null: true
    # The maintainer who let it answer chats.
    add_column :agents, :approved_by, Int64, null: true
    add_column :agents, :approved_at, Time, null: true
    # The model as one file, by its hash.
    add_column :released_models, :file, String, null: true
    # The computer that wrote an answer; empty for the hub's own server.
    add_column :chat_messages, :agent_id, Int64, null: true
    add_column :reports, :agent_id, Int64, null: true

    # How much each computer answered, without which chats these were.
    create_table :answer_days do
      primary :id, Int64, auto_increment: true
      column :agent_id, Int64
      text :day
      column :answers, Int32
      timestamps
    end
    add_index :answer_days, [:agent_id, :day], unique: true
  end
end
