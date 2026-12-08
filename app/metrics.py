"""Prometheus instrumentation (Step 1.1 requirement for ``GET /metrics``).

Exposes:
  - ``app_requests_total``            — Counter, labelled by method/path/status
  - ``app_errors_total``             — Counter of 5xx / unhandled failures
  - ``app_request_duration_seconds`` — Histogram with p50/p95/p99-friendly buckets
  - ``app_requests_in_progress``      — Gauge for concurrent requests

The HTTP exposition itself is served by mounting ``make_asgi_app()`` on
``/metrics`` in ``app.main`` (official prometheus_client ASGI integration,
correct Content-Type, no manual response handling).

Label choice: ``path`` is the *route template* (e.g. "/"), never a raw URL,
so label cardinality stays bounded — Loki log labels follow the same rule
in the observability step.
"""

from __future__ import annotations

import time

from prometheus_client import Counter, Gauge, Histogram

REQUEST_COUNT = Counter(
    "app_requests_total",
    "Total HTTP requests handled by the application.",
    ["method", "path", "status"],
)

ERROR_COUNT = Counter(
    "app_errors_total",
    "Total HTTP requests that resulted in a server error (5xx).",
    ["method", "path"],
)

REQUEST_LATENCY = Histogram(
    "app_request_duration_seconds",
    "HTTP request latency in seconds.",
    ["method", "path"],
    # Buckets chosen for an interactive web service: 5ms headroom,
    # 10s covers pathological requests without inflating series count.
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0),
)

REQUESTS_IN_PROGRESS = Gauge(
    "app_requests_in_progress",
    "Number of HTTP requests currently being served.",
    ["method", "path"],
)


def observe_request(method: str, path: str, status: int, started: float) -> None:
    """Record one completed request on all three collectors."""
    duration = time.perf_counter() - started
    REQUEST_COUNT.labels(method=method, path=path, status=str(status)).inc()
    REQUEST_LATENCY.labels(method=method, path=path).observe(duration)
    if status >= 500:
        ERROR_COUNT.labels(method=method, path=path).inc()