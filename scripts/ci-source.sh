#!/usr/bin/env bash
# Run only in a disposable node:24-bookworm container with this checkout mounted at /src.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends build-essential git python3 curl ca-certificates util-linux \
    lua5.4 liblua5.4-dev libsqlite3-dev libevent-dev liblzma-dev zlib1g-dev
npm install -g pm2@6 --no-audit --no-fund
runuser -u node -- bash -se <<'TEST'
set -euo pipefail
cd /src
export HOME=/home/node
export WORK_4082="$HOME/instance" PORT_4082=14082
trap 'pm2 kill >/dev/null || true' EXIT
CHECK_ONLY=1 bash deploy.sh
bash deploy.sh
# A running PM2 process must be recognised as the owner of both listeners.
CHECK_ONLY=1 bash deploy.sh
bash push-rules.sh
cd "$WORK_4082"
REPLAY_DIR="$HOME" node /src/scripts/test-match.cjs
python3 /src/scripts/test-replays.py "$HOME"
TEST
