"""Application configuration.

Every knob is read from environment variables (Step 1.2 requirement):
  - ``PORT``        TCP port the service listens on       (default: 8080)
  - ``LOG_LEVEL``   minimum log level                      (default: INFO)
  - ``ENVIRONMENT`` deployment environment name           (default: development)

No configuration is hardcoded anywhere else in the codebase; modules
import the shared ``settings`` instance from here.
"""

from __future__ import annotations

import os
from dataclasses import dataclass

VALID_LOG_LEVELS = {"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"}


@dataclass(frozen=True)
class Settings:
    """Immutable runtime settings, sourced from the environment."""

    port: int
    log_level: str
    environment: str


def _read_port() -> int:
    raw = os.environ.get("PORT", "8080")
    try:
        port = int(raw)
    except ValueError as exc:
        raise ValueError(f"PORT must be an integer, got {raw!r}") from exc
    if not 1 <= port <= 65535:
        raise ValueError(f"PORT must be in 1..65535, got {port}")
    return port


def _read_log_level() -> str:
    level = os.environ.get("LOG_LEVEL", "INFO").upper()
    if level not in VALID_LOG_LEVELS:
        raise ValueError(f"LOG_LEVEL must be one of {sorted(VALID_LOG_LEVELS)}, got {level!r}")
    return level


def load_settings() -> Settings:
    """Build a ``Settings`` instance from the current environment."""
    return Settings(
        port=_read_port(),
        log_level=_read_log_level(),
        environment=os.environ.get("ENVIRONMENT", "development"),
    )


settings = load_settings()