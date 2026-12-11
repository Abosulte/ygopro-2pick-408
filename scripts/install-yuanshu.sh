#!/usr/bin/env bash
set -euo pipefail
revision=$1
destination=$2
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

git init -q "$scratch"
GIT_TERMINAL_PROMPT=0 git -C "$scratch" fetch --quiet --depth 1 \
    https://github.com/Abosulte/ygopro-scripts "$revision"
git -C "$scratch" checkout -q --detach FETCH_HEAD

shopt -s nullglob
scripts=()
for script in "$scratch"/c*.lua; do
    if [[ ${script##*/} =~ ^c[0-9]+\.lua$ && -f "$script" && ! -L "$script" ]]; then
        scripts+=("$script")
    fi
done
if [ "${#scripts[@]}" -eq 0 ]; then
    echo "408yuanshu: no card scripts found at $revision" >&2
    exit 1
fi
mkdir -p "$destination"
cp -- "${scripts[@]}" "$destination/"
echo "408yuanshu@$revision: installed ${#scripts[@]} card scripts in $destination"
