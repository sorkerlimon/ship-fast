# Observability stack (Step 5.1)

Six pinned images in `docker-compose.monitoring.yml`:

| Service | Image pin | Role |
|---|---|---|
| Prometheus | `prom/prometheus:v2.55.1` | Metrics; retention **15d** / 5GB |
| Loki | `grafana/loki:3.3.2` | Logs; retention **168h** (compactor) |
| Grafana Alloy | `grafana/alloy:v1.5.1` | Docker SD → all container logs → Loki |
| Node Exporter | `prom/node-exporter:v1.8.2` | Host CPU/mem/disk/net |
| cAdvisor | `gcr.io/cadvisor/cadvisor:v0.49.1` | Per-container CPU/mem |
| Grafana | `grafana/grafana:11.4.0` | UI (only host-published port **3000**) |

## Run

```bash
# 1) App (creates external network `ship-fast`)
docker compose up -d --build

# 2) Monitoring (joins that network to scrape ship-fast:8080/metrics)
cp monitoring/.env.example .env   # set GRAFANA_ADMIN_PASSWORD
docker compose -f docker-compose.yml -f docker-compose.monitoring.yml up -d
```

Or monitoring alone after the app network exists:

```bash
docker compose -f docker-compose.monitoring.yml --env-file monitoring/.env.example up -d
```

Grafana: http://localhost:3000 (credentials from env — default admin/admin from example only).

## Alloy log labels (cardinality)

Kept as labels: `container`, `service`, `compose_project`, and for the app **`level`** parsed from JSON.

Not promoted to labels: message text, HTTP path, latency, request IDs — high cardinality; remain in the log line.

## Hygiene & security (PDF item 5)

| Requirement | How we meet it |
|---|---|
| Grafana admin from env/secret | `GF_SECURITY_ADMIN_USER` / `GF_SECURITY_ADMIN_PASSWORD` ← `.env` (`GRAFANA_ADMIN_*`); never hardcoded in dashboards |
| Only Grafana exposed | Compose publishes **only** `3000:3000`; Prometheus/Loki/Alloy/Node/cAdvisor/Alertmanager have no host ports |
| Pin image versions | Every service uses an explicit tag (no `:latest`) — table above |
| Document mounts/privileges | See table below |

## Host mounts / privileges

| Component | Mounts / privileges | Why |
|---|---|---|
| **Node Exporter** | RO `/proc`→`/host/proc`, `/sys`→`/host/sys`, `/`→`/rootfs`; `pid: host` | Reads kernel counters for CPU/mem/disk/net of the Docker host/VM |
| **cAdvisor** | `privileged: true`; `/dev/kmsg`; RO `/`, `/sys`, `/var/run`, `/var/lib/docker`, `docker.sock` | Needs cgroup + Docker/containerd metadata to expose per-container CPU/mem vs limits |
| **Alloy** | RO `docker.sock` | Docker service discovery + stream container logs to Loki |

**Docker Desktop note:** cAdvisor often cannot resolve Compose `name=` / limit labels with the containerd image store. The Containers dashboard therefore scrapes **`docker-exporter`** (`monitoring/docker-exporter`, image `ship-fast-docker-exporter:1.0.0`) which reads names + `HostConfig.Memory` over `docker.sock` so limit % panels stay populated.

## Alerting (Step 5.4)

Prometheus rules: `monitoring/prometheus/alerts.yml`  
Alertmanager (Slack): `monitoring/alertmanager/alertmanager.yml.tmpl`  
Pinned image: `prom/alertmanager:v0.27.0`

| Alert | Expr (summary) | Threshold | `for` | Why |
|---|---|---|---|---|
| `ShipFastDown` | `up{job="ship-fast"} == 0` | down | **1m** | Missed scrape ≠ outage; 1m ≈ 4 scrapes |
| `ShipFastHighErrorRate` | errors/requests | **> 5%** | **5m** | Ignore rare 5xx; catch bad deploys |
| `HostDiskUsageHigh` | root FS used | **> 80%** | **10m** | Classic ops threshold; disk fills slowly |
| `ContainerMemoryNearLimit` | working_set/limit | **> 90%** | **5m** | Warn before OOMKill on 256Mi limit |

Slack webhook is **not** in git. Set `SLACK_WEBHOOK_URL` in repo-root `.env` (see `.env.example`).

```bash
# After stack is up — synthetic Slack test via Alertmanager API
docker run --rm --network ship-fast-monitoring -v "$PWD/docs/evidence/am-test-alert.json:/alert.json:ro" \
  curlimages/curl:8.12.1 sh -c \
  "curl -sS -X POST -H 'Content-Type: application/json' --data-binary @/alert.json \
   http://alertmanager:9093/api/v2/alerts"
```

## Grafana provisioning (Step 5.3)

File-provisioned (no UI clicking required):

| Path | Purpose |
|---|---|
| `grafana/provisioning/datasources/datasources.yml` | Prometheus + Loki |
| `grafana/provisioning/dashboards/dashboards.yml` | Load JSON from `/var/lib/grafana/dashboards` |
| `grafana/dashboards/app.json` | Request rate, error rate, p50/p95/p99 + **Loki logs** beside metrics |
| `grafana/dashboards/host.json` | Node Exporter CPU / memory / disk / network |
| `grafana/dashboards/containers.json` | cAdvisor CPU/mem vs limits |

Folder in UI: **ship-fast**.

## Smoke checks

```bash
docker compose -f docker-compose.monitoring.yml ps
docker exec ship-fast-prometheus wget -qO- http://127.0.0.1:9090/-/ready
docker exec ship-fast-prometheus wget -qO- 'http://127.0.0.1:9090/api/v1/targets' | head
docker exec ship-fast-loki wget -qO- http://127.0.0.1:3100/ready
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3000/login

# After recreate with provisioning mounts:
curl -s -u admin:$GRAFANA_ADMIN_PASSWORD \
  http://127.0.0.1:3000/api/search?query=ship-fast | head
```
