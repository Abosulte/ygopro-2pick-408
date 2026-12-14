#!/usr/bin/env bash
# Call after plan_dependencies. Each invocation uses a fresh build tree.
build_engine() (
    local root=$1 work=$2 source_dir=$3 dest=$4
    shift 4
    mkdir -p "$work" "$dest"
    options=("$@" '-DCMAKE_BUILD_RPATH=$ORIGIN/.libs'
        -DCMAKE_EXE_LINKER_FLAGS=-Wl,--disable-new-dtags)
    if [[ ${origin[lua]} == bundled ]]; then
        if [[ ! -d $work/lua-5.4.8 ]]; then unpack_library lua "$work/lua-5.4.8"; fi
        options+=(-DLUA="$work/lua-5.4.8")
    fi
    if [[ ${origin[lzma]} == bundled ]]; then
        unpack_library lzma "$work/xz"
        prefix="$work/lzma"
        (
            cd "$work/xz"
            ./configure --prefix="$prefix" --libdir="$prefix/lib" \
                --enable-static --disable-shared --disable-nls --disable-xz --disable-xzdec \
                --disable-lzmadec --disable-lzmainfo --disable-scripts --disable-doc
            make -C src/liblzma -j "${JOBS:-4}"
            make -C src/liblzma install
        )
        test -s "$prefix/lib/liblzma.a"
        options+=(-DLIBLZMA_LIBRARY="$prefix/lib/liblzma.a" -DLIBLZMA_INCLUDE_DIR="$prefix/include")
    fi
    if [[ ${origin[sqlite]} == bundled ]]; then
        unpack_library sqlite "$work/sqlite"
        (
            cd "$work/sqlite"
            gcc -O2 -c sqlite3.c
            ar rcs libsqlite3.a sqlite3.o
        )
        options+=(-DSQLite3_INCLUDE_DIR="$work/sqlite" -DSQLite3_LIBRARY="$work/sqlite/libsqlite3.a")
    fi
    if [[ ${origin[event]} == bundled ]]; then
        unpack_library event "$work/event"
        (
            cd "$work/event"
            chmod +x configure build-aux/*
            ./configure --disable-openssl --enable-static --disable-shared
            sed -f make-event-config.sed config.h > include/event2/event-config.h
            make -j "${JOBS:-4}" libevent.la libevent_pthreads.la
        )
        options+=(-DEVENT="$work/event/.libs/libevent.a" -DEVENT_THREADS="$work/event/.libs/libevent_pthreads.a"
            -DEVENT_INCLUDE="$work/event/include")
    fi
    cmake -S "$root" -B "$work/build" -DCMAKE_BUILD_TYPE=Release \
        -DYGOPRO="$source_dir" "${options[@]}"
    cmake --build "$work/build" --parallel "${JOBS:-4}"
    cp "$work/build/ygopro" "$dest/"
    snapshot_libraries "$dest/ygopro"
)
