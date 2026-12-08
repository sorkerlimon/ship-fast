#!/usr/bin/env bash
# Smoke-test GET /health.
# Used by local checks and (later) the deploy workflow after an EC2 rollout.
# Exit 0 on healthy, 1 on failure — suitable for CI gates.
set -euo pipefail

HOST="${1:-http://127.0.0.1:8080}"
TIMEOUT_SEC="${TIMEOUT_SEC:-5}"
URL="${HOST%/}/health"

if ! command -v curl >/dev/null 2>&1; then
  echo "error: curl is required" >&2
  exit 1
fi

http_code="$(
  curl --silent --show-error --fail \
    --max-time "${TIMEOUT_SEC}" \
    --output /tmp/ship-fast-health.json \
    --write-out "%{http_code}" \
    "${URL}"
)"

if [[ "${http_code}" != "200" ]]; then
  echo "error: ${URL} returned HTTP ${http_code}" >&2
  exit 1
fi

if ! grep -q '"status"[[:space:]]*:[[:space:]]*"healthy"' /tmp/ship-fast-health.json; then
  echo "error: unexpected /health body:" >&2
  cat /tmp/ship-fast-health.json >&2
  exit 1
fi

echo "OK ${URL} -> $(cat /tmp/ship-fast-health.json)"
