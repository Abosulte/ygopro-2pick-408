#!/usr/bin/env bash
# Run only in a disposable Debian/Ubuntu container with a read-only checkout at /src.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends build-essential cmake git python3 curl ca-certificates util-linux xz-utils
if [[ ${1:-} == system ]]; then
    apt-get install -y --no-install-recommends libsqlite3-dev libevent-dev liblzma-dev liblua5.4-dev lua5.4
elif [[ ${1:-} == mixed || ${1:-} == legacy-lzma ]]; then
    apt-get install -y --no-install-recommends libsqlite3-dev libevent-dev liblzma-dev
fi
useradd -m duel
runuser -u duel -- bash -se -- "${1:-bundled}" <<'TEST'
set -euo pipefail
cd /src
export HOME=/home/duel
export WORK_4082="$HOME/instance" PORT_4082=14082
case $1 in
    system)
        export DEPS_MODE=system
        mkdir "$HOME/tools"
        cp native/package*.json "$HOME/tools/"
        (cd "$HOME/tools" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund)
        export PATH="$HOME/tools/node_modules/.bin:$PATH"
        ;;
    mixed|legacy-lzma) export DEPS_MODE=auto ;;
    bundled)
        export DEPS_MODE=bundled
        for tool in node npm pm2 luac5.4; do
            if command -v "$tool"; then echo "Unexpected system $tool"; exit 1; fi
        done
        ;;
esac
trap 'bash /src/pm2.sh kill >/dev/null || true' EXIT
CHECK_ONLY=1 bash deploy.sh
test ! -e "$WORK_4082"
bash deploy.sh
for dep in node pm2 lua luac sqlite lzma event; do
    expected=bundled
    if [[ $1 == system || ( $1 == mixed && ( $dep == node || $dep == sqlite || $dep == event || $dep == lzma ) ) ]]; then
        expected=system
    fi
    if [[ $1 == legacy-lzma && ( $dep == sqlite || $dep == event || $dep == lzma ) ]]; then
        expected=system
    fi
    grep -F "$dep=$expected " "$WORK_4082/dependencies.txt"
done
if [[ $1 == legacy-lzma ]]; then grep '^lzma=system 5\.2\.' "$WORK_4082/dependencies.txt"; fi
for tree in src resources408 compiler .git ygopro/script/.git; do
    test ! -e "$WORK_4082/$tree"
done
if [[ $1 == mixed ]]; then
    bash pm2.sh stop srvpro-2pick
    if CHECK_ONLY=1 bash deploy.sh; then exit 1; fi
    if ALLOW_STOPPED=1 bash push-rules.sh; then exit 1; fi
    ALLOW_STOPPED=1 KEEP_BUILD=1 bash deploy.sh
    test -d "$WORK_4082/compiler"
    test "$(git -C "$WORK_4082/src" rev-list --count HEAD)" = 1
    bash prune-backups.sh
fi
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
