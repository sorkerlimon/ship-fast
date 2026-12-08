"""Single source of truth for the application version.

The same value flows to:
  - the ``GET /`` endpoint response,
  - the Docker image OCI label,
  - the image tag pushed by CI (commit SHA / semver).

CI injects the real value via the ``APP_VERSION`` environment variable
at build time; this fallback is only used for local, unversioned runs.
"""

from __future__ import annotations

import os

__version__ = os.environ.get("APP_VERSION", "0.1.0-dev")