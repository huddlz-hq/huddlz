#!/usr/bin/env bash
# PROTOTYPE, throwaway: messages on a huddl, read by the rules check first.
#
#   scripts/messaging_prototype.sh        start it, then open http://localhost:4010/dev/messaging
#   scripts/messaging_prototype.sh stop   remove its database
#
# It uses made-up people and its own database in Docker. Messages stay in
# memory and are gone when the server stops. Checks use a word list. To use
# Claude instead, which costs money and sends the words to Anthropic:
#
#   MESSAGING_PROTOTYPE_CLAUDE=1 ANTHROPIC_API_KEY=... scripts/messaging_prototype.sh
set -euo pipefail
cd "$(dirname "$0")/.."

name=huddlz-messaging-prototype
if [ "${1:-}" = stop ]; then
  docker rm -f "$name"
  exit
fi

# .dev.env would win over the settings below and point this at real dev data.
if [ -e .dev.env ]; then
  echo "This folder has a .dev.env. Run the prototype from its own worktree instead." >&2
  exit 1
fi

export MIX_ENV=dev MESSAGING_PROTOTYPE=1
export DATABASE_URL=ecto://postgres:postgres@127.0.0.1:5592/messaging_prototype
export PORT=4010 PHX_HOST=localhost PHX_IP=127.0.0.1 PHX_SCHEME=http PHX_CHECK_ORIGIN=false PHX_SERVER=true
export MAILER_ADAPTER=Swoosh.Adapters.Local
export SECRET_KEY_BASE=prototype-only-prototype-only-prototype-only-prototype-only-prototype
export TOKEN_SIGNING_SECRET=prototype-only-prototype-only-32

if ! docker start "$name" >/dev/null 2>&1; then
  docker run -d --name "$name" -p 127.0.0.1:5592:5432 --tmpfs /var/lib/postgresql/data \
    -e POSTGRES_PASSWORD=postgres imresamu/postgis:16-3.4-alpine >/dev/null
fi
until docker exec "$name" pg_isready -q -U postgres -h 127.0.0.1; do sleep 1; done

mix deps.get --check-locked >/dev/null
[ -d assets/node_modules ] || mix assets.setup
MESSAGING_PROTOTYPE=0 PHX_SERVER=false mix ash.setup --quiet

echo
echo "Open http://localhost:$PORT/dev/messaging   (Ctrl-C twice to stop)"
echo
exec mix phx.server
