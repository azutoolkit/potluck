require "cql"

# Work that a run's judge wants done again, by computers of other maintainers.
class CreateRepeats < CQL::Migration(20261228200000_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :repeats do
      primary :id, Int64, auto_increment: true
      column :training_run_id, Int64
      column :round, Int32
      text :contribution_id
      # Nobody has it while these are 0.
      column :agent_id, Int64
      column :user_id, Int64
      column :leased_until, Time
      # The result, by its hash. Empty until it is there.
      text :sha256
      timestamps
    end
    # One computer at a time for one piece, however many ask at the same moment.
    add_index :repeats, [:training_run_id, :round, :contribution_id], unique: true
    # The maintainer whose computer did the work again, when it was not the run's own judge.
    add_column :contributions, :repeated_by, Int64, null: true
  end
end
