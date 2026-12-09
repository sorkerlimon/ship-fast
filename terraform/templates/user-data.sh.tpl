#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/ship-fast-userdata.log) 2>&1

export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get install -y docker.io curl amazon-cloudwatch-agent || apt-get install -y docker.io curl

systemctl enable --now docker

imds_get() {
  local path="$1"
  local token
  token="$(curl -s -f -m 2 -X PUT "http://169.254.169.254/latest/api/token" \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" 2>/dev/null || true)"
  if [[ -z "$${token}" ]]; then
    return 1
  fi
  curl -s -f -m 2 -H "X-aws-ec2-metadata-token: $${token}" \
    "http://169.254.169.254/latest/meta-data/$${path}"
}

# Instance-profile credentials can lag right after boot; awslogs needs them.
echo "waiting for IMDS instance-profile credentials..."
for _ in $(seq 1 90); do
  ROLE="$(imds_get iam/security-credentials/ 2>/dev/null || true)"
  if [[ -n "$${ROLE}" ]]; then
    if imds_get "iam/security-credentials/$${ROLE}" >/dev/null 2>&1; then
      echo "IMDS credentials ready (role=$${ROLE})"
      break
    fi
  fi
  sleep 2
done

docker pull "${app_image}"

docker rm -f ship-fast >/dev/null 2>&1 || true

# Retry docker run: awslogs CreateLogStream can still race briefly after IMDS is up.
for attempt in 1 2 3 4 5; do
  if docker run -d \
    --name ship-fast \
    --restart unless-stopped \
    -p "${app_port}:8080" \
    -e PORT=8080 \
    -e LOG_LEVEL=INFO \
    -e ENVIRONMENT="${environment}" \
    -e APP_VERSION="${app_version}" \
    --log-driver=awslogs \
    --log-opt awslogs-region="${aws_region}" \
    --log-opt awslogs-group="${log_group}" \
    --log-opt awslogs-create-group=true \
    --log-opt tag="ship-fast" \
    "${app_image}"; then
    echo "ship-fast container started (attempt $${attempt})"
    break
  fi
  echo "docker run failed (attempt $${attempt}); retrying..."
  docker rm -f ship-fast >/dev/null 2>&1 || true
  sleep 5
done

docker ps --filter name=ship-fast --format '{{.ID}} {{.Status}}' | grep -q .
echo "ship-fast user-data complete"
