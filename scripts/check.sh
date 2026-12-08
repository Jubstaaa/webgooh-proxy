#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."

readonly CADDY_IMAGE=caddy@sha256:4851e54a46b206517c574821bb5cc67f170d2156041e9fbc4c9193b45e84a75b

fixtures=$(mktemp -d)
trap 'rm -rf "$fixtures"' EXIT
mkdir -p "$fixtures/log"

echo "::group::caddy fmt"
docker run --rm -v "$PWD:/work:ro" -w /work "$CADDY_IMAGE" caddy fmt --diff Caddyfile
echo "::endgroup::"

echo "::group::caddy validate"
docker run --rm \
    -v "$PWD/Caddyfile:/etc/caddy/Caddyfile:ro" \
    -v "$fixtures/log:/var/log/caddy" \
    "$CADDY_IMAGE" caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
echo "::endgroup::"

echo "::group::edge policy"
scripts/adapt.sh Caddyfile >"$fixtures/adapt.json"
scripts/policy.sh "$fixtures/adapt.json" smoke/baseline.txt
echo "::endgroup::"
