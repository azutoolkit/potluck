module Potluck
  # A transaction that gives what its block gave. (`PotluckDB.transaction` is nil after a manual rollback, which this
  # app never does: to undo, raise.)
  def self.atomically(& : -> T) : T forall T
    PotluckDB.transaction { yield }.as(T)
  end
end
