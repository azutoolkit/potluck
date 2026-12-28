#!/bin/sh
# Starts the hub in a container that was given no secrets: it makes them once and keeps them in the volume. Used by compose.yml.
# A real hub gets its secrets from outside instead: whoever has this volume can read the chats.
set -eu
secrets=storage/secrets.env
if [ ! -s "$secrets" ]; then
  umask 077
  for name in CSRF_SECRET SESSION_SECRET CHAT_SECRET; do
    echo "$name=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  done > "$secrets.new"
  mv "$secrets.new" "$secrets"
fi
set -a
. "./$secrets"
set +a
[ "${1:-}" = ./hub ] && ./migrate
exec "$@"
