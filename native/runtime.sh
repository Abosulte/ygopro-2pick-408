#!/usr/bin/env bash
# Keep the selected interpreter and process manager outside the replaceable instance.
probe_luac() {
    local bin version
    bin=$(type -P luac5.4 || type -P luac) || return 1
    version=$("$bin" -v 2>&1) || return 1
    [[ $version == 'Lua 5.4.'* ]] || return 1
    "$bin" -p - <<< 'local value <const> = 1' || return 1
    version=${version#Lua }
    echo "${version%% *} $(realpath -e "$bin")"
}

probe_pm2() {
    local cli version
    cli=$(type -P pm2) || return 1
    cli=$(realpath -e "$cli") || return 1
    version=$(node -e '
        const path = require("node:path");
        const file = path.resolve(path.dirname(process.argv[1]), "../package.json");
        const pkg = require(file);
        if (pkg.name !== "pm2" || !/^6\./.test(pkg.version)) process.exit(1);
        console.log(pkg.version);
    ' "$cli" 2>/dev/null) || return 1
    "$cli" ping >/dev/null 2>&1 || return 1
    echo "$version $cli"
}

install_runtime() (
    local tmp
    tmp=$(mktemp -d "$RUNTIME.tmp.XXXXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    mkdir "$tmp/bin"
    ln -s "$node_dir/bin/node" "$tmp/bin/node"
    ln -s "$node_dir/bin/npm" "$tmp/bin/npm"
    if [[ ${origin[pm2]} == system ]]; then
        ln -s "${detail[pm2]#* }" "$tmp/bin/pm2"
    else
        mkdir "$tmp/pm2"
        cp "$PACK/native/package.json" "$PACK/native/package-lock.json" "$tmp/pm2/"
        (cd "$tmp/pm2" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund --prefer-offline)
        ln -s ../pm2/node_modules/pm2/bin/pm2 "$tmp/bin/pm2"
    fi
    test -x "$tmp/bin/pm2"
    mv -T "$tmp" "$RUNTIME"
    trap - EXIT
)

prepare_runtime() {
    local key node_dir
    if [[ ${BUILD_ONLY:-0} == 1 ]]; then
        mkdir "$BASE/.runtime"
        install_node "$BASE/.runtime"
        activate_node "$BASE/.runtime"
        return
    fi
    mkdir -p "$BASE.runtime"
    key=$( { echo "${origin[node]} ${detail[node]} $(uname -m)"
        if [[ ${origin[node]} == system ]]; then sha256sum "$(type -P node)" "$(type -P npm)"; fi
    } | sha256sum)
    node_dir="$BASE.runtime/node-${key:0:24}"
    (
        flock 7
        if [[ ! -d $node_dir ]]; then
            tmp=$(mktemp -d "$node_dir.tmp.XXXXXXXX")
            trap 'rm -rf -- "$tmp"' EXIT
            install_node "$tmp"
            mv -T "$tmp" "$node_dir"
            trap - EXIT
        fi
    ) 7>"$BASE.runtime/install.lock"
    activate_node "$node_dir"

    local pm2_version
    pm2_version=$(node -p 'require(process.argv[1]).dependencies.pm2' "$PACK/native/package.json")
    choose pm2 "$pm2_version" probe_pm2
    key=$( { echo "$node_dir ${origin[pm2]} ${detail[pm2]}"
        cat "$PACK/native/package.json" "$PACK/native/package-lock.json"
    } | sha256sum)
    RUNTIME="$BASE.runtime/tools-${key:0:24}"
    (
        flock 7
        if [[ ! -d $RUNTIME ]]; then install_runtime; fi
    ) 7>"$BASE.runtime/install.lock"
    test -x "$RUNTIME/bin/pm2" && test -x "$RUNTIME/bin/node" ||
        { echo "运行环境不完整：$RUNTIME" >&2; return 1; }
    export PATH="$RUNTIME/bin:$PATH"
    detail[pm2]="${detail[pm2]%% *} $(realpath -e "$RUNTIME/bin/pm2")"
    echo "实例工具目录：$RUNTIME"
}

install_luac() {
    local src=$1
    if [[ ${origin[luac]} == system ]]; then
        install -Dm755 "${detail[luac]#* }" "$BASE/.tools/luac5.4"
    else
        if [[ ! -d $src ]]; then unpack_library lua "$src"; fi
        make -C "$src/src" -j"${JOBS:-2}" luac
        install -Dm755 "$src/src/luac" "$BASE/.tools/luac5.4"
    fi
}
