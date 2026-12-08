"""Structured (JSON) logging to stdout.

One JSON object per line on stdout — the format Docker, Docker Compose,
Grafana Alloy and Loki all consume natively (Step 1.2 requirement).

Implemented with the stdlib ``logging`` module and a small custom formatter
instead of adding python-json-logger as a dependency: fewer packages in
the final distroless image, and every field is explicit and greppable.

Example output:
    {"timestamp": "2026-12-09T00:58:00.123Z", "level": "info", "logger": "app",
     "message": "request completed", "method": "GET", "path": "/", "status": 200,
     "duration_ms": 3.2, "environment": "development"}
"""

from __future__ import annotations

import json
import logging
import sys
from datetime import datetime, timezone

from app.config import settings

_RESERVED_ATTRS = {
    "args", "asctime", "created", "exc_info", "exc_text", "filename",
    "funcName", "levelname", "levelno", "lineno", "module", "msecs",
    "message", "msg", "name", "pathname", "process", "processName",
    "relativeCreated", "stack_info", "thread", "threadName", "taskName",
}


class JsonFormatter(logging.Formatter):
    """Serialize a log record as a single-line JSON object."""

    def format(self, record: logging.LogRecord) -> str:
        payload = {
            "timestamp": datetime.fromtimestamp(
                record.created, tz=timezone.utc
            ).isoformat(),
            "level": record.levelname.lower(),
            "logger": record.name,
            "message": record.getMessage(),
            "environment": settings.environment,
        }
        # Merge structured extras (e.g. method=..., path=..., status=...)
        for key, value in record.__dict__.items():
            if key not in _RESERVED_ATTRS and not key.startswith("_"):
                payload[key] = value
        if record.exc_info:
            payload["exception"] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False)


def configure_logging() -> logging.Logger:
    """Configure the root logger with the JSON handler; return the app logger."""
    root = logging.getLogger()
    root.setLevel(settings.log_level)
    # Replace any inherited/default handlers — stdout only, no stderr spam.
    root.handlers.clear()
    handler = logging.StreamHandler(stream=sys.stdout)
    handler.setFormatter(JsonFormatter())
    root.addHandler(handler)
    return logging.getLogger("app")


logger = configure_logging()