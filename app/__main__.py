"""Entrypoint: ``python -m app`` (also the Docker CMD).

Runs uvicorn programmatically so we can install an explicit SIGTERM
handler (Step 1.2 requirement): on SIGTERM we log the receipt of the
signal, flip uvicorn's ``should_exit`` flag, and let uvicorn drain
in-flight requests before running the lifespan shutdown block.

On Windows, where SIGTERM is not delivered, this behaves as a normal
run and shuts down on SIGINT (Ctrl+C) the same way — handy for local dev.
"""

from __future__ import annotations

import signal
import sys

import uvicorn

from app import version
from app.config import settings
from app.logger import logger


def _handle_sigterm(signum: int, _frame: object) -> None:
    """Graceful shutdown trigger: stop accepting, drain, then exit."""
    signame = signal.Signals(signum).name
    logger.info(
        "signal received — draining connections before exit",
        extra={"signal": signame},
    )
    # ``server`` is bound in main(); should_exit makes uvicorn finish
    # in-flight requests, then run the lifespan shutdown handler.
    server.should_exit = True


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
    global server
    server = uvicorn.Server(config)

    for sig in (signal.SIGTERM, signal.SIGINT):
        try:
            signal.signal(sig, _handle_sigterm)
        except (ValueError, OSError):  # e.g. non-main thread on Windows
            logger.warning("cannot install handler", extra={"signal": sig.name})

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