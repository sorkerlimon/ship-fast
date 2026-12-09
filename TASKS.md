# ship-fast — Master Task Tracker

Assessment deadline: 72 hours from task receipt. Check items off as they complete.
Legend: `[ ]` todo · `[x]` done · `[~]` in progress · `[-]` skipped/N/A

---

## Step 0 — Project Setup
- [x] Create GitHub repo (`ship-fast`) — done (commit 5cd79f2)
- [x] `.gitignore` covering PDF, Python, Terraform, secrets, logs — done (commit 5cd79f2)
- [x] Create `TASKS.md` tracker (this file) — done (commit 1cc2ecb, branch `docs/task-tracker`)
- [x] Create folder structure: `app/`, `tests/`, `k8s/`, `terraform/`, `monitoring/`, `scripts/`, `.github/workflows/`
- [x] Feature-branch + PR workflow convention established (`docs/task-tracker` branch pushed; PR pending merge)
- [x] Install tools: Docker, Terraform, kubectl, kind, Trivy, hadolint, shellcheck — AWS CLI + Terraform installed; rest used in CI / Step 4+
- [x] Create AWS S3 bucket (Terraform state) + DynamoDB table (state locking) — `ship-fast-tfstate-633749086276` + `ship-fast-tf-locks`
- [x] Configure GHCR as image registry (uses `GITHUB_TOKEN`, no extra secrets)

## Step 1 — Application & Containerization
### 1.1 Web service (FastAPI) — PDF items 1 & 2
- [x] `GET /` returns `{"message": "Hello from DevOps Task!", "status": "running", "version": "<app version>"}` — verified
- [x] `GET /health` liveness/readiness check — verified
- [x] `GET /metrics` Prometheus format: request count, error count, latency histogram — verified (app_requests_total, app_errors_total, app_request_duration_seconds, in-progress gauge)
- [x] Config from env vars: `PORT`, `LOG_LEVEL`, `ENVIRONMENT` — verified with PORT=9090/ENVIRONMENT=staging
- [x] Structured JSON logs to stdout — verified (one JSON object per line, request logs carry method/path/status/duration_ms)
- [x] Graceful shutdown on SIGTERM — verified in Docker: `docker stop` → log order `signal received (SIGTERM)` → uvicorn drain → `graceful shutdown complete`, exit code 0
### 1.2 Tests — PDF item 3
- [x] Unit tests for all 3 endpoints (pytest) — 23 tests, all passing
- [x] Coverage configured (target ≥ 85%) — 99.1% actual; 85% gate enforced in `pyproject.toml` (CI fails below it)
### 1.3 Dockerfile — PDF item 4
- [x] Multi-stage build — builder `python:3.11-slim-bookworm` → runtime distroless
- [x] Minimal final image (distroless preferred; Alpine acceptable) — `gcr.io/distroless/python3-debian12:nonroot`, **106 MB**
- [x] Base image pinned to specific version/digest — both stages digest-pinned (resolved 2026-12-09)
- [x] Non-root user — `USER 65532:65532` (verified `os.getuid()==65532` at runtime)
- [x] HEALTHCHECK instruction — exec-form Python probe of `/health` (no shell); container reports `healthy`
- [x] OCI labels — title, description, version, revision, created, source, url, licenses, vendor
- [x] `.dockerignore` — excludes .git, tests, secrets, docs, terraform/k8s/monitoring
- [x] Record final image size (for README) — **106 MB** documented in README.md
### 1.4 docker-compose.yml — PDF item 5
- [x] App on port 8080 — `0.0.0.0:8080->8080/tcp`
- [x] Health check defined — exec-form Python `/health`; status `healthy`
- [x] Restart policy — `unless-stopped` (verified via inspect)
- [x] Resource limits (memory + CPU) — 256M + 0.50 CPU (verified Memory=268435456, NanoCpus=500000000)
- [x] Verify: `docker compose up` → all endpoints respond — `/`, `/health`, `/metrics` OK

## Step 2 — CI/CD (GitHub Actions)
### 2.1 PR workflow (`.github/workflows/ci-pr.yml`)
- [x] Code linting — ruff (`ruff check app tests`) in CI
- [x] Unit tests + coverage report — pytest-cov + XML artifact; `fail_under=85`
- [x] hadolint (Dockerfile) — `hadolint-action@v3.5.0`, failure-threshold=warning
- [x] shellcheck (shell scripts) — `scripts/smoke-health.sh` + action-shellcheck
- [x] Docker image build + Trivy scan — buildx load + `trivy-action@0.28.0`
- [x] Pipeline FAILS on CRITICAL vulnerabilities — `severity: CRITICAL`, `exit-code: "1"`
### 2.2 Main workflow (`.github/workflows/ci-deploy.yml`)
- [x] Multi-arch build: linux/amd64 + linux/arm64 — buildx `platforms`
- [x] Layer caching (buildx cache / GHA cache) — `cache-from/to: type=gha`
- [x] Tags: git commit SHA + semver (not latest alone) — `:sha-<sha>` + `:<APP_VERSION>`
- [x] Push to GHCR (OIDC/GITHUB_TOKEN, no hardcoded secrets) — `GITHUB_TOKEN` + `packages: write`
- [x] Deploy to EC2 via SSM (or SSH) — SSH + `scripts/remote-deploy.sh`
- [x] Smoke test against `/health` — on-box + runner → `EC2_HOST:8080`
- [x] Auto-rollback to previous image tag on failure — state file `/var/lib/ship-fast/current_image`
- [x] Document required secrets & variables in README
- [x] Save evidence: successful workflow run log/screenshot — CI (Deploy) #1 on `main` green: GHCR push + EC2 SSH deploy + smoke (2026-12-09)

## Step 3 — Infrastructure as Code (Terraform)
- [x] S3 remote backend + DynamoDB locking — `terraform/bootstrap` + `backend "s3" {}` + `backend.hcl.example`
- [x] Variables for staging AND production (tfvars per env) — `envs/*.tfvars.example`
- [x] EC2 instance in VPC (default VPC acceptable) — `aws_instance.app` + default VPC data sources
- [x] Security group: only required ports (SSH + app port) — 22 + 8080 only
- [x] IAM instance profile: minimum permissions (ECR pull / CloudWatch Logs write), no static keys — + SSM core
- [x] user-data/bootstrap: install Docker, run app container — `templates/user-data.sh.tpl`
- [x] Container logs → CloudWatch Logs with retention period (e.g. 30d) — awslogs driver + log group
- [x] Evidence: clean `terraform plan` output (screenshot/log) — `docs/evidence/terraform-staging-plan.txt` (7 to add)
- [x] Evidence: successful `terraform apply` (screenshot/log) — apply + replace; health `{"status":"healthy"}` on `http://13.250.53.136:8080/health`; `docs/evidence/terraform-staging-apply.txt`
- [x] `terraform destroy` after testing — Destroy complete! Resources: 7 destroyed
- [x] Documented proof of destroy — `docs/evidence/terraform-staging-destroy.txt`

## Step 4 — Kubernetes (kind cluster)
### 4.1 Manifests (`k8s/`)
- [x] Deployment: 2+ replicas, RollingUpdate strategy — `replicas: 2`, `maxUnavailable: 0` / `maxSurge: 1`
- [x] Liveness + readiness probes → `/health` — HTTP probes on named port `http`
- [x] CPU/memory requests + limits — 50m/64Mi → 250m/128Mi
- [x] Service — ClusterIP `ship-fast:8080`
- [x] Ingress OR documented port-forward alternative — `k8s/README.md` port-forward (no Ingress required for kind)
- [x] ConfigMap for configuration — `configmap.yaml` (PORT, LOG_LEVEL, ENVIRONMENT, APP_VERSION)
- [x] Secret for sensitive values (no plaintext secrets; document approach) — `secret.example.yaml` + kubectl create; not in kustomize
- [x] securityContext: non-root + read-only root filesystem — UID 65532, `readOnlyRootFilesystem`, `/tmp` emptyDir
- [x] HorizontalPodAutoscaler on CPU — `hpa.yaml` 70% util, min 2 / max 6
### 4.2 Demos + docs
- [x] Zero-downtime rolling update demo → commands + output in README — `k8s/README.md` + `docs/evidence/k8s-rollout-undo-demo.txt` (available stayed 2)
- [x] `kubectl rollout undo` rollback demo → commands + output in README — captured undo + history revisions
- [x] EKS production notes: ingress controller, secrets mgmt, node autoscaling, IRSA — root `README.md` Kubernetes section

## Step 5 — Observability Stack
### 5.1 Stack (docker-compose.monitoring.yml)
- [x] Prometheus: scrapes app `/metrics`, Node Exporter, cAdvisor — all targets `up` on kind/Docker verify
- [x] Prometheus explicit retention period — `--storage.tsdb.retention.time=15d` (+ 5GB size)
- [x] Loki with explicit retention period — `retention_period: 168h` + compactor enabled
- [x] Grafana Alloy: Docker service discovery → collects all container logs → Loki — `monitoring/alloy/config.alloy`
- [x] Parse app JSON logs (level as label; keep cardinality low, explain choices) — `level` only; see alloy comments + `monitoring/README.md`
- [x] Node Exporter — `prom/node-exporter:v1.8.2`
- [x] cAdvisor — `gcr.io/cadvisor/cadvisor:v0.49.1`
- [x] Grafana: all 6 images pinned to specific versions — see `docker-compose.monitoring.yml` / `monitoring/README.md`
### 5.2 Hygiene & security
- [x] Grafana admin credentials from env vars/secret (not hardcoded) — `GRAFANA_ADMIN_*` / `monitoring/.env.example`
- [x] Only Grafana exposed to host; rest on internal Docker network — only `:3000` published
- [x] Document host mounts/privileges for cAdvisor + Node Exporter — `monitoring/README.md` + compose comments
### 5.3 Grafana provisioned as code
- [x] Data sources provisioned from files (Prometheus + Loki) — `monitoring/grafana/provisioning/datasources/datasources.yml`
- [x] Dashboard 1 — Application: request rate, error rate, p50/p95/p99 latency — `dashboards/app.json`
- [x] Dashboard 2 — Host: CPU, memory, disk, network (Node Exporter) — `dashboards/host.json`
- [x] Dashboard 3 — Containers: per-container CPU/mem vs configured limit (cAdvisor) — `dashboards/containers.json`
- [x] At least 1 dashboard: Loki logs panel next to related metrics — app dashboard logs + ERROR panel
- [x] All dashboards exported as JSON in repo — `monitoring/grafana/dashboards/*.json`
### 5.4 Alerting
- [x] Alert 1: app instance down — `ShipFastDown` (`up==0`, `for: 1m`)
- [x] Alert 2: high error rate — `ShipFastHighErrorRate` (>5%, `for: 5m`)
- [x] Alert 3: host disk usage > 80% — `HostDiskUsageHigh` (`for: 10m`)
- [x] Alert 4: container memory near limit — `ContainerMemoryNearLimit` (>90%, `for: 5m`)
- [x] Justify each threshold + `for:` duration — in `alerts.yml` annotations + `monitoring/README.md`
- [x] Slack routing via Alertmanager — `SLACK_WEBHOOK_URL` in `.env` (not committed); test WatchdogTest + direct webhook `ok`
### 5.5 Evidence (PDF item 6 — there is no separate 5.6 in this tracker)
- [x] Screenshot: Application dashboard — `docs/evidence/grafana/dashboard-application.png`
- [x] Screenshot: Host dashboard — `docs/evidence/grafana/dashboard-host.png`
- [x] Screenshot: Containers dashboard — `docs/evidence/grafana/dashboard-containers.png`
- [x] Error-spike walkthrough: "how to find the cause" narrative — root `README.md` Observability section

## Step 6 — Linux Health Script (`scripts/system_health.sh`)
- [x] Collect: CPU, memory, disk (all mounts), load average, top 5 procs by memory
- [x] Timestamped append to `health_log.txt`
- [x] `--json` output option
- [x] Configurable thresholds: `--disk 80 --cpu 90 --mem 85` (sensible defaults)
- [x] `[WARNING]` messages when threshold exceeded
- [x] Exit codes: 0 healthy, 1 warning, 2 critical
- [x] Basic log rotation
- [x] `set -euo pipefail`
- [x] shellcheck: zero warnings
- [x] `--help` option
- [x] Cron entry or systemd service+timer (every 5 min) — `scripts/cron/` + `scripts/systemd/`

## Step 7 — README.md (write as you go!)
- [x] Prerequisites + step-by-step local run (docker compose up, Grafana access)
- [x] Instructions: tests, health script, Terraform, Kubernetes
- [x] Architecture diagram: Commit → CI → Registry → EC2; K8s flow; observability flow
- [x] Design Decisions section (distroless vs Alpine, EC2 vs ECS vs EKS, tagging, secrets, Loki labels)
- [x] Deployment & Rollback Strategy section
- [x] Security Considerations section (secrets, image scanning, IAM, network)
- [x] Monthly AWS cost estimate
- [x] "What I would improve with more time"
- [x] AI-tools usage note
- [x] Image size stated (Step 1 requirement)

## Git Practices (graded throughout)
- [x] Atomic commits with clear messages — conventional `feat`/`fix`/`ci` per step
- [x] Feature branches per step — `feat/app`, `feat/ci-deploy`, `feat/step-3-terraform`, `feat/step-4-k8s`, `feat/step-5-monitoring`, `feat/step-6-health-script`
- [x] PRs with CI running green before merge — PR CI must be green; **also manually re-check** smoke/tests for the change before merge (do not merge on CI alone)
- [x] `latest` tag never sole tag — deploy tags `sha-<7>` + semver only

## Bonus (optional — only if time remains)
- [x] Alertmanager → Slack/Discord routing — Slack via `SLACK_WEBHOOK_URL` + Alertmanager receivers
- [x] Monitoring stack on K8s (kube-prometheus-stack Helm) — `monitoring/k8s/kube-prometheus-values.yaml` + README
- [x] OpenTelemetry tracing + Tempo — `docker-compose.tracing.yml` + `monitoring/otel/`
- [x] Helm chart (values-staging / values-production) — `helm/ship-fast/`
- [x] Health script → Slack/Discord webhook (env var URL) — `HEALTH_WEBHOOK_URL` / `--webhook`
- [x] Cosign image signing + SBOM in pipeline — Syft SPDX + keyless Cosign attest/sign on deploy workflow
- [x] Ansible: server hardening + deploy health script — `ansible/playbook.yml`

---

## Progress Log
| Date | Milestone |
|------|-----------|
| Dec 8 | Repo created, README + .gitignore pushed (5cd79f2) |
| Dec 8 | `TASKS.md` master tracker added on `docs/task-tracker` branch (1cc2ecb) |
| Dec 9 | Step 1.1 FastAPI service complete: /, /health, /metrics + env config + JSON logs + SIGTERM handler — smoke-tested live (`feat/app` branch) |
| Dec 9 | Step 1.2 tests complete: 23 pytest tests, 99.1% coverage, 85% CI gate in pyproject.toml (`feat/app` branch) |
| Dec 9 | Step 1.3 Dockerfile complete: multi-stage distroless, digest-pinned, non-root, HEALTHCHECK, OCI labels, .dockerignore; image **106 MB**; SIGTERM proven via `docker stop` |
| Dec 9 | Step 1.4 docker-compose.yml complete: port 8080, healthcheck, restart unless-stopped, CPU/mem limits; endpoints verified via `docker compose up` |
| Dec 9 | Step 2.1 PR CI workflow: ruff + pytest/coverage + hadolint + shellcheck + Trivy fail-on-CRITICAL |
| Dec 9 | Step 2.2 deploy workflow: multi-arch → GHCR (SHA+semver) → SSH deploy + smoke + rollback |
| Dec 9 | Step 2.2 verified live: CI (Deploy) on main succeeded (build+push GHCR, deploy EC2, smoke) |
| Dec 9 | Step 3 Terraform code scaffolded (bootstrap state, EC2/IAM/SG/CW, staging+production tfvars) — plan/apply pending local AWS CLI + Terraform install |
| Dec 9 | Step 3 apply: staging EC2 healthy after IMDS-wait user-data fix; destroy evidence saved (`docs/evidence/terraform-staging-*.txt`) — Step 3 complete |
| Dec 9 | Step 4.1 k8s manifests on `feat/step-4-k8s`: Deploy/Svc/CM/HPA + secret approach + port-forward docs; kind cluster `ship-fast` 2/2 Ready, `/health` OK |
| Dec 9 | Step 4.2 rolling update + rollout undo demos captured; EKS notes (Ingress/secrets/autoscaling/IRSA) in README — Step 4 complete |
| Dec 9 | Step 5.1 monitoring stack up (Prometheus/Loki/Alloy/Node/cAdvisor/Grafana pinned); targets up; 5.2 hygiene included in compose |
| Dec 9 | Step 5.3 Grafana file provisioning: Prometheus+Loki datasources; app/host/containers dashboards (app includes Loki logs) |
| Dec 9 | Step 5.4 alerts + Alertmanager→Slack: ShipFastDown fired after pause; WatchdogTest + webhook direct `ok` |
| Dec 9 | Step 5.5 evidence: Grafana dashboard screenshots + error-spike walkthrough in README (PDF item 6) |
| Dec 9 | Step 6: `scripts/system_health.sh` (metrics, thresholds, JSON, rotation, exit 0/1/2) + cron/systemd every 5m; shellcheck clean |
| Dec 9 | Step 7: README polished — prerequisites, architecture mermaid, design/security/cost/rollback, AI note, image size |
| Dec 9 | Bonus: Helm chart, health webhook, Cosign+SBOM, Ansible harden, kube-prometheus values, OTel/Tempo compose |
