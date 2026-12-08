#!/usr/bin/env bash
set -Eeuo pipefail

readonly CADDY_IMAGE=caddy@sha256:4851e54a46b206517c574821bb5cc67f170d2156041e9fbc4c9193b45e84a75b

file=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
docker run --rm -v "$file:/etc/caddy/Caddyfile:ro" "$CADDY_IMAGE" \
    caddy adapt --config /etc/caddy/Caddyfile --adapter caddyfile
