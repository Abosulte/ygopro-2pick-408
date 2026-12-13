#!/usr/bin/env bash
# 为 RES_408 打包已有运行目录里的两份基础资源。脚本和 strings.conf 依然按锁版本安装。
# bash pack-base-408.sh /opt/408/ygopro /tmp/base-408.tar.gz
set -euo pipefail

RES=${1:-/root/ygopro}
OUT=${2:-/root/base-408.tar.gz}
for file in cards.cdb lflist.conf; do
    [ -s "$RES/$file" ] || { echo "缺少 $RES/$file" >&2; exit 1; }
done
tar czf "$OUT" --transform='s/^cards\.cdb$/408.cdb/' -C "$RES" cards.cdb lflist.conf
echo "基础资源已打包到 $OUT"
