require "./hub"

# JoobQ worker process: runs the queues configured in src/initializers/joobq.cr.
# Start it with `azu jobs:worker`, or `crystal run src/worker.cr -- --worker`.

Log.info { "Starting JoobQ workers for queues: #{JoobQ.queues.keys.join(", ")}" }
Log.info { "Default queue: #{JoobQ.config.default_queue}, retries: #{JoobQ.config.retries}" }

# JoobQ.forge installs signal handlers and drains jobs before exiting.

# Runs the steps of the durable runs in src/runs, beside the queues.
runs_worker = Azu::Runs.worker
runs_worker.start
at_exit { runs_worker.stop }

# Starts the queues and blocks
JoobQ.forge
