"""Tests for GET /health — the liveness/readiness probe.

These tests are what the Docker HEALTHCHECK, the EC2 smoke test and the
Kubernetes probes all depend on: a healthy process MUST answer 200 here.
"""

from __future__ import annotations

from fastapi.testclient import TestClient


def test_health_returns_200(client: TestClient) -> None:
    response = client.get("/health")
    assert response.status_code == 200


def test_health_body(client: TestClient) -> None:
    assert client.get("/health").json() == {"status": "healthy"}


def test_health_is_fast(client: TestClient) -> None:
    """Probe must not hang or do heavy work — orchestrators time out on it.

    Measures wall-clock time instead of relying on the deprecated
    ``timeout`` kwarg; 1s budget is generous (Kubernetes default probe
    timeout is 1s). The real thing this guards against is someone
    adding a DB call to /health.
    """
    import time

    started = time.perf_counter()
    response = client.get("/health")
    elapsed = time.perf_counter() - started
    assert response.status_code == 200
    assert elapsed < 1.0