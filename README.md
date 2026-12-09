# ship-fast

End-to-end DevOps take-home: FastAPI service → distroless image → Compose → GitHub Actions → GHCR → EC2 (Terraform) → kind Kubernetes → observability → host health script.

**Stack:** FastAPI · Docker · GitHub Actions · GHCR · Terraform (AWS) · Kubernetes (kind) · Prometheus · Grafana · Loki · Grafana Alloy · Alertmanager

**Application image size:** **106 MB** (`ship-fast:0.1.0`, measured 2026-12-09 via `docker images`).

---

## Prerequisites

| Tool | Notes |
|---|---|
| Docker Desktop / Engine + Compose v2 | Local app + monitoring |
| Python 3.11+ | Optional for local pytest/ruff |
| Git | Feature branches per step |
| AWS CLI v2 + Terraform ≥ 1.5 | Step 3 (EC2) |
| kind + kubectl | Step 4 |
| shellcheck / hadolint | Optional local CI mirrors |

Clone and stay on a feature branch when changing a step:

```bash
git clone https://github.com/sorkerlimon/ship-fast.git
cd ship-fast
```

---

## Quick start (local)

### 1) App only

```bash
docker compose up --build -d
curl http://localhost:8080/
curl http://localhost:8080/health
curl http://localhost:8080/metrics
docker compose ps    # (healthy)
```

Compose: port **8080**, `restart: unless-stopped`, limits **0.50 CPU / 256 MB**.

### 2) App + observability (Grafana)

```bash
docker compose up -d --build
cp monitoring/.env.example .env
# set GRAFANA_ADMIN_PASSWORD (and optional SLACK_WEBHOOK_URL)
docker compose -f docker-compose.monitoring.yml --env-file .env up -d
```

- Grafana: http://localhost:3000 (credentials from `GRAFANA_ADMIN_*` in `.env`)
- Only Grafana is published to the host; Prometheus/Loki/Alloy/exporters stay on the internal network

Details: [`monitoring/README.md`](monitoring/README.md).

### 3) Tests (local)

```bash
python -m venv .venv && source .venv/bin/activate   # Windows: .venv\Scripts\activate
pip install -e ".[dev]"
ruff check app tests
pytest tests/ --cov=app
```

Coverage gate is **85%** (also enforced in PR CI).

### 4) Health script (Linux)

```bash
./scripts/system_health.sh --help
./scripts/system_health.sh --disk 80 --cpu 90 --mem 85
./scripts/system_health.sh --json
```

Schedule every 5 minutes via `scripts/cron/` or `scripts/systemd/`. See [Linux health script](#linux-health-script-step-6).

### 5) Terraform (staging EC2)

See [Infrastructure as Code](#infrastructure-as-code--terraform-step-3). Evidence: `docs/evidence/terraform-staging-*.txt`.

### 6) Kubernetes (kind)

```bash
kind create cluster --name ship-fast
kubectl apply -k k8s/
kubectl -n ship-fast port-forward svc/ship-fast 8080:8080
```

Details: [`k8s/README.md`](k8s/README.md).

---

## Architecture

### Commit → CI → Registry → EC2

```mermaid
flowchart LR
  Dev[Developer] -->|PR| PRCI[ci-pr.yml<br/>ruff pytest hadolint shellcheck Trivy]
  PRCI -->|merge| Main[main]
  Main --> Deploy[ci-deploy.yml]
  Deploy -->|buildx amd64+arm64| GHCR[GHCR<br/>sha-… + semver]
  Deploy -->|SSH + remote-deploy.sh| EC2[EC2 Docker<br/>:8080]
  Deploy -->|smoke fail| RB[rollback previous tag]
```

### Kubernetes (kind → production notes)

```mermaid
flowchart TB
  Img[GHCR image] --> Dep[Deployment replicas≥2<br/>probes limits HPA]
  Dep --> Svc[ClusterIP :8080]
  Svc --> PF[kind: port-forward]
  Svc -.->|EKS| ALB[ALB / Ingress + ACM]
  Sec[Secret / ESO + IRSA] -.-> Dep
  CM[ConfigMap] --> Dep
```

### Observability flow

```mermaid
flowchart LR
  App[ship-fast :8080/metrics] --> Prom[Prometheus]
  Node[Node Exporter] --> Prom
  Cad[cAdvisor / docker-exporter] --> Prom
  Alloy[Grafana Alloy<br/>Docker SD logs] --> Loki[Loki]
  Prom --> Graf[Grafana :3000]
  Loki --> Graf
  Prom --> AM[Alertmanager]
  AM -->|webhook| Slack[Slack]
```

---

## Design decisions

| Topic | Choice | Why |
|---|---|---|
| **Distroless vs Alpine** | `gcr.io/distroless/python3-debian12:nonroot` (digest-pinned) | No shell/package manager in the runtime → smaller attack surface; non-root UID `65532`; Alpine would need a shell-based HEALTHCHECK and more moving parts. Multi-stage build keeps the final image at **106 MB**. |
| **EC2 vs ECS vs EKS** | Terraform **EC2 + Docker** for the graded deploy path; **kind** for K8s demos | EC2 matches the SSH deploy + smoke/rollback story with minimal AWS surface. ECS would hide the deploy script; EKS is the right long-term target (documented under K8s) but costs more and is heavier for a take-home. |
| **Image tagging** | Always `sha-<7>` **and** semver; never `latest` alone | Immutable deploys, easy rollback to a previous SHA, reproducible evidence in GHCR. |
| **Secrets** | GitHub Actions secrets/vars; Grafana/`SLACK_WEBHOOK_URL` in `.env` (gitignored); K8s `secret.example.yaml` + create-at-runtime | Nothing sensitive in git. Instance role for CloudWatch; IRSA called out for EKS. |
| **Loki labels** | Labels: `container`, `service`, `compose_project`, app **`level`** only | Message/path/request-id stay in the line to avoid high-cardinality index blowups. |

---

## Deployment & rollback strategy

**CI path (push to `main`):**

1. Multi-arch build → push `ghcr.io/<owner>/ship-fast:sha-<sha>` and `:<APP_VERSION>`
2. SSH to EC2 → `scripts/remote-deploy.sh` pulls the new tag, swaps the container, smokes `GET /health`
3. On smoke failure → redeploy the **previous** image tag and fail the job

**Manual:**

```bash
export IMAGE_REF=ghcr.io/sorkerlimon/ship-fast:sha-<sha>
export GHCR_USER=sorkerlimon
export GHCR_TOKEN=<token>
sudo -E ./scripts/remote-deploy.sh
```

**Kubernetes:**

- RollingUpdate with `maxUnavailable: 0` / `maxSurge: 1` (zero-downtime demo in `k8s/README.md`)
- Rollback: `kubectl -n ship-fast rollout undo deploy/ship-fast` (evidence: `docs/evidence/k8s-rollout-undo-demo.txt`)

**Terraform:** `plan` → `apply` → verify `/health` → `destroy` after assessment (state in S3 + DynamoDB lock).

---

## Security considerations

| Area | Practice |
|---|---|
| **Secrets** | Actions secrets for SSH key; Grafana/Slack in `.env`; no plaintext K8s secrets in repo |
| **Image scanning** | Trivy in PR CI — **fails on CRITICAL**; `.trivyignore` only for documented distroless base CVEs with no fixed package |
| **Runtime** | Distroless, non-root, read-only root FS in K8s + `/tmp` emptyDir; Compose resource limits |
| **IAM** | EC2 instance profile scoped for CloudWatch Logs (+ pull/SSM as configured); prefer IRSA over node roles on EKS |
| **Network** | App SG opens **8080** (assessment); restrict **22** to your IP when possible; monitoring stack exposes only Grafana **3000** |
| **Supply chain** | Digest-pinned base image; pinned monitoring image tags; GHCR via `GITHUB_TOKEN` (no long-lived registry password) |

---

## Monthly AWS cost estimate (ap-southeast-1)

Rough **always-on staging** footprint used for this project (USD, approximate; Free Tier can zero some lines for 12 months):

| Resource | Assumption | Est. / month |
|---|---|---|
| EC2 `t3.micro` | 730 h on-demand | ~$7–10 |
| EBS gp3 ~8–20 GiB | Root volume | ~$1–2 |
| CloudWatch Logs | 30d retention, low volume | ~$0–2 |
| S3 + DynamoDB | TF state bucket + lock table | ~$0–1 |
| Data transfer | Low demo traffic | ~$0–2 |
| **Total (no Free Tier)** | | **~$10–17** |
| **With Free Tier** | t3.micro / 30 GB EBS eligible | **often ~$0–5** |

EKS + ALB + managed nodes would jump to tens of dollars/month — intentionally out of scope for the live graded path.

---

## Bonus extras

| Bonus | Location |
|---|---|
| Helm chart (`values-staging` / `values-production`) | [`helm/ship-fast/`](helm/ship-fast/) |
| Health script Slack/Discord webhook | `HEALTH_WEBHOOK_URL` / `--webhook` on `scripts/system_health.sh` |
| Cosign keyless sign + Syft SPDX SBOM | `.github/workflows/ci-deploy.yml` (after GHCR push) |
| Ansible harden + health timer | [`ansible/`](ansible/) |
| kube-prometheus-stack values | [`monitoring/k8s/`](monitoring/k8s/) |
| OpenTelemetry Collector + Tempo | `docker-compose.tracing.yml` + [`monitoring/otel/`](monitoring/otel/) |

## What I would improve with more time

- Wire deploy to **SSM Session Manager** (no inbound SSH) and tighten SGs to least privilege by default
- Verify Cosign signatures on the EC2 host before `docker run`
- Instrument the FastAPI app with OTLP exporters (stack is ready via `docker-compose.tracing.yml`)
- Replace public-subnet demo SG with private subnet + ALB / bastion pattern
- Promote kube-prometheus-stack from values/docs to a full kind demo with dashboards

---

## AI-tools usage note

Cursor (agent-assisted editing, terminal, and docs) was used to scaffold and iterate on app/Docker/CI/Terraform/K8s/monitoring/health-script work. All designs, thresholds, and evidence were reviewed and validated by running the real tools locally (Compose, kind, Terraform apply/destroy, Grafana, shellcheck).

**Before every merge:** manually re-check the change end-to-end (relevant smoke curls, tests, compose/kind/terraform as applicable) in addition to waiting for PR CI to go green — do not merge on CI alone.

---

## CI (pull requests)

Every PR to `main` runs `.github/workflows/ci-pr.yml`:

1. **Ruff** lint  
2. **pytest** + coverage (fails below 85%)  
3. **hadolint** on the Dockerfile  
4. **shellcheck** on `scripts/`  
5. **Docker build + Trivy v0.77.0** — fails on **CRITICAL**

`.trivyignore` documents two distroless/Debian base CVEs with **no fixed package** (`CVE-2023-45853` zlib, `CVE-2025-7458` sqlite). Any other CRITICAL still fails the PR.

```bash
ruff check app tests
pytest tests/ --cov=app
docker run --rm -i hadolint/hadolint:latest < Dockerfile
shellcheck scripts/*.sh
```

---

## Application image (Step 1.3)

| Property | Value |
|---|---|
| Final image | `gcr.io/distroless/python3-debian12:nonroot` (digest-pinned) |
| Build | Multi-stage (`python:3.11-slim-bookworm` → distroless) |
| User | non-root (`UID 65532`) |
| **Image size** | **106 MB** |
| Healthcheck | `GET /health` via exec-form Python (no shell) |

**Graceful shutdown:** `docker stop` → SIGTERM → drain log → uvicorn shutdown → exit `0`.

---

## CI/CD — push to `main` (Step 2.2)

`.github/workflows/ci-deploy.yml`:

1. Multi-arch build `linux/amd64` + `linux/arm64`  
2. Tags: `sha-<7>` + semver (never `latest` alone)  
3. Push to GHCR with `GITHUB_TOKEN`  
4. SSH deploy → `scripts/remote-deploy.sh`  
5. Smoke `/health` (on-box + runner)  
6. Auto-rollback on smoke failure  

### Secrets & variables

| Name | Type | Required | Purpose |
|---|---|---|---|
| `EC2_SSH_KEY` | Secret | for deploy | OpenSSH PEM for the instance |
| `EC2_HOST` | Variable | for deploy | Public IPv4 / DNS |
| `EC2_USER` | Variable | for deploy | `ubuntu` for this AMI |
| `APP_PORT` | Variable | no | default `8080` |
| `APP_VERSION` | Variable | no | default `0.1.0` |

If `EC2_HOST` is empty, the workflow still builds/pushes and skips deploy.

### One-time EC2 bootstrap (manual host)

```bash
sudo apt-get update && sudo apt-get install -y docker.io
sudo systemctl enable --now docker
sudo usermod -aG docker ubuntu
```

(Terraform user-data installs Docker automatically on apply.)

---

## Infrastructure as Code — Terraform (Step 3)

Provisions Ubuntu EC2 (default VPC), SG (22 + 8080), IAM instance profile (CloudWatch Logs + pull/SSM), CloudWatch log group (30d), and user-data that runs the GHCR image with the **awslogs** driver.

### Prerequisites

1. AWS CLI v2 + Terraform ≥ 1.5  
2. Credentials for region `ap-southeast-1`  
3. Existing EC2 **key pair**  
4. GHCR image pullable from the instance (public package or pull token)

### Bootstrap remote state (once)

```bash
cd terraform/bootstrap
terraform init
terraform apply -var="aws_region=ap-southeast-1" -var="state_bucket_name=ship-fast-tfstate-<UNIQUE>"
```

Copy printed `backend_hcl_example` into `terraform/backend.hcl` (gitignored).

### Plan / apply / destroy (staging)

```bash
cd terraform
cp envs/staging.tfvars.example envs/staging.tfvars
# set key_name
terraform init -backend-config=backend.hcl
terraform plan  -var-file=envs/staging.tfvars -out=tfplan
terraform apply tfplan
terraform destroy -var-file=envs/staging.tfvars
```

Evidence: `docs/evidence/terraform-staging-plan.txt`, `…-apply.txt`, `…-destroy.txt`.

---

## Observability (Step 5)

Pinned Prometheus, Loki, Alloy, Node Exporter, cAdvisor, Grafana, Alertmanager. Only **Grafana :3000** published. Admin credentials from env. Retention: Prometheus **15d**, Loki **168h**.

Dashboard screenshots:

| Dashboard | Evidence |
|---|---|
| Application (rate, errors, latency + Loki) | ![Application](docs/evidence/grafana/dashboard-application.png) |
| Host (Node Exporter) | ![Host](docs/evidence/grafana/dashboard-host.png) |
| Containers (limits via docker-exporter) | ![Containers](docs/evidence/grafana/dashboard-containers.png) |

### Error-spike walkthrough

1. Confirm **Error rate** / latency on the Application dashboard for the spike window.  
2. Read Loki panels beside the metrics (`level="ERROR"`).  
3. Check Host dashboard for CPU/mem/disk pressure.  
4. Check Containers dashboard for limit saturation / OOM risk.  
5. Correlate with `ShipFastHighErrorRate` / Slack and the deploy tag/time.  
6. Roll back the bad revision if the spike tracks a release.

Full alert table and Alloy label choices: [`monitoring/README.md`](monitoring/README.md).

---

## Linux health script (Step 6)

`scripts/system_health.sh` collects CPU, memory, disk (all mounts), load average, and top-5 processes by RSS; appends to `health_log.txt` (1 MiB rotation); supports `--json`, `--disk` / `--cpu` / `--mem`, `--help`.

| Exit | Meaning |
|---|---|
| 0 | Healthy |
| 1 | Warning threshold exceeded (`[WARNING]`) |
| 2 | Critical ceiling (`[CRITICAL]`: disk≥95, cpu≥98, mem≥95) |

Defaults: disk **80%**, CPU **90%**, mem **85%**. Cron/systemd every 5 minutes under `scripts/cron/` and `scripts/systemd/`. `shellcheck` clean; keep `*.sh` as LF (`.gitattributes`).

Optional Slack/Discord notify on warning/critical: set `HEALTH_WEBHOOK_URL` (or `SLACK_WEBHOOK_URL`) or pass `--webhook URL` — URL stays in env, never in git.

---

## Kubernetes (Step 4)

```bash
kind create cluster --name ship-fast
kubectl apply -k k8s/
kubectl -n ship-fast create secret generic ship-fast-secrets \
  --from-literal=DEMO_TOKEN=kind-demo-only --dry-run=client -o yaml | kubectl apply -f -
kubectl -n ship-fast rollout status deploy/ship-fast
kubectl -n ship-fast port-forward svc/ship-fast 8080:8080
```

Rolling update / `rollout undo` demos: [`k8s/README.md`](k8s/README.md), `docs/evidence/k8s-rollout-undo-demo.txt`.

### EKS production notes

| Topic | Approach |
|---|---|
| **Ingress** | ClusterIP + AWS LB Controller (ALB) / nginx; TLS via ACM |
| **Secrets** | External Secrets / CSI → Secrets Manager or SSM; IRSA on the ServiceAccount |
| **Node autoscaling** | Managed node groups or Karpenter; meaningful requests already set |
| **IRSA** | OIDC-trusted role on the app SA; least privilege |
| **HPA** | metrics-server; 70% CPU, min 2 / max 6 |
