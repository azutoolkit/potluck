require "cql"

# Chats that stay on the hub's own server.
class AddSensitiveToChats < CQL::Migration(20261229202024_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    # Set once a message in it may be about health, law, money or a personal crisis, and never taken back.
    add_column :chats, :sensitive, Bool, null: false, default: false
  end
end
