#!/usr/bin/env bash
set -euo pipefail
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
git clone --depth 1 --branch server https://github.com/mycard/ygopro "$scratch/engine"
git -C "$scratch/engine" submodule update --init --depth 1
head_sha() {
    local result
    result=$(git ls-remote --exit-code "$1" "$2")
    printf '%s\n' "${result%%$'\t'*}"
}
srv=$(head_sha https://github.com/mycard/srvpro HEAD)
engine=$(git -C "$scratch/engine" rev-parse HEAD)
core=$(git -C "$scratch/engine/ocgcore" rev-parse HEAD)
scripts=$(git -C "$scratch/engine/script" rev-parse HEAD)
resources=$(head_sha https://github.com/Abosulte/ygopro-scripts refs/heads/408)
yuanshu=$(head_sha https://github.com/Abosulte/ygopro-scripts refs/heads/408yuanshu)
printf 'SRVPRO_COMMIT=%s\nYGOPRO_SHA=%s\nCORE_SHA=%s\nSCRIPTS_SHA=%s\nRESOURCES_SHA=%s\nYUANSHU_SHA=%s\n' \
    "$srv" "$engine" "$core" "$scripts" "$resources" "$yuanshu" > upstream.lock
