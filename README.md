# ship-fast

End-to-end DevOps project: a small web service taken from source code to a production-ready, observable, and securely deployed state.

**Stack:** FastAPI · Docker · GitHub Actions CI/CD · Terraform (AWS) · Kubernetes · Prometheus · Grafana · Loki · Grafana Alloy

> 🚧 Work in progress — scaffolding in progress. Full documentation coming as each step lands.

## CI (Pull Requests)

Every PR to `main` runs `.github/workflows/ci-pr.yml`:

1. **Ruff** lint
2. **pytest** + coverage (fails below 85%)
3. **hadolint** on the Dockerfile
4. **shellcheck** on `scripts/`
5. **Docker build + Trivy v0.77.0** — pipeline **fails on CRITICAL** vulnerabilities

`.trivyignore` documents two distroless/Debian base CVEs with **no fixed package**
(`CVE-2023-45853` zlib `will_not_fix`, `CVE-2025-7458` sqlite). They are ignored
with rationale; any other CRITICAL still fails the PR.

```bash
# Local equivalents
ruff check app tests
pytest tests/ --cov=app
docker run --rm -i hadolint/hadolint:latest < Dockerfile
shellcheck scripts/*.sh
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.77.0 image --severity CRITICAL --exit-code 1 ship-fast:local
```

## Application image (Step 1.3)

| Property | Value |
|---|---|
| Final image | `gcr.io/distroless/python3-debian12:nonroot` (digest-pinned) |
| Build | Multi-stage (`python:3.11-slim-bookworm` builder → distroless runtime) |
| User | non-root (`UID 65532`) |
| **Image size** | **106 MB** (`ship-fast:0.1.0`, measured 2026-12-09 via `docker images`) |
| Healthcheck | `GET /health` via exec-form Python (no shell in distroless) |

### Build & run locally

**Recommended (Compose — Step 1.4):**

```bash
docker compose up --build -d
curl http://localhost:8080/
curl http://localhost:8080/health
curl http://localhost:8080/metrics
docker compose ps          # should show (healthy)
docker compose down
```

Compose settings: port `8080`, `restart: unless-stopped`, healthcheck on `/health`, limits **0.50 CPU / 256 MB**.

**Or raw Docker:**

```bash
docker build -t ship-fast:0.1.0 .
docker run --rm -p 8080:8080 ship-fast:0.1.0
```

### Graceful shutdown (SIGTERM)

`docker stop` sends SIGTERM. Expected log order (verified):

1. `signal received — draining connections before exit` (`signal: SIGTERM`)
2. uvicorn `Shutting down`
3. `application stopped — graceful shutdown complete`
4. container exit code `0`

## CI/CD — push to `main` (Step 2.2)

`.github/workflows/ci-deploy.yml` runs on every push to `main`:

1. **Multi-arch build** `linux/amd64` + `linux/arm64` (buildx + GHA cache)
2. **Tags** (never `latest` alone):
   - `ghcr.io/<owner>/ship-fast:sha-<7-char-sha>`
   - `ghcr.io/<owner>/ship-fast:<APP_VERSION>` (semver, default `0.1.0`)
3. **Push to GHCR** with `GITHUB_TOKEN` (`packages: write`)
4. **SSH deploy** to EC2 → `scripts/remote-deploy.sh`
5. **Smoke** `GET /health` (on-box + from the runner)
6. **Auto-rollback** to the previous image tag if smoke fails

### CI/CD secrets & variables

Configure under **Settings → Secrets and variables → Actions**.

| Name | Type | Required | Purpose |
|---|---|---|---|
| `EC2_SSH_KEY` | **Secret** | for deploy | Private SSH key (OpenSSH PEM) for the EC2 instance |
| `EC2_HOST` | **Variable** | for deploy | Public IPv4 / DNS of the EC2 host |
| `EC2_USER` | **Variable** | for deploy | SSH user — set to **`ubuntu`** (this project’s AMI) |
| `APP_PORT` | Variable | no (default `8080` in script) | Host port mapped to the container |
| `APP_VERSION` | Variable | no (default `0.1.0`) | Semver image tag |

If `EC2_HOST` is empty, the workflow still **builds and pushes** to GHCR, then skips deploy (with a clear log line).

No registry username/password secrets — GHCR auth uses `GITHUB_TOKEN`.

### One-time EC2 bootstrap

On the instance (Amazon Linux 2023 example):

```bash
sudo dnf update -y
sudo dnf install -y docker
sudo systemctl enable --now docker
sudo usermod -aG docker ec2-user
# log out/in, then:
docker version
curl --version
```

Security group: inbound **8080/tcp** (app + external smoke). Prefer restricting **22** to your IP (or switch to SSM later).

### Manual deploy test

```bash
export IMAGE_REF=ghcr.io/sorkerlimon/ship-fast:sha-<sha>
export GHCR_USER=sorkerlimon
export GHCR_TOKEN=<github_pat_or_actions_token>
sudo -E ./scripts/remote-deploy.sh
curl http://<EC2_HOST>:8080/health
```

## Infrastructure as Code — Terraform (Step 3)

Provisions Ubuntu EC2 (default VPC), security group (22 + 8080), IAM instance
profile (CloudWatch Logs + ECR pull + SSM), CloudWatch log group (30d retention),
and user-data that installs Docker and runs the GHCR image with the **awslogs** driver.

### Prerequisites

1. Install **AWS CLI v2** and **Terraform >= 1.5**
2. `aws configure` (or env credentials) for your Free Tier account / region `ap-southeast-1`
3. An EC2 **key pair** already created in that region
4. Make the GHCR package **public** (or change `app_image` / add a pull token) so user-data can `docker pull`

### 1) Bootstrap remote state (once)

```bash
cd terraform/bootstrap
# edit state_bucket_name to something globally unique
terraform init
terraform apply -var="aws_region=ap-southeast-1" -var="state_bucket_name=ship-fast-tfstate-<YOUR_UNIQUE_SUFFIX>"
```

Copy the printed `backend_hcl_example` into `terraform/backend.hcl` (gitignored).

### 2) Plan / apply (staging)

```bash
cd terraform
cp envs/staging.tfvars.example envs/staging.tfvars
# set key_name = "your-aws-key-pair-name"
terraform init -backend-config=backend.hcl
terraform plan  -var-file=envs/staging.tfvars -out=tfplan
terraform apply tfplan
```

Production uses the same code with `envs/production.tfvars` and a different state key
(`ship-fast/production/terraform.tfstate` in `backend.hcl`).

### 3) Destroy after testing

```bash
terraform destroy -var-file=envs/staging.tfvars
```

Save `plan` / `apply` / `destroy` logs or screenshots as assessment evidence.

## Observability (Step 5)

Pinned images: Prometheus, Loki, Grafana Alloy, Node Exporter, cAdvisor, Grafana, Alertmanager.
Only **Grafana :3000** is published; everything else stays on the internal `ship-fast-monitoring` network.
Grafana admin user/password come from `GRAFANA_ADMIN_*` in `.env` (see `monitoring/.env.example`).

```bash
docker compose up -d --build
cp monitoring/.env.example .env   # set GRAFANA_ADMIN_PASSWORD (+ SLACK_WEBHOOK_URL for alerts)
docker compose -f docker-compose.monitoring.yml --env-file .env up -d
# Grafana → http://localhost:3000
```

Full details (retention, Alloy labels, mounts/privileges, alerts): **`monitoring/README.md`**.

### Dashboard screenshots (Step 5.5 / PDF item 6)

| Dashboard | Screenshot |
|---|---|
| Application (rate, errors, p50/p95/p99 + Loki logs) | ![Application](docs/evidence/grafana/dashboard-application.png) |
| Host (Node Exporter CPU/mem/disk/net) | ![Host](docs/evidence/grafana/dashboard-host.png) |
| Containers (cAdvisor CPU/mem vs limits) | ![Containers](docs/evidence/grafana/dashboard-containers.png) |

> Container panels use **docker-exporter** (Docker stats API via `docker.sock`) so Compose **names** and **HostConfig limits** (e.g. `ship-fast` 256Mi) stay visible on Docker Desktop. cAdvisor remains in the stack for cgroup metrics.

### Error-spike walkthrough

**Question:** An error spike appears on the Application dashboard. How do you find the cause?

1. **Confirm on Application dashboard** — note the time range where **Error rate** rises and whether **Latency p95/p99** rose with it (slow dependency vs instant 5xx).
2. **Read Loki beside the metrics** — same dashboard, **App logs** / **ERROR-level only** panels (`{container="ship-fast", level="ERROR"}`). Look for matching timestamps, path, status, and message from structured JSON.
3. **Check Host dashboard** — if CPU/memory/disk spiked at the same time, the cause may be resource pressure (noisy neighbor / disk full), not only app logic.
4. **Check Containers dashboard** — see whether `ship-fast` (or cri-containerd fallback series) hit CPU/memory limits around the spike (OOM risk / throttling).
5. **Alerts** — `ShipFastHighErrorRate` (and Slack via Alertmanager) should fire if the ratio stays >5% for 5m; use that as the incident clock.
6. **Narrow the change** — correlate with deploy time (CI image tag / `kubectl`/`docker` events) and roll back if the spike started with a new revision.

## Kubernetes (Step 4)

Manifests live in `k8s/` (kustomize). Local demos use **kind** cluster `ship-fast`.

```bash
kind create cluster --name ship-fast
kubectl apply -k k8s/
# optional Secret (never commit real values — see k8s/secret.example.yaml)
kubectl -n ship-fast create secret generic ship-fast-secrets \
  --from-literal=DEMO_TOKEN=kind-demo-only --dry-run=client -o yaml | kubectl apply -f -
kubectl -n ship-fast rollout status deploy/ship-fast
kubectl -n ship-fast port-forward svc/ship-fast 8080:8080
# → curl http://127.0.0.1:8080/health
```

Details, rolling-update / rollback commands and captured output: **`k8s/README.md`**.
Evidence logs: `docs/evidence/k8s-rollout-undo-demo.txt`.

### EKS production notes

| Topic | Approach for this app on EKS |
|---|---|
| **Ingress** | Keep the ClusterIP `Service`. Put **AWS Load Balancer Controller** (ALB) or nginx Ingress in front; TLS via ACM on the ALB. kind keeps using port-forward only. |
| **Secrets** | Do not bake secrets into git. Use **External Secrets Operator** or **Secrets Store CSI** reading **AWS Secrets Manager / SSM**, with an IRSA role on the app ServiceAccount. `k8s/secret.example.yaml` documents the local kubectl create path. |
| **Node autoscaling** | Use **EKS Managed Node Groups** or **Karpenter**. Set meaningful CPU/memory requests (already in the Deployment) so the scheduler and Cluster Autoscaler / Karpenter can scale out under HPA pressure. |
| **IRSA** | Create an IAM role trusted by the EKS OIDC provider; annotate the app ServiceAccount (`eks.amazonaws.com/role-arn=...`). Grant least privilege (e.g. `secretsmanager:GetSecretValue`, CloudWatch if needed). Prefer IRSA over node-instance roles for app credentials. |
| **HPA** | Requires metrics-server (EKS add-on). `hpa.yaml` targets 70% CPU, min 2 / max 6. |
