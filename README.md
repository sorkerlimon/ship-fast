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
5. **Docker build + Trivy** — pipeline **fails on CRITICAL** vulnerabilities

```bash
# Local equivalents
ruff check app tests
pytest tests/ --cov=app
docker run --rm -i hadolint/hadolint:latest < Dockerfile
shellcheck scripts/*.sh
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
