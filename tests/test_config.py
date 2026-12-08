"""Tests for app.config — environment-driven configuration (Step 1.2).

Guards the two contracts:
  1. PORT / LOG_LEVEL / ENVIRONMENT are read from the environment.
  2. Malformed values fail fast at startup, not mid-request.
"""

from __future__ import annotations

import pytest
from app.config import load_settings


def test_defaults_when_env_unset(monkeypatch: pytest.MonkeyPatch) -> None:
    for var in ("PORT", "LOG_LEVEL", "ENVIRONMENT"):
        monkeypatch.delenv(var, raising=False)
    settings = load_settings()
    assert settings.port == 8080
    assert settings.log_level == "INFO"
    assert settings.environment == "development"


def test_port_read_from_env(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("PORT", "9090")
    assert load_settings().port == 9090


def test_environment_read_from_env(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("ENVIRONMENT", "production")
    assert load_settings().environment == "production"


def test_log_level_case_insensitive(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("LOG_LEVEL", "debug")
    assert load_settings().log_level == "DEBUG"


@pytest.mark.parametrize("bad_port", ["not-a-number", "0", "-1", "70000"])
def test_invalid_port_raises(monkeypatch: pytest.MonkeyPatch, bad_port: str) -> None:
    monkeypatch.setenv("PORT", bad_port)
    with pytest.raises(ValueError):
        load_settings()


def test_invalid_log_level_raises(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("LOG_LEVEL", "VERBOSE")
    with pytest.raises(ValueError):
        load_settings()


def test_settings_are_frozen() -> None:
    """Immutability prevents accidental runtime config drift."""
    from dataclasses import FrozenInstanceError

    settings = load_settings()
    with pytest.raises(FrozenInstanceError):
        settings.port = 1234  # type: ignore[misc]