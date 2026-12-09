#!/usr/bin/env python3
"""Minimal Docker stats → Prometheus metrics (names + limits via Docker API).

Used when cAdvisor cannot resolve Compose name=/limit labels on Docker Desktop
with the containerd image store. Needs only docker.sock.
"""

from __future__ import annotations

import os
import time

import docker
from prometheus_client import Gauge, start_http_server

MEMORY_USAGE = Gauge(
    "docker_container_memory_usage_bytes",
    "Container memory usage from Docker stats API",
    ["name"],
)
MEMORY_LIMIT = Gauge(
    "docker_container_memory_limit_bytes",
    "Container memory limit from HostConfig (0 = unlimited)",
    ["name"],
)
MEMORY_PCT = Gauge(
    "docker_container_memory_usage_ratio",
    "Memory usage / limit when limit > 0",
    ["name"],
)
CPU_USAGE = Gauge(
    "docker_container_cpu_usage_ratio",
    "Approx CPU usage ratio from Docker stats (0–N cores)",
    ["name"],
)


def _cpu_ratio(stats: dict) -> float:
    cpu = stats.get("cpu_stats", {})
    precpu = stats.get("precpu_stats", {})
    cpu_delta = float(cpu.get("cpu_usage", {}).get("total_usage", 0)) - float(
        precpu.get("cpu_usage", {}).get("total_usage", 0)
    )
    system_delta = float(cpu.get("system_cpu_usage", 0)) - float(
        precpu.get("system_cpu_usage", 0)
    )
    online = float(cpu.get("online_cpus") or len(cpu.get("cpu_usage", {}).get("percpu_usage") or []) or 1)
    if system_delta > 0 and cpu_delta >= 0:
        return (cpu_delta / system_delta) * online
    return 0.0


def scrape(client: docker.DockerClient) -> None:
    seen: set[str] = set()
    for container in client.containers.list():
        name = container.name
        seen.add(name)
        stats = container.stats(stream=False)
        usage = float(stats.get("memory_stats", {}).get("usage") or 0)
        # Only HostConfig.Memory counts as a *configured* limit (Compose mem_limit).
        # Docker stats "limit" is often host RAM when unlimited — do not use for %.
        configured_limit = float(container.attrs.get("HostConfig", {}).get("Memory") or 0)

        MEMORY_USAGE.labels(name=name).set(usage)
        MEMORY_LIMIT.labels(name=name).set(configured_limit)
        if configured_limit > 0:
            MEMORY_PCT.labels(name=name).set(usage / configured_limit)
        CPU_USAGE.labels(name=name).set(_cpu_ratio(stats))


def main() -> None:
    port = int(os.environ.get("EXPORTER_PORT", "9487"))
    interval = float(os.environ.get("SCRAPE_INTERVAL", "15"))
    start_http_server(port)
    client = docker.from_env()
    while True:
        try:
            scrape(client)
        except Exception as exc:  # noqa: BLE001 — keep exporter alive
            print(f"scrape error: {exc}", flush=True)
        time.sleep(interval)


if __name__ == "__main__":
    main()
