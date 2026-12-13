#!/usr/bin/env bash
# Management commands always follow the installed instance, even after git pull.
ENV_FILE=${DEPLOY_ENV:-$PACK/deploy.env}
if [[ -f $ENV_FILE ]]; then
    set -a
    source "$ENV_FILE"
    set +a
fi
NAME=${NAME_4082:-srvpro-2pick}
BASE=${WORK_4082:-$HOME/ygopro-2pick}
BASE=$(realpath -ms "$BASE")
LUAC=luac5.4
if [[ -L $BASE/.runtime || -d $BASE/.runtime ]]; then
    for tool in node pm2; do
        [[ -x $BASE/.runtime/bin/$tool ]] ||
            { echo "实例缺少 $tool，请检查 $BASE/.runtime 或重新完整部署。" >&2; exit 1; }
    done
    export PATH="$BASE/.runtime/bin:$PATH"
    LUAC="$BASE/.tools/luac5.4"
elif ! command -v pm2 >/dev/null; then
    echo "未找到实例自带的 PM2 或系统 PM2，请确认 WORK_4082 并先完整部署。" >&2
    exit 1
fi
