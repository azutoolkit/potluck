# Durable runs (src/runs): work in several steps that survives a restart and can wait for a person's decision. They
# are kept in JoobQ's Redis and run by the worker process (src/worker.cr). `azu runs:list` shows them. See
# docs/reference/api/runs.md in azu.
require "azu/runs"

# Who may read and cancel a run it did not start, an operator for example:
# Azu::Runs.configure do |config|
#   config.visible = ->(principal : Azu::Auth::Principal, actor : Azu::Runs::Actor?) { principal.has_role?("ops") }
# end
