#!/usr/bin/env bash
# Run with the ephemeral Compose project already started.
set -euo pipefail
bash scripts/test-stream-proxy.sh
docker compose exec -T draft python3 /opt/408/scripts/runtime.py ready /app
docker compose exec -T -e ABORT_DRAFT=1 draft node - < scripts/test-match.cjs
docker compose exec -T -e REPLAY_DIR=/tmp draft node - < scripts/test-match.cjs
docker compose exec -T draft python3 - /tmp < scripts/test-replays.py
