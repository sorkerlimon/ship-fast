"""Tests for GET / — the exact payload required by the assessment."""

from __future__ import annotations

from fastapi.testclient import TestClient


def test_root_returns_200(client: TestClient) -> None:
    response = client.get("/")
    assert response.status_code == 200


def test_root_payload_contract(client: TestClient) -> None:
    """Exact message/status values from the assessment spec."""
    body = client.get("/").json()
    assert body["message"] == "Hello from DevOps Task!"
    assert body["status"] == "running"


def test_root_version_is_populated(client: TestClient) -> None:
    """version must be a non-empty string (injected by CI, not hardcoded)."""
    body = client.get("/").json()
    assert isinstance(body["version"], str)
    assert body["version"] != ""


def test_root_payload_has_exactly_three_fields(client: TestClient) -> None:
    """Locked contract: no surprise fields for downstream consumers."""
    body = client.get("/").json()
    assert set(body) == {"message", "status", "version"}