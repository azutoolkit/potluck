#!/bin/bash
# Builds and starts a hub, and runs the whole product against it (about two minutes). Needs Crystal, Node with Playwright, the
# potluck command, Redis, and an empty database in DATABASE_URL. It downloads mesh-llm, unless POTLUCK_MESH_LLM names a folder with it.
set -euo pipefail
cd "$(dirname "$0")/../hub"
: "${DATABASE_URL:?an empty database for the test}"
export CRYSTAL_ENV=development HOST=127.0.0.1 PORT=4100 PERFORMANCE_MONITORING=false
export AI_PROVIDER=custom AI_MODEL=auto AI_URL=http://127.0.0.1:4103/v1 CHAT_MODELS= MESH_URL=http://127.0.0.1:9338/v1 SAFETY_MODEL=guard SAFETY_URL=http://127.0.0.1:4102/v1
export AUTH_THROTTLE_REGISTER=1000 AUTH_THROTTLE_LOGIN=1000 AUTH_THROTTLE_ADDRESS=1000
export CHAT_SECRET=${CHAT_SECRET:-$(openssl rand -hex 32)} SESSION_SECRET=${SESSION_SECRET:-$(openssl rand -hex 32)}
BLOBS_DIR=$(mktemp -d); export BLOBS_DIR
mkdir -p bin
for program in server worker migrate maintainer; do
  [ -n "${SKIP_BUILD:-}" ] || crystal build "src/$program.cr" -o "bin/$program"
done
bin/migrate
bin/server > "$BLOBS_DIR/server.log" 2>&1 & server=$!
bin/worker --worker > "$BLOBS_DIR/worker.log" 2>&1 & worker=$!
trap 'kill $server $worker 2>/dev/null || true; wait $server $worker 2>/dev/null || true; rm -rf "$BLOBS_DIR"' EXIT
for _ in $(seq 40); do curl -sf "http://localhost:$PORT/health" > /dev/null && break; sleep 0.5; done
export HUB="http://localhost:$PORT" GRANT='bin/maintainer "$1" "$2"'
node ../e2e/run.mjs || { tail -n 40 "$BLOBS_DIR"/*.log; echo "--- warnings"; grep -hE " (WARN|ERROR) |potluck\." "$BLOBS_DIR"/*.log | tail -n 40; exit 1; }
