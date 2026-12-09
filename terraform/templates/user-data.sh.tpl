#!/bin/bash
set -euo pipefail
exec > >(tee /var/log/ship-fast-userdata.log) 2>&1

export DEBIAN_FRONTEND=noninteractive

apt-get update -y
apt-get install -y docker.io curl amazon-cloudwatch-agent || apt-get install -y docker.io curl

systemctl enable --now docker

# Docker awslogs driver talks to CloudWatch using the instance profile.
docker pull "${app_image}" || true

docker rm -f ship-fast >/dev/null 2>&1 || true
docker run -d \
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
  "${app_image}"

echo "ship-fast user-data complete"
