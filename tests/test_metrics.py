"""Tests for GET /metrics — Prometheus exposition and instrumentation.

Verifies the three collectors the assessment requires (request count,
error count, latency histogram) and that the middleware actually feeds
them on every request.
"""

from __future__ import annotations

from fastapi.testclient import TestClient
from prometheus_client import REGISTRY


def _counter_value(name: str, labels: dict[str, str] | None = None) -> float:
    """Read a counter's current value; None (unset) counts as 0."""
    value = REGISTRY.get_sample_value(name, labels)
    return value if value is not None else 0.0


def test_metrics_content_type_is_prometheus(client: TestClient) -> None:
    response = client.get("/metrics")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/plain")


def test_metrics_exposes_required_collectors(client: TestClient) -> None:
    body = client.get("/metrics").text
    for metric in (
        "app_requests_total",
        "app_errors_total",
        "app_request_duration_seconds",
        "app_requests_in_progress",
    ):
        assert f"# HELP {metric}" in body
        assert f"# TYPE {metric}" in body


def test_request_count_increments_per_request(client: TestClient) -> None:
    labels = {"method": "GET", "path": "/", "status": "200"}
    before = _counter_value("app_requests_total", labels)
    client.get("/")
    client.get("/")
    after = _counter_value("app_requests_total", labels)
    assert after - before == 2.0


def test_latency_histogram_records_request(client: TestClient) -> None:
    labels = {"method": "GET", "path": "/health"}
    before = _counter_value("app_request_duration_seconds_count", labels)
    client.get("/health")
    after = _counter_value("app_request_duration_seconds_count", labels)
    assert after - before == 1.0


def test_error_count_tracks_5xx(client: TestClient) -> None:
    """A route that raises must land in app_errors_total, not silently vanish."""
    from app.main import app
    from fastapi.testclient import TestClient as TC

    @app.get("/__boom__")
    async def _boom() -> dict[str, str]:
        raise RuntimeError("deliberate test failure")

    labels = {"method": "GET", "path": "/__boom__"}
    before = _counter_value("app_errors_total", labels)
    # raise_server_exceptions=False -> we observe the 500 like a real client.
    with TC(app, raise_server_exceptions=False) as failing_client:
        response = failing_client.get("/__boom__")
    assert response.status_code == 500
    assert _counter_value("app_errors_total", labels) - before == 1.0


def test_path_label_is_route_template_not_raw_url(client: TestClient) -> None:
    """Label cardinality guard: query strings must NOT appear in the path label."""
    client.get("/?anything=1&other=2")
    body = client.get("/metrics").text
    assert 'path="/?anything=1&other=2"' not in body
    assert 'path="/"' in body