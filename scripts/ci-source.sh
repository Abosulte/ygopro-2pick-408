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
        # Old client only for the upgrade regression, never installed into the instance.
        mkdir "$HOME/legacy"
        npm install --prefix "$HOME/legacy" --no-save --ignore-scripts --no-audit --no-fund pm2@6.0.14
        legacy="$HOME/legacy/node_modules/.bin"
        (
            export PM2_HOME="$HOME/legacy-home"
            trap '"$legacy/pm2" kill >/dev/null || true' EXIT
            "$legacy/pm2" ping
            DEPS_MODE=auto CHECK_ONLY=1 bash deploy.sh > "$HOME/legacy-plan"
            grep '^pm2=system 7\.' "$HOME/legacy-plan"
        )
        ;;
    mixed) export DEPS_MODE=auto ;;
    legacy-lzma)
        export DEPS_MODE=auto KEEP_BUILD=1
        # Confirm that system mode rejects the real 5.2 library, independently of Node/PM2.
        (
            DEPS_MODE=system
            NEED_LZMA_EXT=1
            source native/deps.sh
            if choose lzma 5.8.5 probe_lzma; then exit 1; fi
        )
        ;;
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
    if [[ $1 == legacy-lzma && ( $dep == sqlite || $dep == event ) ]]; then
        expected=system
    fi
    grep -F "$dep=$expected " "$WORK_4082/dependencies.txt"
done
if [[ $1 == legacy-lzma ]]; then
    grep '^lzma=bundled 5\.8\.5' "$WORK_4082/dependencies.txt"
    if readelf -d "$WORK_4082/ygopro/ygopro" | grep 'NEEDED.*liblzma'; then exit 1; fi
else
    for tree in src resources408 compiler .git ygopro/script/.git; do
        test ! -e "$WORK_4082/$tree"
    done
fi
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
if [[ $1 == system ]]; then
    # Reproduce the 6.x client / 7.x daemon warning with real, occupied listeners.
    pid=$(pm2 pid srvpro-2pick)
    DEPS_MODE=auto CHECK_ONLY=1 bash deploy.sh > "$HOME/current-plan"
    grep '^pm2=system 7\.' "$HOME/current-plan"
    PATH="$legacy:$PATH" DEPS_MODE=auto CHECK_ONLY=1 bash deploy.sh > "$HOME/upgrade-plan"
    grep '^pm2=system 6\.0\.14 ' "$HOME/upgrade-plan"
    [[ $(PATH="$legacy:$PATH" python3 scripts/runtime.py owner "$WORK_4082" srvpro-2pick) == "$pid" ]]
    [[ $(pm2 pid srvpro-2pick) == "$pid" ]]
fi
bash push-rules.sh
pid=$(bash pm2.sh pid srvpro-2pick)
[[ /proc/$pid/exe -ef $runtime/bin/node ]]
cd "$WORK_4082"
REPLAY_DIR="$HOME" "$runtime/bin/node" /src/scripts/test-match.cjs
python3 /src/scripts/test-replays.py "$HOME"
if [[ $1 == legacy-lzma ]]; then
    # Control in this disposable container only. Build the same source using the old
    # encoder, then verify its end-marked streams separately from the release above.
    cmake -S /src -B "$HOME/control" -DCMAKE_BUILD_TYPE=Release \
        -DYGOPRO="$PWD/src" -DLUA="$PWD/compiler/lua-5.4.8"
    cmake --build "$HOME/control" --parallel 4
    ldd "$HOME/control/ygopro" | grep 'liblzma.so'
    xz --version | grep 'liblzma 5\.2\.'
    bash /src/pm2.sh stop srvpro-2pick
    install -m755 "$HOME/control/ygopro" ygopro/ygopro
    bash /src/pm2.sh restart srvpro-2pick
    PATH="$runtime/bin:$PATH" python3 /src/scripts/runtime.py ready "$PWD" srvpro-2pick
    REPLAY_DIR="$HOME/control" "$runtime/bin/node" /src/scripts/test-match.cjs
    python3 /src/scripts/test-replays.py "$HOME/control" --legacy-eopm
fi
TEST
