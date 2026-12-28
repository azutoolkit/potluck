# URL, adapter and pool settings come from CQL.config (src/initializers/cql_config.cr).
PotluckDB = Azu::CQL.schema :hub_db do
  table :cql_schema_migrations do
    primary :id, Int32
    text :name
    bigint :version
    timestamps
  end

  # Add your tables here
  # Example:
  # table :posts do
  #   primary :id, Int64
  #   text :title
  #   text :body
  #   boolean :published, default: "false"
  #   timestamps
  # end

  table :users do
    primary :id, Int64, auto_increment: true
    text :email, unique: true
    text :password_digest
    timestamps
  end

  table :agents do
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
