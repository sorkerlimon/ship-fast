"""FastAPI application: routes, metrics middleware and graceful shutdown.

Endpoints (Step 1.1):
  - GET /         — service identity payload
  - GET /health   — liveness/readiness probe
  - GET /metrics  — Prometheus scrape target

Shutdown (Step 1.2):
  - uvicorn stops accepting connections on SIGTERM/SIGINT, then runs the
    lifespan shutdown block below — in-flight requests finish, open
    resources are released, and a final structured log line is emitted.
"""

from __future__ import annotations

import time
from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest

from app import version
from app.config import settings
from app.logger import logger
from app.metrics import REQUESTS_IN_PROGRESS, observe_request


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    """Startup/shutdown hooks — runs after uvicorn binds, before it exits."""
    logger.info(
        "application starting",
        extra={
            "version": version.__version__,
            "environment": settings.environment,
            "port": settings.port,
        },
    )
    yield
    # Reached only after uvicorn received SIGTERM/SIGINT, drained the
    # connection pool and finished every in-flight request.
    logger.info("application stopped — graceful shutdown complete")


app = FastAPI(
    title="ship-fast",
    description="DevOps take-home web service",
    version=version.__version__,
    lifespan=lifespan,
)


@app.middleware("http")
async def metrics_middleware(request: Request, call_next: Callable) -> Response:
    """Time every request and feed the /metrics collectors.

    Uses the matched route template (``request.scope["route"].path``)
    as the ``path`` label so the label set stays bounded even if query
    strings or dynamic segments appear later.
    """
    route_path = _route_template(request)
    REQUESTS_IN_PROGRESS.labels(method=request.method, path=route_path).inc()
    started = time.perf_counter()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        duration_ms = (time.perf_counter() - started) * 1000
        observe_request(
            method=request.method,
            path=route_path,
            status=status,
            started=started,
        )
        REQUESTS_IN_PROGRESS.labels(method=request.method, path=route_path).dec()
        # One structured log line per request — Grafana Alloy/Loki parse
        # these fields (level, path, status) in the observability stack.
        logger.info(
            "request completed",
            extra={
                "method": request.method,
                "path": route_path,
                "status": status,
                "duration_ms": round(duration_ms, 2),
            },
        )


def _route_template(request: Request) -> str:
    """Prefer the declared route template over the raw URL (bounded labels)."""
    route = request.scope.get("route")
    path = getattr(route, "path", None)
    return path if isinstance(path, str) else request.url.path


@app.get("/")
async def root() -> dict[str, str]:
    """Service identity — exact payload required by the assessment."""
    return {
        "message": "Hello from DevOps Task!",
        "status": "running",
        "version": version.__version__,
    }


@app.get("/health")
async def health() -> dict[str, str]:
    """Liveness and readiness probe.

    Returns 200 while the process can serve traffic. Kept dependency-free
    (no DB/external calls to fail on) so the probe reflects process health,
    which is exactly what liveness/readiness of this service means.
    """
    return {"status": "healthy"}


# Prometheus exposition — served as an explicit route rather than a mount,
# because the ASGI mount redirects /metrics -> /metrics/ (307), which
# silently breaks Prometheus scrapes. generate_latest() returns the same
# standard exposition format with the correct content type.


@app.get("/metrics")
async def metrics() -> Response:
    """Prometheus scrape target (text exposition format)."""
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)