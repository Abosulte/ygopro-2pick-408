#!/usr/bin/env bash
# Run only in a disposable Debian 12 container with a read-only checkout at /src.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends build-essential git python3 curl ca-certificates util-linux xz-utils
useradd -m duel
runuser -u duel -- bash -se <<'TEST'
set -euo pipefail
cd /src
export HOME=/home/duel
export WORK_4082="$HOME/instance" PORT_4082=14082
for tool in node npm pm2 luac5.4; do
    if command -v "$tool"; then echo "Unexpected system $tool"; exit 1; fi
done
trap 'bash /src/pm2.sh kill >/dev/null || true' EXIT
CHECK_ONLY=1 bash deploy.sh
test ! -e "$WORK_4082"
bash deploy.sh
runtime=$(realpath -e "$WORK_4082/.runtime")
[[ $runtime == "$WORK_4082.runtime/"* ]]
test -x "$WORK_4082/.tools/luac5.4"
bash pm2.sh
# A running PM2 process must be recognised as the owner of both listeners.
CHECK_ONLY=1 bash deploy.sh
bash push-rules.sh
pid=$(bash pm2.sh pid srvpro-2pick)
[[ /proc/$pid/exe -ef $runtime/bin/node ]]
cd "$WORK_4082"
REPLAY_DIR="$HOME" "$runtime/bin/node" /src/scripts/test-match.cjs
python3 /src/scripts/test-replays.py "$HOME"
TEST
