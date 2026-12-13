#!/usr/bin/env bash
# Sourced by deploy.sh. The Node/PM2 directory must outlive the stage -> live rename.
NODE_VERSION=24.22.3
case $(uname -sm) in
    'Linux x86_64') NODE_ARCH=x64; NODE_SUM=4f2b175a6d53a5c617a80dba2676238a0688cef28c6da4eba35c7d844e66fcfb ;;
    'Linux aarch64') NODE_ARCH=arm64; NODE_SUM=6e51a2ada00f0011cc266f65d98922b403d7ad88f809ca2aa615a5fe1ce6e86c ;;
    *) echo '自带环境需要 Linux x86_64 或 aarch64。' >&2; exit 1 ;;
esac

fetch_archive() {
    curl -fsSL --retry 4 --retry-delay 3 -o "$2" "$1"
    printf '%s  %s\n' "$3" "$2" | sha256sum -c -
}

install_node() (
    local dest=$1 tmp
    tmp=$(mktemp -d "$dest.tmp.XXXXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    fetch_archive "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$NODE_ARCH.tar.xz" \
        "$tmp/node.tar.xz" "$NODE_SUM"
    tar -xJf "$tmp/node.tar.xz" --strip-components=1 -C "$tmp"
    rm "$tmp/node.tar.xz"
    export PATH="$tmp/bin:$PATH"
    [[ $("$tmp/bin/node" -v) == "v$NODE_VERSION" ]]
    if [[ ${BUILD_ONLY:-0} != 1 ]]; then
        mkdir "$tmp/pm2"
        cp "$PACK/native/package.json" "$PACK/native/package-lock.json" "$tmp/pm2/"
        (cd "$tmp/pm2" && "$tmp/bin/npm" ci --omit=dev --ignore-scripts --no-audit --no-fund)
        ln -s ../pm2/node_modules/pm2/bin/pm2 "$tmp/bin/pm2"
        test -x "$tmp/bin/pm2"
    fi
    mv -T "$tmp" "$dest"
    trap - EXIT
)

prepare_node() {
    local key
    if [[ ${BUILD_ONLY:-0} == 1 ]]; then
        RUNTIME="$BASE/.runtime"
        install_node "$RUNTIME"
    else
        key=$(cat "$PACK/native/package.json" "$PACK/native/package-lock.json" | sha256sum)
        RUNTIME="$BASE.runtime/node-$NODE_VERSION-$NODE_ARCH-${key:0:16}"
        mkdir -p "$BASE.runtime"
        (
            flock 7
            if [[ ! -d $RUNTIME ]]; then install_node "$RUNTIME"; fi
        ) 7>"$BASE.runtime/install.lock"
        test -x "$RUNTIME/bin/pm2"
    fi
    test -x "$RUNTIME/bin/npm"
    [[ $("$RUNTIME/bin/node" -v) == "v$NODE_VERSION" ]]
    export PATH="$RUNTIME/bin:$PATH"
    echo "Node 运行目录：$RUNTIME"
}

# Use the server branch's own static-library projects, including its C++ Lua ABI.
prepare_engine() (
    cd "$BASE/src"
    fetch_archive https://www.lua.org/ftp/lua-5.4.8.tar.gz lua.tgz \
        4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae
    fetch_archive https://github.com/tukaani-project/xz/releases/download/v5.8.5/xz-5.8.5.tar.gz xz.tgz \
        7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789
    fetch_archive https://github.com/libevent/libevent/releases/download/release-2.1.13-stable/libevent-2.1.13-stable.tar.gz event.tgz \
        f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c
    fetch_archive https://www.sqlite.org/2026/sqlite-amalgamation-3530300.zip sqlite.zip \
        646421e12aac110282ef8cc68f1a62d4bb15fc7b8f09da0b53e29ee690500431
    mkdir lua lzma event
    tar -xzf lua.tgz --strip-components=1 -C lua
    tar -xzf xz.tgz --strip-components=1 -C lzma
    tar -xzf event.tgz --strip-components=1 -C event
    python3 -m zipfile -e sqlite.zip .
    mv sqlite-amalgamation-3530300 sqlite3
    rm lua.tgz xz.tgz event.tgz sqlite.zip
    (
        cd event
        chmod +x configure build-aux/*
        ./configure --disable-openssl --enable-static=yes --enable-shared=no
        sed -f make-event-config.sed config.h > include/event2/event-config.h
    )
    for dep in lua lzma event sqlite3; do
        cp "premake/$dep/premake5.lua" "$dep/"
    done
    # The standalone parser is for deploy.sh and future offline rule updates.
    make -C lua/src -j"${JOBS:-2}" luac
    install -Dm755 lua/src/luac "$BASE/.tools/luac5.4"
)
