#!/usr/bin/env bash
set -euo pipefail
server=$(docker compose ps -q draft)
proxy=test-408-stream-$$
trap 'docker logs "$proxy" 2>/dev/null || true; docker rm -f "$proxy" >/dev/null 2>&1 || true' EXIT
docker run -d --name "$proxy" --network "container:$server" \
    -v "$PWD/scripts/nginx-proxy-test.conf:/etc/nginx/nginx.conf:ro" nginx:stable-alpine
ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$server")
for attempt in {1..20}; do
    if (echo >"/dev/tcp/$ip/14083") 2>/dev/null; then
        python3 scripts/test-stream-proxy.py "$ip"
        exit
    fi
    sleep 1
done
echo 'nginx stream did not start' >&2
exit 1
