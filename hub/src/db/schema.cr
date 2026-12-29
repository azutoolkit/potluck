# Generated from the database by `azu db:migrate` and `azu db:rollback`: do not edit, change it with a migration.
# URL, adapter and pool settings come from CQL.config (src/initializers/cql_config.cr).
PotluckDB = Azu::CQL.schema :hub_db do
  table :agents do
    primary :id, Int64
    bigint :user_id
    text :name
    text :token_digest, unique: true
    text :token_hint
    timestamp :last_used_at, null: true
    timestamp :revoked_at, null: true
    text :kind, null: true
    text :public_key, null: true
    text :mesh_owner, null: true
    text :mesh_door, sql_type: :text, null: true
    text :mesh_node, null: true
    text :mesh_file, null: true
    timestamp :mesh_seen_at, null: true
    bigint :approved_by, null: true
    timestamp :approved_at, null: true
    timestamps
    foreign_key [:user_id], references: :users, references_columns: [:id]
  end

  table :answer_days do
    primary :id, Int64
    bigint :agent_id
    text :day
    integer :answers
    timestamps
    index [:agent_id, :day], unique: true
  end

  table :chat_messages do
    primary :id, Int64
    bigint :chat_id
    text :role
    text :body, sql_type: :text
    text :model
    text :state
    integer :tokens
    bigint :agent_id, null: true
    timestamps
    index [:chat_id]
  end

  table :chats do
    primary :id, Int64
    bigint :user_id
    text :title, sql_type: :text
    text :model
    boolean :sensitive, default: "false"
    timestamps
    index [:user_id]
  end

  table :contributions do
    primary :id, Int64
    text :public_id, unique: true
    bigint :training_run_id
    integer :round
    integer :position
    bigint :user_id
    bigint :agent_id
    text :sha256
    integer :examples
    text :public_key
    text :signature
    text :status
    text :reason
    bigint :loss_e6
    bigint :scale_e6
    boolean :audited, default: "false"
    bigint :repeated_by, null: true
    timestamps
    index [:training_run_id, :round]
    index [:user_id]
  end

  table :cql_schema_migrations do
    primary :id, Int32
    text :name
    bigint :version, unique: true
    text :created_at, null: true
    text :updated_at, null: true
  end

  table :flags do
    primary :id, Int64
    bigint :training_run_id
    text :contribution_id
    bigint :user_id
    text :reason, sql_type: :text
    text :answer, sql_type: :text
    timestamps
  end

  table :record_entries do
    primary :id, Int64
    text :chain
    integer :seq
    text :prev
    text :kind
    text :at
    text :body, sql_type: :text
    text :entry_hash
    timestamps
    index [:chain, :seq], unique: true
  end

  table :released_models do
    primary :id, Int64
    bigint :training_run_id
    text :name, unique: true
    text :status
    bigint :first_by, null: true
    bigint :second_by, null: true
    text :file, null: true
    timestamps
  end

  table :repeats do
    primary :id, Int64
    bigint :training_run_id
    integer :round
    text :contribution_id
    bigint :agent_id
    bigint :user_id
    timestamp :leased_until
    text :sha256
    timestamps
    index [:training_run_id, :round, :contribution_id], unique: true
  end

  table :reports do
    primary :id, Int64
    bigint :user_id
    text :model
    text :reason, sql_type: :text
    text :answer, sql_type: :text
    text :state
    bigint :agent_id, null: true
    timestamps
  end

  table :shards do
    primary :id, Int64
    bigint :training_run_id
    integer :round
    integer :position
    bigint :agent_id
    bigint :user_id
    text :public_key
    timestamp :leased_until
    text :contribution_id
    timestamps
    index [:training_run_id, :round, :position], unique: true
  end

  table :training_runs do
    primary :id, Int64
    text :slug, unique: true
    text :title
    text :goal, sql_type: :text
    text :model_name
    text :model_licence
    text :data_name
    text :data_licence
    text :job, sql_type: :text
    text :test_commitment
    bigint :proposer_id
    text :status
    integer :round
    integer :rounds
    integer :shards
    text :adapter
    text :round_state
    timestamp :round_ends_at, null: true
    integer :round_minutes
    timestamps
  end

  table :users do
    primary :id, Int64
    text :email, unique: true
    text :password_digest
    text :public_id, null: true
    text :handle, null: true
    text :role, null: true
    timestamp :cleared_at, null: true
    text :instructions, sql_type: :text, null: true
    timestamps
    index [:handle], unique: true
    index [:public_id], unique: true
  end
end
