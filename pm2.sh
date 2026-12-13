#!/usr/bin/env bash
set -euo pipefail
umask 077
PACK=${PACK_4082:-$(cd "$(dirname "$0")" && pwd)}
source "$PACK/scripts/instance.sh"
if (( $# == 0 )); then set -- status "$NAME"; fi
exec pm2 "$@"
