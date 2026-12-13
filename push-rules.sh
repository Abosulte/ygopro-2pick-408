#!/usr/bin/env bash
set -euo pipefail
umask 077
PACK=${PACK_4082:-$(cd "$(dirname "$0")" && pwd)}
ENV_FILE=${DEPLOY_ENV:-$PACK/deploy.env}
if [ -f "$ENV_FILE" ]; then source "$ENV_FILE"; fi
NAME=${NAME_4082:-srvpro-2pick}
BASE=${WORK_4082:-$HOME/ygopro-2pick}
RUN=${RUN_4082:-$BASE/ygopro}
exec 9>"$BASE.deploy.lock"
flock -n 9 || { echo "另一次部署或规则更新正在运行" >&2; exit 1; }
[[ "$RUN" -ef "$BASE/ygopro" && -f "$RUN/rules.sha256" ]] ||
    { echo "请先用当前 main 完整部署并核对 RUN_4082。" >&2; exit 1; }
pid=$(python3 "$PACK/scripts/runtime.py" owner "$BASE" "$NAME")
[[ $pid != 0 ]] || { echo "未找到运行中的 $NAME" >&2; exit 1; }
(cd "$RUN" && sha256sum -c rules.sha256)
python3 "$PACK/scripts/check-rules.py" "$RUN"
TMP=$(mktemp -d "$RUN/.rules.XXXXXXXX")
BACKUP=$(mktemp -d "$RUN/rules.backup.XXXXXXXX")
files=(expansions/script/special.lua 2pick/cardnames.txt rules.sha256)
switched=0
restore() {
    status=$?
    trap - EXIT INT TERM
    if ((status != 0 && switched)); then
        echo "规则更新失败，正在从 $BACKUP 恢复" >&2
        for item in "${files[@]}"; do cp -p "$BACKUP/$item" "$RUN/$item"; done
        pm2 restart "$NAME" && python3 "$PACK/scripts/runtime.py" ready "$BASE" "$NAME" ||
            echo "恢复后未通过入房检查，请检查 PM2" >&2
    fi
    rm -rf -- "$TMP"
    exit "$status"
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
python3 - "$PACK" "$TMP" <<'PY'
import runpy
import sys
from pathlib import Path
pack = Path(sys.argv[1])
runpy.run_path(str(pack / "port_2pick.py"))["patch_special_lua"](sys.argv[2], str(pack))
PY
luac5.4 -p "$TMP/${files[0]}"
mkdir -p "$TMP/2pick" "$BACKUP/2pick" "$BACKUP/expansions/script"
cp "$PACK/${files[1]}" "$TMP/${files[1]}"
(cd "$TMP" && sha256sum "${files[0]}" "${files[1]}" > rules.sha256)
for item in "${files[@]}"; do cp -p "$RUN/$item" "$BACKUP/$item"; done
# Prevent a room from opening between the script and card-name replacements.
switched=1
pm2 stop "$NAME"
for item in "${files[@]}"; do mv "$TMP/$item" "$RUN/$item"; done
(cd "$RUN" && sha256sum -c rules.sha256)
pm2 restart "$NAME"
python3 "$PACK/scripts/runtime.py" ready "$BASE" "$NAME"
switched=0
echo "规则与卡名已更新，上一版：$BACKUP"
python3 "$PACK/scripts/runtime.py" inventory "$BASE" || echo "请手动核对备份与磁盘余量" >&2
