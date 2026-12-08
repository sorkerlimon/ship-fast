#!/usr/bin/env bash
# Remote deploy helper — intended to run ON the EC2 host (via SSH from CI).
# Usage:
#   IMAGE_REF=ghcr.io/owner/ship-fast:sha-abc \
#   GHCR_USER=... GHCR_TOKEN=... \
#   ./scripts/remote-deploy.sh
#
# Behavior:
#   1. Remember the currently running image (for rollback)
#   2. docker login + pull IMAGE_REF
#   3. Recreate the ship-fast container
#   4. Smoke-test http://127.0.0.1:8080/health
#   5. On failure, redeploy the previous image and exit 1
set -euo pipefail

APP_NAME="ship-fast"
APP_PORT="${APP_PORT:-8080}"
STATE_DIR="/var/lib/${APP_NAME}"
STATE_FILE="${STATE_DIR}/current_image"
CONTAINER_NAME="${APP_NAME}"

if [[ -z "${IMAGE_REF:-}" ]]; then
  echo "error: IMAGE_REF is required" >&2
  exit 2
fi
if [[ -z "${GHCR_USER:-}" || -z "${GHCR_TOKEN:-}" ]]; then
  echo "error: GHCR_USER and GHCR_TOKEN are required to pull the image" >&2
  exit 2
fi

mkdir -p "${STATE_DIR}"

previous=""
if [[ -f "${STATE_FILE}" ]]; then
  previous="$(cat "${STATE_FILE}")"
elif docker inspect "${CONTAINER_NAME}" >/dev/null 2>&1; then
  previous="$(docker inspect --format '{{.Config.Image}}' "${CONTAINER_NAME}")"
fi

echo "Deploying ${IMAGE_REF}"
echo "Previous image: ${previous:-<none>}"

echo "${GHCR_TOKEN}" | docker login ghcr.io -u "${GHCR_USER}" --password-stdin
docker pull "${IMAGE_REF}"

run_container() {
  local image="$1"
  docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
  docker run -d \
    --name "${CONTAINER_NAME}" \
    --restart unless-stopped \
    -p "${APP_PORT}:8080" \
    -e PORT=8080 \
    -e LOG_LEVEL="${LOG_LEVEL:-INFO}" \
    -e ENVIRONMENT="${ENVIRONMENT:-production}" \
    -e APP_VERSION="${APP_VERSION:-unknown}" \
    "${image}"
}

smoke() {
  local url="http://127.0.0.1:${APP_PORT}/health"
  local body
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    body="$(curl --silent --show-error --fail --max-time 3 "${url}" || true)"
    if grep -q '"status"[[:space:]]*:[[:space:]]*"healthy"' <<<"${body}"; then
      echo "Smoke OK: ${url}"
      return 0
    fi
    sleep 2
  done
  echo "error: smoke test failed against ${url}" >&2
  return 1
}

run_container "${IMAGE_REF}"

if smoke; then
  echo "${IMAGE_REF}" > "${STATE_FILE}"
  echo "Deploy succeeded: ${IMAGE_REF}"
  exit 0
fi

echo "Smoke failed — rolling back" >&2
if [[ -z "${previous}" || "${previous}" == "${IMAGE_REF}" ]]; then
  echo "error: no previous image to roll back to" >&2
  exit 1
fi

run_container "${previous}"
if smoke; then
  echo "${previous}" > "${STATE_FILE}"
  echo "Rollback succeeded: ${previous}" >&2
  exit 1
fi

echo "error: rollback also failed health check" >&2
exit 1
