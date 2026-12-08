"""Shared pytest fixtures.

``client`` runs the app through TestClient with lifespan enabled
(the context manager), so every request also exercises the metrics
middleware and the lifespan startup/shutdown hooks — tests fail if
either breaks.
"""

from __future__ import annotations

from collections.abc import Iterator

import pytest
from fastapi.testclient import TestClient


@pytest.fixture()
def client() -> Iterator[TestClient]:
    """ASGI test client with application lifespan (startup + shutdown)."""
    from app.main import app

    with TestClient(app) as test_client:
        yield test_client