#!/usr/bin/env bash
set -euo pipefail
umask 077
if [ ! -s /app/config/config.json ]; then
    temp=$(mktemp /app/config/.config.XXXXXXXX)
    trap 'rm -f "$temp"' EXIT
    PORT_4082=4082 python3 /opt/408/config/generate-config.py --template /opt/408/config/config.json.example --out "$temp" --force
    mv "$temp" /app/config/config.json
    trap - EXIT
fi
exec node ygopro-server.js
