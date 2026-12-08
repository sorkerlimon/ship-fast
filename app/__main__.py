"""Entrypoint: ``python -m app`` (also the Docker CMD).

Runs uvicorn programmatically. uvicorn installs its own SIGTERM/SIGINT
handlers which call ``Server.handle_exit``; we wrap that method so a
structured JSON log line is emitted before uvicorn drains in-flight
requests and runs the FastAPI lifespan shutdown block.

On Windows, where SIGTERM is not delivered by the OS, SIGINT (Ctrl+C)
exercises the same drain path.
"""

from __future__ import annotations

import sys

import uvicorn

from app import version
from app.config import settings
from app.logger import logger


def main() -> int:
    config = uvicorn.Config(
        "app.main:app",
        host="0.0.0.0",
        port=settings.port,
        log_level=settings.log_level.lower(),
        # Our JSON logger owns stdout formatting; uvicorn's default
        # text config would emit non-JSON lines that break log parsing.
        log_config=None,
        access_log=False,
    )
    server = uvicorn.Server(config)

    # uvicorn.Server.install_signal_handlers() wires SIGTERM/SIGINT to
    # ``handle_exit``. Wrapping that method keeps uvicorn's drain logic
    # and gives us the observable log line reviewers / Loki need.
    original_handle_exit = server.handle_exit

    def handle_exit(sig: int, frame: object) -> None:
        try:
            import signal as _signal

            signame = _signal.Signals(sig).name
        except Exception:  # noqa: BLE001 — never block shutdown on logging
            signame = str(sig)
        logger.info(
            "signal received — draining connections before exit",
            extra={"signal": signame},
        )
        original_handle_exit(sig, frame)

    server.handle_exit = handle_exit  # type: ignore[method-assign]

    logger.info(
        "serving application",
        extra={
            "version": version.__version__,
            "environment": settings.environment,
            "host": "0.0.0.0",
            "port": settings.port,
        },
    )
    server.run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
