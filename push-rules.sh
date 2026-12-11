#!/usr/bin/env bash
# Rebuild the single script loaded by the engine, then replace it atomically.
set -euo pipefail
PACK=${PACK_4082:-$(cd "$(dirname "$0")" && pwd)}
ENV_FILE=${DEPLOY_ENV:-$PACK/deploy.env}
if [ -f "$ENV_FILE" ]; then source "$ENV_FILE"; fi
NAME=${NAME_4082:-srvpro-2pick}
BASE=${WORK_4082:-$HOME/ygopro-2pick}
RUN=${RUN_4082:-$BASE/ygopro}
SPECIAL="$RUN/expansions/script/special.lua"
test -f "$SPECIAL"
grep -q 'local draft_cards = ' "$SPECIAL" || { echo "Run the develop deploy first"; exit 1; }
exec 9>"$BASE.deploy.lock"
flock -n 9
TMP=$(mktemp -d "$RUN/.rules.XXXXXXXX")
trap 'rm -rf -- "$TMP"' EXIT
python3 - "$PACK" "$TMP" <<'PY'
import runpy
import sys
from pathlib import Path

pack = Path(sys.argv[1])
module = runpy.run_path(str(pack / "port_2pick.py"))
module["patch_special_lua"](sys.argv[2], str(pack))
PY
if command -v luac5.4 >/dev/null; then luac5.4 -p "$TMP/expansions/script/special.lua"; fi
BACKUP=$(mktemp "$SPECIAL.backup.XXXXXXXX")
cp -p "$SPECIAL" "$BACKUP"
mv "$TMP/expansions/script/special.lua" "$SPECIAL"
if ! pm2 restart "$NAME"; then
    mv "$BACKUP" "$SPECIAL"
    pm2 restart "$NAME" || true
    exit 1
fi
echo "规则已更新，上一版：$BACKUP"
