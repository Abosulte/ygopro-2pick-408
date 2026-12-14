#!/usr/bin/env bash
# Sourced with set -euo pipefail. Only the installer probes PATH, never a restart.
# The caller supplies DEPS_MODE, DEPS_CACHE and (for replay checks) NEED_LZMA_EXT.
declare -A origin=() detail=()
case "$DEPS_MODE" in
    auto|system|bundled) ;;
    *) echo "依赖模式必须是 auto、system 或 bundled，收到 $DEPS_MODE" >&2; exit 1 ;;
esac

# A failed or interrupted download must never replace a verified archive.
archive() (
    set -e
    local url=$1 sum=$2 cached="$DEPS_CACHE/$2" tmp
    [[ $sum =~ ^[0-9a-f]{64}$ ]] || { echo "无效 SHA-256: $url" >&2; exit 1; }
    mkdir -p "$DEPS_CACHE"
    if [[ ! -f $cached ]] || ! printf '%s  %s\n' "$sum" "$cached" | sha256sum -c --status; then
        tmp=$(mktemp "$cached.tmp.XXXXXXXX")
        trap 'rm -f -- "$tmp"' EXIT
        curl -fsSL --retry 4 --retry-delay 3 -o "$tmp" "$url" || exit 1
        printf '%s  %s\n' "$sum" "$tmp" | sha256sum -c - >&2 || exit 1
        mv -fT "$tmp" "$cached" || exit 1
        trap - EXIT
    fi
    printf '%s\n' "$cached"
)

choose() {
    local name=$1 bundled=$2 probe=$3 result
    if [[ $DEPS_MODE != bundled ]] && result=$("$probe") && [[ -n $result ]]; then
        origin[$name]=system
        detail[$name]=$result
    elif [[ $DEPS_MODE == system ]]; then
        echo "system 模式缺少兼容的 $name，未下载替代品。请检查开发包、版本和 PATH。" >&2
        return 1
    else
        if [[ $DEPS_MODE == auto ]]; then echo "$name 缺失或未通过兼容性检查，改用自带版本。" >&2; fi
        origin[$name]=bundled
        detail[$name]=$bundled
    fi
}

report() {
    local name
    echo "mode=$DEPS_MODE"
    for name in node npm pm2 lua luac lzma sqlite event; do
        if [[ -n ${origin[$name]:-} ]]; then
            printf '%s=%s %s\n' "$name" "${origin[$name]}" "${detail[$name]}"
        fi
    done
}

probe_node() {
    local node npm version versions
    node=$(type -P node) && npm=$(type -P npm) || return 1
    version=$("$node" -v 2>/dev/null) || return 1
    [[ $version =~ ^v(22|24)\.[0-9]+\.[0-9]+$ ]] || return 1
    versions=$("$npm" --versions --json 2>/dev/null) || return 1
    "$node" -e '
        const versions=JSON.parse(process.argv[1]);
        if (versions.node !== process.versions.node || !(parseInt(versions.npm, 10) >= 9)) process.exit(1);
    ' "$versions" 2>/dev/null || return 1
    echo "$version $(realpath -e "$node")"
}

probe_library() (
    local name=$1 tmp version library
    tmp=$(mktemp -d) || exit 1
    trap 'rm -rf -- "$tmp"' EXIT
    shift
    g++ -std=c++14 -x c++ - -o "$tmp/test" "$@" -pthread -ldl 2>"$tmp/compiler.log" || {
        if [[ $DEPS_MODE == system ]]; then cat "$tmp/compiler.log" >&2; fi
        exit 1
    }
    version=$("$tmp/test") || exit 1
    library=$(g++ -print-file-name="lib$name.so") || exit 1
    if [[ ! -e $library ]]; then library=$(g++ -print-file-name="lib$name.a"); fi
    printf '%s %s\n' "$version" "$(realpath -e "$library")"
)

probe_lua() {
    probe_library lua5.4-c++ -llua5.4-c++ <<'CPP'
#include <cstdio>
#include <lua5.4/lua.h>
#include <lua5.4/lauxlib.h>
static_assert(LUA_VERSION_NUM == 504, "Lua 5.4 C++ required");
int main() {
    lua_State* L = luaL_newstate();
    if (!L || lua_version(L) != 504) return 1;
    lua_close(L);
    puts(LUA_RELEASE);
}
CPP
}

probe_lzma() {
    probe_library lzma -llzma "-DNEED_EXT=$NEED_LZMA_EXT" < "$(dirname "${BASH_SOURCE[0]}")/lzma-probe.cpp"
}

probe_sqlite() {
    probe_library sqlite3 -lsqlite3 <<'CPP'
#include <cstdio>
#include <sqlite3.h>
int main() {
    sqlite3* db = nullptr;
    if (sqlite3_open(":memory:", &db) != SQLITE_OK) return 1;
    puts(sqlite3_libversion());
    return sqlite3_close(db);
}
CPP
}

probe_event() {
    probe_library event -levent_pthreads -levent <<'CPP'
#include <cstdio>
#include <event2/event.h>
#include <event2/thread.h>
int main() {
    if (evthread_use_pthreads()) return 1;
    event_base* base = event_base_new();
    if (!base) return 1;
    event_base_free(base);
    puts(event_get_version());
}
CPP
}

plan_dependencies() {
    local cmake_version
    cmake_version=$(cmake --version | head -n1)
    if ! [[ $cmake_version =~ ^cmake\ version\ ([0-9]+)\.([0-9]+) ]] ||
       (( BASH_REMATCH[1] < 3 || (BASH_REMATCH[1] == 3 && BASH_REMATCH[2] < 20) )); then
        echo "需要 CMake 3.20 或更高版本，当前为 $cmake_version" >&2
        return 1
    fi
    choose node v24.24.0 probe_node
    origin[npm]=${origin[node]}
    if [[ ${origin[node]} == system ]]; then
        detail[npm]="$(npm -v) $(realpath -e "$(type -P npm)")"
    else
        detail[npm]="随 Node 发行包"
    fi
    choose lua 5.4.8 probe_lua
    choose lzma 5.8.5 probe_lzma
    choose sqlite 3.55.0 probe_sqlite
    choose event 2.1.13 probe_event
}

# Both installation modes use a version-local Node executable (including nvm installs).
install_node() {
    local dest=$1 arch sum package version
    if [[ ${origin[node]} == system ]]; then
        mkdir -p "$dest/bin"
        cp -L "$(type -P node)" "$dest/bin/node"
        ln -s "$(realpath -e "$(type -P npm)")" "$dest/bin/npm"
    else
        case $(uname -m) in
            x86_64) arch=x64; sum=e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17 ;;
            aarch64) arch=arm64; sum=1d72b6c0f94bed300f455af7a57c373b1b899cf6768c51176b336a200db5de31 ;;
            *) echo '自带 Node 需要 Linux x86_64 或 aarch64' >&2; return 1 ;;
        esac
        version=${detail[node]%% *}
        package=$(archive "https://nodejs.org/dist/$version/node-$version-linux-$arch.tar.xz" "$sum")
        tar -xJf "$package" --strip-components=1 -C "$dest"
    fi
}

activate_node() {
    local dest=$1 version
    [[ -x $dest/bin/node && -x $dest/bin/npm ]] || { echo "Node 环境不完整：$dest" >&2; return 1; }
    export PATH="$dest/bin:$PATH"
    [[ $("$dest/bin/node" -v) == "${detail[node]%% *}" ]] || { echo "Node 版本不匹配：$dest" >&2; return 1; }
    version=$("$dest/bin/npm" -v)
    if [[ ${origin[node]} == bundled ]]; then detail[node]="$("$dest/bin/node" -v) $dest/bin/node"; fi
    origin[npm]=${origin[node]}
    detail[npm]="$version $(realpath -e "$dest/bin/npm")"
}

# Extract only the selected sources. Each build gets its own writable copy.
unpack_library() (
    local name=$1 dest=$2 url sum file
    case $name in
        lua) url=https://www.lua.org/ftp/lua-5.4.8.tar.gz
            sum=4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae ;;
        lzma) url=https://github.com/tukaani-project/xz/releases/download/v5.8.5/xz-5.8.5.tar.gz
            sum=7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789 ;;
        event) url=https://github.com/libevent/libevent/releases/download/release-2.1.13-stable/libevent-2.1.13-stable.tar.gz
            sum=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c ;;
        sqlite) url=https://www.sqlite.org/2026/sqlite-amalgamation-3550000.zip
            sum=c3408626159420e3096ff78825648787eb92e3e1250ecbae1ea096cfeb1fd782 ;;
        *) exit 1 ;;
    esac
    file=$(archive "$url" "$sum")
    if [[ $name == sqlite ]]; then
        python3 -m zipfile -e "$file" "$(dirname "$dest")"
        local folder=${url##*/}
        mv "$(dirname "$dest")/${folder%.zip}" "$dest"
    else
        mkdir "$dest"
        tar -xzf "$file" --strip-components=1 -C "$dest"
    fi
)

# Preserve the actual system libraries selected by the linker across restarts.
# Only application dependencies are copied. glibc and the compiler runtime stay on the host.
linked_libraries() {
    awk '$1 ~ /^lib(lua|lzma|sqlite3|event)/ && $2 == "=>" {
        name=$1; sub(/^.*=> /, ""); sub(/ \(0x[0-9a-f]+\)$/, ""); print name, $0
    }'
}

snapshot_libraries() {
    local bin=$1 dir libs name path check dep
    dir=$(dirname "$bin")/.libs
    libs=$(ldd "$bin")
    if grep -q 'not found' <<< "$libs"; then echo "$libs" >&2; return 1; fi
    while read -r name path; do
        [[ -n $name ]] || continue
        case $name in
            liblua*) dep=lua ;;
            liblzma*) dep=lzma ;;
            libsqlite3*) dep=sqlite ;;
            libevent*) dep=event ;;
        esac
        if [[ ${origin[$dep]} != system ]]; then
            echo "自带 $dep 意外链接了系统库：$path" >&2; return 1
        fi
        mkdir -p "$dir"
        if [[ ! $path -ef $dir/$name ]]; then cp -L "$path" "$dir/$name"; fi
    done < <(linked_libraries <<< "$libs")
    check=$(ldd "$bin")
    while read -r name path; do
        if [[ ! $path -ef $dir/$name ]]; then
            echo "无法固定 $name 的运行路径：$path" >&2
            return 1
        fi
    done < <(linked_libraries <<< "$check")
}
