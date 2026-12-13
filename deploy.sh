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
OFFICIAL_PREMAKE_URL=https://github.com/premake/premake-core/releases/download/v5.0.0/premake-5.0.0-linux.tar.gz
PREMAKE_URL=${PREMAKE_URL:-$OFFICIAL_PREMAKE_URL}
if [ "$PREMAKE_URL" = "$OFFICIAL_PREMAKE_URL" ]; then
    PREMAKE_SHA256=${PREMAKE_SHA256:-8e50e143402de3ce0f0fefe4bb3f4f6a7db46c7d66203dc9f134c0348ebfe6c5}
fi
RES_408=${RES_408:-}
EXPANSIONS=${EXPANSIONS_408:-$PACK/expansions}
PORT_4082=${PORT_4082:-4082}
JOBS=${JOBS:-}

RUNTIME_4082=${RUNTIME_4082:-bundled}
case "$RUNTIME_4082" in
    bundled) source "$PACK/native/runtime.sh" ;;
    system) ;;
    *) echo "RUNTIME_4082 仅支持 bundled 或 system" >&2; exit 1 ;;
esac
BASE=$(realpath -ms "$BASE")
[[ $BASE != / ]] || { echo 'WORK_4082 不能是根目录' >&2; exit 1; }

echo "==================== 1. 前置检查 ===================="
packages=(build-essential git python3 curl ca-certificates util-linux xz-utils)
tools=(git gcc g++ make python3 curl tar sha256sum)
if [[ $RUNTIME_4082 == bundled ]]; then
    tools+=(xz readelf)
else
    packages+=(lua5.4 liblua5.4-dev liblzma-dev libsqlite3-dev libevent-dev)
    tools+=(node npm luac5.4)
    if [[ ${BUILD_ONLY:-0} != 1 ]]; then tools+=(pm2); fi
fi
if [[ ${BUILD_ONLY:-0} != 1 ]]; then tools+=(flock); fi
if [[ ${INSTALL_DEPS:-0} == 1 ]]; then
    if [[ $EUID != 0 ]]; then
        echo "INSTALL_DEPS=1 需要 root，跳过自动安装。" >&2
    elif command -v apt-get >/dev/null; then
        apt-get update
        apt-get install -y "${packages[@]}"
    elif command -v dnf >/dev/null || command -v yum >/dev/null; then
        extra=()
        if [[ $RUNTIME_4082 == system ]]; then extra=(lua-devel libevent-devel xz-devel sqlite-devel); fi
        "$(command -v dnf || command -v yum)" install -y gcc-c++ make git python3 curl ca-certificates \
            xz util-linux tar gzip "${extra[@]}"
    elif command -v pacman >/dev/null; then
        extra=()
        if [[ $RUNTIME_4082 == system ]]; then extra=(lua libevent sqlite); fi
        pacman -S --needed base-devel git python xz curl ca-certificates "${extra[@]}"
    elif command -v apk >/dev/null && [[ $RUNTIME_4082 == system ]]; then
        apk add --no-cache build-base git python3 lua5.4-dev xz-dev libevent-dev sqlite-dev curl ca-certificates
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
if [[ $RUNTIME_4082 == system ]]; then
    [[ $(node -p 'process.versions.node.split(".")[0]') -ge 22 ]] ||
        { echo "请安装 Node.js 22 或 24 后再部署" >&2; exit 1; }
    g++ -std=c++14 -x c++ - -o /dev/null -llua5.4-c++ -llzma -lsqlite3 -levent <<'CPP'
#include <lua5.4/lua.h>
#include <lzma.h>
#include <sqlite3.h>
#include <event2/event.h>
static_assert(LUA_VERSION_NUM == 504, "Lua 5.4 required");
int main() {
    auto* volatile close_lua = &lua_close;
    (void)close_lua;
    return !lzma_version_number() || !sqlite3_libversion() || !event_get_version();
}
CPP
fi
echo "依赖模式 $RUNTIME_4082，upstream.lock $(sha256sum "$PACK/upstream.lock")"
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
    if [[ $RUNTIME_4082 == bundled ]]; then prepare_node; fi
    pm2 ping >/dev/null
    python3 "$PACK/scripts/runtime.py" plan "$BASE" "$CFG_SOURCE" "$NAME"
fi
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
    BASE=$(mktemp -d "$TARGET.stage.XXXXXXXX")
fi

echo "==================== 2. 克隆 srvpro + 生产依赖 ===================="
GIT_TERMINAL_PROMPT=0 git clone https://github.com/mycard/srvpro "$BASE"
git -C "$BASE" checkout -q "$SRVPRO_COMMIT"
if [[ $RUNTIME_4082 == bundled ]]; then
    if [[ ${BUILD_ONLY:-0} == 1 ]]; then
        prepare_node
    else
        ln -s "$RUNTIME" "$BASE/.runtime"
    fi
fi
echo "Node $(node -v), npm $(npm -v)"
cd "$BASE"
python3 "$PACK/scripts/patch-srvpro-proxy.py" "$BASE/ygopro-server.coffee"
sha256sum package-lock.json
npm ci --include=dev --ignore-scripts --no-audit --no-fund
npm run build
node --check ygopro-server.js
node --test ./*.test.js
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

echo "==================== 5. 克隆 ygopro server 分支源码 ===================="
GIT_TERMINAL_PROMPT=0 git clone --no-checkout https://github.com/mycard/ygopro "$BASE/src"
git -C "$BASE/src" checkout -q "$YGOPRO_SHA"
python3 "$PACK/scripts/upstream.py" --verify-server "$BASE/src"
if ! git -C "$BASE/src" submodule update --init --depth 1 -- ocgcore script; then
    git -C "$BASE/src" submodule update --init -- ocgcore script
fi
[ "$(git -C "$BASE/src/ocgcore" rev-parse HEAD)" = "$CORE_SHA" ]
[ "$(git -C "$BASE/src/script" rev-parse HEAD)" = "$SCRIPTS_SHA" ]
NSUB=$(find "$BASE/src/script" -type f -name '*.lua' 2>/dev/null | wc -l || true)
if [ "$NSUB" -lt 100 ]; then
    echo "  ⚠ 子模块浅克隆只拿到 $NSUB 个 lua，改为完整 fetch 重试"
    git -C "$BASE/src" submodule update --init -- ocgcore script
    NSUB=$(find "$BASE/src/script" -type f -name '*.lua' 2>/dev/null | wc -l || true)
fi
echo "  script/ 子模块 lua 数：$NSUB"
[ "$NSUB" -ge 100 ] || { echo "❌ script 子模块没拉全，检查网络 / Git 版本"; exit 1; }
echo "ocgcore = $(git -C "$BASE/src/ocgcore" log --oneline -1)"
echo "script  = $(git -C "$BASE/src/script" log --oneline -1)"

echo "==================== 5b. 基础资源（408 卡库与禁限表、server 基础脚本）===================="
if [ -z "$RES_408" ]; then
    git clone --no-checkout https://github.com/Abosulte/ygopro-scripts "$BASE/resources408"
    git -C "$BASE/resources408" checkout -q "$RESOURCES_SHA"
    RES_408="$BASE/resources408"
fi
cp "$RES_408/408.cdb" "$BASE/ygopro/cards.cdb"
cp "$RES_408/lflist.conf" "$BASE/ygopro/lflist.conf"
cp "$BASE/src/strings.conf" "$BASE/ygopro/strings.conf"
cp -a "$BASE/src/script" "$BASE/ygopro/"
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
if [[ $RUNTIME_4082 == bundled ]]; then
    prepare_engine
    "$BASE/.tools/luac5.4" -p "$SP"
    PREMAKE_DEPS=(--build-lua --build-lzma --build-sqlite --build-event)
else
    luac5.4 -p "$SP"
    PREMAKE_DEPS=(--lua-deb)
fi
python3 "$PACK/scripts/check-rules.py" "$BASE/ygopro"
(cd "$BASE/ygopro" && sha256sum expansions/script/special.lua 2pick/cardnames.txt > rules.sha256)
echo "  已同步 expansions/script/special.lua（$(wc -c < "$SP") bytes）"

echo "==================== 7. 编译 ===================="
is_elf() { [ "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = "7f454c46" ]; }
premake_usable() {
    local b="$1" v
    [ -x "$b" ] || return 1
    v=$(cd /tmp && "$b" --version 2>/dev/null | head -1 || true)
    [ -n "$v" ] || return 1
    case "$v" in *beta1*|*beta2*) return 1 ;; esac
    return 0
}
PM=""
if [[ -n ${PREMAKE_BIN:-} ]]; then
    PM=$(realpath -e "$PREMAKE_BIN")
    premake_usable "$PM" || { echo "PREMAKE_BIN 无法执行：$PM" >&2; exit 1; }
elif [[ $RUNTIME_4082 == system ]] && command -v premake5 >/dev/null && premake_usable "$(command -v premake5)"; then
    PM=$(command -v premake5)
fi
if [ -z "$PM" ]; then
    [[ ${PREMAKE_SHA256:-} =~ ^[[:xdigit:]]{64}$ ]] ||
        { echo "自定义 PREMAKE_URL 需要同时设置 PREMAKE_SHA256" >&2; exit 1; }
    echo "  本机没有可用的 premake5，下载官方 5.0.0 Linux 版..."
    echo "  URL=$PREMAKE_URL（可用 PREMAKE_URL 换成镜像）"
    TMPD=$(mktemp -d)
    if ! curl -fsSL --retry 3 --retry-delay 2 -o "$TMPD/pm.tar.gz" "$PREMAKE_URL"; then
        echo "❌ premake5 下载失败。可指定 PREMAKE_BIN 后重试。"; exit 1
    fi
    printf '%s  %s\n' "$PREMAKE_SHA256" "$TMPD/pm.tar.gz" | sha256sum -c -
    tar -xzf "$TMPD/pm.tar.gz" -C "$TMPD"
    BIN=$(find "$TMPD" -type f -name '*premake*' 2>/dev/null | head -1 || true)
    if [ -z "$BIN" ]; then
        for f in $(find "$TMPD" -type f 2>/dev/null); do
            if is_elf "$f"; then BIN="$f"; break; fi
        done
    fi
    if [ -n "$BIN" ] && is_elf "$BIN"; then
        cp "$BIN" "$BASE/src/premake5" && chmod +x "$BASE/src/premake5"
    else
        echo "❌ 解出的 premake5 不是可执行文件，请设置 PREMAKE_BIN 后重试。"; exit 1
    fi
    # ELF 头对了不等于能跑：官方预编译版是 glibc 构建，Alpine/musl 上会加载失败。
    # 这里实跑一次 --version，失败就给可操作的提示，别等到 gmake 阶段才报一堆看不懂的错。
    if ! premake_usable "$BASE/src/premake5"; then
        echo "❌ 下载的 premake5 在本机无法执行（常见于 Alpine/musl；官方预编译版按 glibc 构建）。"
        echo "   请指定适配本机的 PREMAKE_BIN，或改用 glibc 发行版。"
        exit 1
    fi
    rm -rf "$TMPD"
    PM="$BASE/src/premake5"
fi
echo "premake5 = $PM ($((cd /tmp && "$PM" --version) 2>/dev/null | head -1))"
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
cd "$BASE/src"
PREMAKE_SIMD=()
# x86-64 releases must also run on hosts that do not expose AVX2 or FMA.
if [ "$(uname -m)" = x86_64 ]; then
    PREMAKE_SIMD=(--use-simd=sse2)
fi
"$PM" gmake "${PREMAKE_DEPS[@]}" "${PREMAKE_SIMD[@]}"
cd build
make config=release -j"$JOBS"
cd ..
BIN_NEW="$BASE/src/bin/release/ygopro"
[ -f "$BIN_NEW" ] || { echo "❌ 编译产物不存在：$BIN_NEW"; exit 1; }
echo "---- 二进制自检 ----"
if [[ $RUNTIME_4082 == bundled ]]; then
    dynamic=$(readelf -d "$BIN_NEW")
    if grep -Eq 'NEEDED.*lib(lua|lzma|sqlite3|event)' <<< "$dynamic"; then
        echo "自带依赖构建意外链接了系统库：$dynamic" >&2
        exit 1
    fi
fi
for sym in SavePickDeck GetStartCount ResetTimeLimit IsPlayerNeedToPickDeck Exile PickLog; do
    n=$(grep -ac "$sym" "$BIN_NEW" || true)
    echo "  $sym => $n"
    if [ "$n" -lt 1 ]; then echo "❌ 二进制缺 $sym，补丁没进构建"; exit 1; fi
done
grep -aq "2pick-sync.log" "$BIN_NEW" || { echo "❌ 卡号补发标记缺失"; exit 1; }
if command -v strip >/dev/null 2>&1; then strip "$BIN_NEW"; fi
cp -f "$BIN_NEW" "$BASE/ygopro/ygopro"
chmod +x "$BASE/ygopro/ygopro"
echo "  已安装 $BASE/ygopro/ygopro ($(wc -c < "$BASE/ygopro/ygopro") bytes)"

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
OLD_NODE=
OLD_MOVED=0
NEW_MOVED=0
rollback() {
    status=$?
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
        fi
    fi
}
trap rollback EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
OLD_PID=$(python3 "$PACK/scripts/runtime.py" owner "$TARGET" "$NAME")
if [[ $OLD_PID != 0 ]]; then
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
pm2 save
trap - EXIT INT TERM
echo "部署完成：$TARGET"
python3 "$PACK/scripts/runtime.py" inventory "$TARGET" || echo "请手动核对备份与磁盘余量" >&2
