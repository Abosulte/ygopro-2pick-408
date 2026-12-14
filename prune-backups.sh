#!/usr/bin/env bash
# Serialize manual previews and pruning with deployment and rule updates.
set -euo pipefail
umask 077
PACK=${PACK_4082:-$(cd "$(dirname "$0")" && pwd)}
source "$PACK/scripts/instance.sh"
exec 9>"$BASE.deploy.lock"
flock -n 9 || { echo '部署或规则更新正在进行' >&2; exit 1; }
python3 "$PACK/scripts/prune-backups.py" "$BASE" --keep "${KEEP_BACKUPS:-3}" "$@"
