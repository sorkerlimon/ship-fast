"""ship-fast web service package.

``app.main:app`` is the ASGI entrypoint (uvicorn target in dev, Docker
and the Kubernetes manifests).
"""

from app import version

__version__ = version.__version__