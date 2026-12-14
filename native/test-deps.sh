#!/usr/bin/env bash
# Offline selection/cache tests. Integration jobs separately use real headers and binaries.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
NEED_LZMA_EXT=1
DEPS_MODE=auto
DEPS_CACHE="$tmp/cache"
source native/deps.sh
if ( DEPS_MODE=unknown; source native/deps.sh ) 2>/dev/null; then exit 1; fi

# One failing probe must not change unrelated choices.
probe_node() { return 1; }
probe_lua() { echo 'Lua 5.4'; }
probe_lzma() { return 1; }
probe_sqlite() { echo '3.x'; }
probe_event() { echo '2.x'; }
plan_dependencies
[[ ${origin[node]} == bundled && ${origin[npm]} == bundled && ${origin[lzma]} == bundled ]]
[[ ${origin[lua]} == system && ${origin[sqlite]} == system && ${origin[event]} == system ]]
DEPS_MODE=system
if choose node 24 probe_node 2>/dev/null; then exit 1; fi
DEPS_MODE=bundled
plan_dependencies
if report | grep '=system '; then exit 1; fi

# A successful cache hit does not fetch. Corruption must be detected before extraction.
curl() {
    echo fetch >> "$tmpdir/calls"
    while [[ $1 != -o ]]; do shift; done
    printf '%s' "$payload" > "$2"
}
tmpdir=$tmp
payload=good
sum=$(printf good | sha256sum)
sum=${sum%% *}
path=$(archive mock "$sum")
[[ $(archive mock "$sum") == "$path" && $(wc -l < "$tmp/calls") == 1 ]]
printf corrupt > "$path"
payload=bad
if ( set -e; archive mock "$sum" ) >/dev/null 2>&1; then exit 1; fi
payload=good
[[ $(cat "$(archive mock "$sum")") == good ]]
echo 'Dependency selection and archive checks passed'
