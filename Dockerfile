# syntax=docker/dockerfile:1
# ---------------------------------------------------------------------------
# ship-fast — production image
#
# Multi-stage, digest-pinned, distroless final, non-root, HEALTHCHECK, OCI labels.
#
# Why Python 3.11 in the builder: the distroless runtime ships CPython 3.11.
# Compiled wheels (e.g. pydantic-core) must be built for the same interpreter
# or the final stage fails at import time with an ABI mismatch.
# ---------------------------------------------------------------------------

# Digests resolved 2026-12-09 (docker pull + docker inspect).
# Rebuild after bumping either digest and re-record the image size in README.
ARG BUILDER_IMAGE=python:3.11-slim-bookworm@sha256:ef56ae98435cc40d8a27020b0b32a9941515acd5840f0fba34858bb34dd362d1
ARG RUNTIME_IMAGE=gcr.io/distroless/python3-debian12:nonroot@sha256:7d1042ce588ab97019fe95c24ffca7bc5a82ccdac572511d5e09bda4435c89c5

# ---------- builder --------------------------------------------------------
FROM ${BUILDER_IMAGE} AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /build

# Install into an isolated prefix so we can copy only site-packages into the
# distroless stage (no pip, no compilers, no shell in the final image).
COPY requirements.txt .
# Pin pip itself (hadolint DL3013) — versions verified 2026-12-09.
RUN python -m pip install --upgrade pip==26.3 \
 && python -m pip install --prefix=/install -r requirements.txt

COPY app/ ./app/

# ---------- runtime (distroless) -------------------------------------------
FROM ${RUNTIME_IMAGE}

# Build-time metadata — CI injects these; defaults keep local builds honest.
ARG APP_VERSION=0.1.0
ARG VCS_REF=unknown
ARG BUILD_DATE=unknown

# OCI image labels (https://github.com/opencontainers/image-spec/blob/main/annotations.md)
LABEL org.opencontainers.image.title="ship-fast" \
      org.opencontainers.image.description="Production-ready FastAPI service for the DevOps take-home assessment" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.source="https://github.com/sorkerlimon/ship-fast" \
      org.opencontainers.image.url="https://github.com/sorkerlimon/ship-fast" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="sorkerlimon"

# Distroless entrypoint is /usr/bin/python3.11 — point it at our packages + app.
# /usr/local/lib/python3.11/site-packages comes from the builder --prefix=/install.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/usr/local/lib/python3.11/site-packages:/app \
    APP_VERSION=${APP_VERSION} \
    PORT=8080 \
    LOG_LEVEL=INFO \
    ENVIRONMENT=production

WORKDIR /app

# nonroot uid/gid in distroless is 65532; chown so the process can read its files
# under a read-only root filesystem later (Kubernetes securityContext).
COPY --from=builder --chown=65532:65532 /install /usr/local
COPY --from=builder --chown=65532:65532 /build/app /app/app

# Explicit non-root (base image already defaults to 65532; keep it visible).
USER 65532:65532

EXPOSE 8080

# Distroless has no shell — HEALTHCHECK must use exec form with the Python binary.
# Hits GET /health; fails the check (exit 1) if the probe does not return 200.
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD ["/usr/bin/python3.11", "-c", "import sys,urllib.request; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/health', timeout=2).status == 200 else 1)"]

# Entrypoint is already /usr/bin/python3.11 — run the package as a module.
# app/__main__.py installs the SIGTERM handler and starts uvicorn.
CMD ["-m", "app"]
