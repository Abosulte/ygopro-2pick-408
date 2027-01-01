#!/usr/bin/env bash
# Build and verify a pinned 408 server. The live instance is switched only after build.
# BUILD_ONLY=1 prepares a standalone directory without touching PM2.
# CHECK_ONLY=1 prepares the Node toolchain and checks the plan without switching.
set -euo pipefail
umask 077

# ---- 可覆盖参数（deploy.env / 环境变量优先；不设就用默认值）---------------
PACK=${PACK_4082:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)}
ENV_FILE=${DEPLOY_ENV:-$PACK/deploy.env}
if [ -f "$ENV_FILE" ]; then
    set -a
    # shellcheck disable=SC1090
    . "$ENV_FILE"
    set +a
    echo "  部署参数：$ENV_FILE"
else
    echo "  部署参数：无 deploy.env，使用默认值 / 命令行环境变量"
    echo "            （模板：deploy.env.example）"
fi
# 这些变量可能没在 env 文件里定义，set -u 下先给默认
source "$PACK/upstream.lock"
BASE=${WORK_4082:-${HOME}/ygopro-2pick}
NAME=${NAME_4082:-srvpro-2pick}
RES_408=${RES_408:-}
EXPANSIONS=${EXPANSIONS_408:-$PACK/expansions}
PORT_4082=${PORT_4082:-4082}
JOBS=${JOBS:-}

DEPS_MODE=${DEPS_MODE:-${RUNTIME_4082:-auto}}
# The old LZMA1 branch emits an end marker that some size-aware YRP readers reject.
NEED_LZMA_EXT=1
source "$PACK/native/deps.sh"
source "$PACK/native/runtime.sh"
source "$PACK/native/engine.sh"
BASE=$(realpath -ms "$BASE")
[[ ! -L $BASE ]] || { echo 'WORK_4082 不能是符号链接' >&2; exit 1; }
export ALLOW_STOPPED=${ALLOW_STOPPED:-0}
[[ $ALLOW_STOPPED == [01] && ${KEEP_BUILD:-0} == [01] ]] || { echo 'ALLOW_STOPPED 和 KEEP_BUILD 只接受 0 或 1' >&2; exit 1; }
[[ $BASE != / ]] || { echo 'WORK_4082 不能是根目录' >&2; exit 1; }

if [[ -n ${KEEP_BACKUPS:-} ]] && ! [[ $KEEP_BACKUPS =~ ^[1-9][0-9]{0,5}$ && $KEEP_BACKUPS -ge 2 ]]; then
    echo 'KEEP_BACKUPS 至少为 2，留空禁用自动清理' >&2; exit 1
fi
DEPS_CACHE="$BASE.runtime/cache"
echo "==================== 1. 前置检查 ===================="
packages=(build-essential cmake git python3 curl ca-certificates util-linux xz-utils)
tools=(git gcc g++ make cmake python3 curl tar sha256sum ldd)
if [[ $DEPS_MODE == system ]]; then
    packages+=(lua5.4 liblua5.4-dev liblzma-dev libsqlite3-dev libevent-dev)
fi
if [[ ${BUILD_ONLY:-0} != 1 ]]; then tools+=(flock timeout); fi
if [[ ${INSTALL_DEPS:-0} == 1 ]]; then
    if [[ $EUID != 0 ]]; then
        echo "INSTALL_DEPS=1 需要 root，跳过自动安装。" >&2
    elif command -v apt-get >/dev/null; then
        apt-get update
        apt-get install -y "${packages[@]}"
    elif command -v dnf >/dev/null || command -v yum >/dev/null; then
        extra=()
        if [[ $DEPS_MODE == system ]]; then extra=(lua-devel libevent-devel xz-devel sqlite-devel); fi
        "$(command -v dnf || command -v yum)" install -y gcc-c++ make cmake git python3 curl ca-certificates \
            xz util-linux tar gzip "${extra[@]}"
    elif command -v pacman >/dev/null; then
        extra=()
        if [[ $DEPS_MODE == system ]]; then extra=(lua libevent sqlite); fi
        pacman -S --needed base-devel cmake git python xz curl ca-certificates "${extra[@]}"
    elif command -v apk >/dev/null && [[ $DEPS_MODE == system ]]; then
        apk add --no-cache build-base cmake git python3 lua5.4-dev xz-dev libevent-dev sqlite-dev curl ca-certificates
    else
        echo "请手动安装此发行版的构建工具。" >&2
    fi
fi
for tool in "${tools[@]}"; do
    if ! command -v "$tool" >/dev/null; then
        echo "缺少 $tool。Debian/Ubuntu 构建工具：apt-get install -y ${packages[*]}" >&2
        exit 1
    fi
done
plan_dependencies
choose luac 5.4.8 probe_luac
if [[ ${origin[node]} == bundled ]]; then
    command -v xz >/dev/null || { echo '请安装 xz-utils 以解包 Node' >&2; exit 1; }
fi
echo "upstream.lock $(sha256sum "$PACK/upstream.lock")"
export PORT_4082

[ -f "$PACK/port_2pick.py" ]             || { echo "❌ 部署包不完整：缺 port_2pick.py"; exit 1; }
[ -f "$PACK/config/generate-config.py" ] || { echo "❌ 部署包不完整：缺 config/generate-config.py"; exit 1; }
[ -f "$PACK/config/config.json.example" ]|| { echo "❌ 部署包不完整：缺 config/config.json.example"; exit 1; }
[ -d "$PACK/2pick" ]                      || { echo "❌ 部署包不完整：缺 2pick/"; exit 1; }

# 配置来源：部署者若放了自己的完整 config.json 就直接沿用；否则部署期生成
CFG_SOURCE=generated
if [ -f "$PACK/config/config.json" ]; then
    CFG_SOURCE=local
    echo "  ⚠ 检测到 $PACK/config/config.json，将使用自备设置，升级默认保留原凭据和代理名单"
    echo "     如需以自备文件覆盖这些字段，请设置 REPLACE_LOCAL_SECRETS=1"
    PORT=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8"))["port"])' "$PACK/config/config.json")
else
    PORT=$PORT_4082
fi
echo "  配置来源：$CFG_SOURCE（$([ "$CFG_SOURCE" = generated ] && echo 部署期生成 || echo 本地文件)）"

echo "  408 老效果脚本：408yuanshu@$YUANSHU_SHA"
if [ -n "$RES_408" ]; then
    if [ ! -f "$RES_408/408.cdb" ] || [ ! -f "$RES_408/lflist.conf" ]; then
        echo "❌ RES_408 指定的资源树不完整（需要 408.cdb + lflist.conf）：$RES_408"; exit 1
    fi
    echo "  ⚠ 已用 RES_408 覆盖基础资源来源：$RES_408"
fi

echo "  部署包：$PACK"
echo "  实例目录：$BASE    主端口：$PORT    pm2 名：$NAME"
echo "  基础资源：$([ -n "$RES_408" ] && echo "$RES_408" || echo "408@$RESOURCES_SHA")"

if [ "${BUILD_ONLY:-0}" != 1 ]; then
    prepare_runtime
    if [[ ${origin[pm2]} == bundled ]] && ! timeout 20 pm2 ping >/dev/null; then
        echo "无法连接 PM2，请检查部署账号、PM2_HOME 和守护进程。" >&2
        exit 1
    fi
    python3 "$PACK/scripts/runtime.py" plan "$BASE" "$CFG_SOURCE" "$NAME"
fi
report
if [ "${CHECK_ONLY:-0}" = 1 ]; then
    echo "预检通过，正式部署时将重新检查并试启动。"
    exit 0
fi

TARGET=$BASE
if [ "${BUILD_ONLY:-0}" = 1 ]; then
    [ ! -e "$TARGET" ] || { echo "Build output exists: $TARGET"; exit 1; }
else
    mkdir -p "$(dirname "$TARGET")"
    exec 9>"$TARGET.deploy.lock"
    flock -n 9 || { echo "Deployment already running"; exit 1; }
    STAGE=$(mktemp -d "$TARGET.stage.XXXXXXXX")
    cleanup_stage() {
        local status=$?
        trap - EXIT HUP INT TERM
        if [[ $STAGE == "$TARGET.stage."???????? && -d $STAGE && ! -L $STAGE ]]; then
            rm -rf -- "$STAGE" || echo "清理暂存目录失败：$STAGE" >&2
        fi
        exit "$status"
    }
    trap cleanup_stage EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    BASE=$STAGE
fi

echo "==================== 2. 获取锁定源码与生产依赖 ===================="
fetch_args=(--fetch "$BASE")
if [[ -n $RES_408 ]]; then fetch_args+=(--local-resources); fi
python3 "$PACK/scripts/upstream.py" "${fetch_args[@]}"
if [[ ${BUILD_ONLY:-0} == 1 ]]; then
    prepare_runtime
else
    ln -s "$RUNTIME" "$BASE/.runtime"
fi
report > "$BASE/dependencies.txt"
printf 'runtime=%s\n' "$(realpath "$BASE/.runtime")" >> "$BASE/dependencies.txt"
cd "$BASE"
python3 "$PACK/scripts/patch-srvpro-proxy.py" "$BASE/ygopro-server.coffee"
git apply "$PACK/native/srvpro-deps.patch"
sha256sum package-lock.json
npm ci --include=dev --ignore-scripts --no-audit --no-fund
npm run build
node --check ygopro-server.js
# The optional Rust helper is not shipped with this server.
(
    if [[ -z ${SPAWN_HELPER_BIN:-} && ! -x spawn-helper/target/release/spawn-helper ]]; then
        GLOBIGNORE='./spawn-helper.test.js:./spawn-room.test.js'
    fi
    node --test ./*.test.js
)
node "$PACK/scripts/test-ctos-limit.cjs" "$BASE/YGOProMessages.js"
npm ci --omit=dev --ignore-scripts --no-audit --no-fund

mkdir -p "$BASE/config" "$BASE/decks" "$BASE/replays" "$BASE/logs" \
         "$BASE/ygopro/2pick" "$BASE/ygopro/expansions/script"

echo "==================== 3. 生成 srvpro 配置（部署期，零敏感数据进仓库）===================="
if [ "$CFG_SOURCE" = local ]; then
    cp "$PACK/config/config.json" "$BASE/config/config.json"
    echo "  已复制本地提供的 config.json"
else
    python3 "$PACK/config/generate-config.py" \
        --template "$PACK/config/config.json.example" \
        --out "$BASE/config/config.json" --force
fi
# 验收端口一律以「最终生效的配置」为准
PORT=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1],encoding="utf-8"))["port"])' "$BASE/config/config.json")

echo "==================== 4. 运行目录：2pick 规则 + 408 老效果覆写层 ===================="
cp -a "$PACK/2pick/." "$BASE/ygopro/2pick/"
if [ -d "$EXPANSIONS" ]; then
    cp -a "$EXPANSIONS/." "$BASE/ygopro/expansions/"
    echo "  已铺 408 老效果脚本 -> ygopro/expansions/script/"
fi
bash "$PACK/scripts/install-yuanshu.sh" "$YUANSHU_SHA" "$BASE/ygopro/expansions/script"
if command -v sqlite3 >/dev/null 2>&1; then
    echo "卡池张数：$(sqlite3 "$BASE/ygopro/2pick/408.cdb" 'select count(*) from datas;' 2>/dev/null || echo '读取失败')"
fi

echo "==================== 5. 核对已锁定的脚本树 ===================="
NSUB=$(find "$BASE/src/script" -type f -name '*.lua' | wc -l)
echo "  script/ 子模块 lua 数：$NSUB"
[ "$NSUB" -ge 100 ] || { echo "❌ script 子模块没拉全，检查网络 / Git 版本"; exit 1; }

echo "==================== 5b. 基础资源（408 卡库与禁限表、server 基础脚本）===================="
if [ -z "$RES_408" ]; then
    RES_408="$BASE/resources408"
fi
cp "$RES_408/408.cdb" "$BASE/ygopro/cards.cdb"
cp "$RES_408/lflist.conf" "$BASE/ygopro/lflist.conf"
cp "$BASE/src/strings.conf" "$BASE/ygopro/strings.conf"
cp -a "$BASE/src/script" "$BASE/ygopro/"
# A detached checkout has its own Git directory. It never belongs in the runtime.
rm -rf -- "$BASE/ygopro/script/.git"
# 官方 script 子模块本来就不含 special.lua。即使旧资源树里带了一份也不用删：
# ScriptReaderEx 的固定查找序是 ./specials/ -> ./expansions/script/ -> ./script/，
# expansions 版存在时 script 版永远读不到（"always read expansions first"）。
# 这里只提示，避免有人误以为两份都在生效。
if [ -f "$BASE/ygopro/script/special.lua" ]; then
    echo "  ℹ 检测到 ygopro/script/special.lua：expansions 版优先，这份不会被加载（保留不删）"
fi

echo "==================== 6. 打内核补丁 + 生成 special.lua ===================="
python3 "$PACK/port_2pick.py" --root "$BASE/src" --pack "$PACK"
SP="$BASE/src/expansions/script/special.lua"
[ -f "$SP" ] || { echo "❌ port_2pick.py 没生成 $SP"; exit 1; }
grep -q "Auxiliary.Load2PickRule" "$SP" || { echo "❌ special.lua 缺 2pick 规则挂载"; exit 1; }
grep -q "EFFECT_DISABLE_FIELD" "$SP"   || { echo "❌ special.lua 缺禁用额外怪兽区"; exit 1; }
mkdir -p "$BASE/ygopro/expansions/script"
cp -f "$SP" "$BASE/ygopro/expansions/script/special.lua"
mkdir -p "$BASE/compiler"
install_luac "$BASE/compiler/lua-5.4.8"
"$BASE/.tools/luac5.4" -p "$SP"
python3 "$PACK/scripts/check-rules.py" "$BASE/ygopro"
(cd "$BASE/ygopro" && sha256sum expansions/script/special.lua 2pick/cardnames.txt > rules.sha256)
echo "  已同步 expansions/script/special.lua（$(wc -c < "$SP") bytes）"

echo "==================== 7. 编译 ===================="
# 小内存机器 make -j$(nproc) 会 OOM；默认按 CPU / 可用内存取小值，上限 4
if [ -z "$JOBS" ]; then
    CPU=$(nproc 2>/dev/null || echo 2)
    MEM_GB=$(awk '/MemAvailable/ {printf "%d", $2/1024/1024}' /proc/meminfo 2>/dev/null || echo 2)
    if [ -z "$MEM_GB" ]; then MEM_GB=2; fi
    if [ "$MEM_GB" -lt 1 ]; then MEM_GB=1; fi
    JOBS=$CPU
    if [ "$JOBS" -gt "$MEM_GB" ]; then JOBS=$MEM_GB; fi
    if [ "$JOBS" -gt 4 ]; then JOBS=4; fi
    if [ "$JOBS" -lt 1 ]; then JOBS=1; fi
fi
echo "编译并行度 -j$JOBS（可用 JOBS= 或 deploy.env 覆盖）"
build_engine "$PACK" "$BASE/compiler" "$BASE/src" "$BASE/ygopro"
BIN_NEW="$BASE/ygopro/ygopro"
echo "---- 二进制自检 ----"
for sym in SavePickDeck GetStartCount ResetTimeLimit IsPlayerNeedToPickDeck Exile PickLog; do
    n=$(grep -ac "$sym" "$BIN_NEW" || true)
    echo "  $sym => $n"
    if [ "$n" -lt 1 ]; then echo "❌ 二进制缺 $sym，补丁没进构建"; exit 1; fi
done
grep -aq "2pick-sync.log" "$BIN_NEW" || { echo "❌ 卡号补发标记缺失"; exit 1; }
if command -v strip >/dev/null 2>&1; then strip "$BIN_NEW"; fi
chmod +x "$BASE/ygopro/ygopro"
echo "  已安装 $BASE/ygopro/ygopro ($(wc -c < "$BASE/ygopro/ygopro") bytes)"

# Only remove known build inputs inside this newly created instance.
if [[ ${KEEP_BUILD:-0} == 0 ]]; then
    rm -rf -- "$BASE/src" "$BASE/compiler" "$BASE/.git"
    if [[ $RES_408 == "$BASE/resources408" ]]; then rm -rf -- "$BASE/resources408"; fi
fi
if [ "${BUILD_ONLY:-0}" = 1 ]; then
    exit 0
fi

cd "$PACK"
python3 "$PACK/scripts/runtime.py" smoke "$BASE"
# Serialize listener selection across this user's 4082 instances, including the actual bind.
exec 8>"$HOME/.ygopro-2pick-ports.lock"
flock 8
python3 "$PACK/scripts/runtime.py" plan "$TARGET" "$CFG_SOURCE" "$NAME" "$BASE"
BACKUP="$TARGET.bak-$(date +%Y%m%d-%H%M%S)-$$"
OLD_RUNNING=0
OLD_STOPPED=0
OLD_NODE=
OLD_MOVED=0
NEW_MOVED=0
rollback() {
    status=$?
    trap - EXIT HUP INT TERM
    if [ "$status" != 0 ]; then
        if [ "$NEW_MOVED" = 1 ]; then
            pm2 delete "$NAME" || true
            mv "$TARGET" "$BASE" || true
        fi
        if [ "$OLD_MOVED" = 1 ]; then mv "$BACKUP" "$TARGET" || true; fi
        if [ "$OLD_RUNNING" = 1 ]; then
            PATH="${OLD_NODE%/*}:$PATH" "$(command -v pm2)" start "$TARGET/ygopro-server.js" --name "$NAME" \
                --cwd "$TARGET" --interpreter "$OLD_NODE" &&
                python3 "$PACK/scripts/runtime.py" ready "$TARGET" "$NAME" &&
                pm2 save || echo "恢复失败，请检查 PM2 与 $BACKUP" >&2
        elif [[ $OLD_STOPPED == 1 ]]; then
            echo "原 PM2 条目已停机并注销。请核实 $TARGET 和 $BACKUP，手动重新部署或恢复注册。" >&2
        fi
    fi
    exit "$status"
}
# From here rollback owns BASE. Preserve failed candidates for inspection.
trap rollback EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
OLD_PID=$(python3 "$PACK/scripts/runtime.py" deploy-owner "$TARGET" "$NAME")
if [[ $OLD_PID == stopped ]]; then
    pm2 delete "$NAME"
    OLD_STOPPED=1
elif [[ $OLD_PID != 0 ]]; then
    OLD_NODE=$(readlink -e "/proc/$OLD_PID/exe")
    test -x "$OLD_NODE"
    pm2 delete "$NAME"
    OLD_RUNNING=1
fi
if [ -e "$TARGET" ]; then
    for item in decks replays logs; do
        if [ -e "$TARGET/$item" ]; then cp -a "$TARGET/$item/." "$BASE/$item/"; fi
    done
    # Copy again after stopping PM2 so final writes to sidecar files survive.
    python3 "$PACK/scripts/runtime.py" plan "$TARGET" "$CFG_SOURCE" "$NAME" "$BASE"
    mv "$TARGET" "$BACKUP"
    OLD_MOVED=1
fi
mv "$BASE" "$TARGET"
NEW_MOVED=1
cd "$TARGET"
pm2 start "$TARGET/ygopro-server.js" --name "$NAME" --cwd "$TARGET" --interpreter "$(command -v node)" --update-env
python3 "$PACK/scripts/runtime.py" ready "$TARGET" "$NAME"
(cd "$TARGET/ygopro" && sha256sum -c rules.sha256)
python3 "$PACK/scripts/check-rules.py" "$TARGET/ygopro"
pm2 save
trap - EXIT HUP INT TERM
echo "部署完成：$TARGET"
if [[ -n ${KEEP_BACKUPS:-} ]]; then
    python3 "$PACK/scripts/prune-backups.py" "$TARGET" --keep "$KEEP_BACKUPS" --protect "$BACKUP" --apply ||
        echo "服务已上线，清理旧备份失败，请手动核对。" >&2
fi
python3 "$PACK/scripts/runtime.py" inventory "$TARGET" || echo "请手动核对备份与磁盘余量" >&2
