"""Configuration, read from the environment only.

The service has no config file and no database: everything it needs to run is
here, and everything it needs to answer a request arrives in that request.
"""
from __future__ import annotations

import os

SERVICE_NAME = "cropsify-satellite-service"
SERVICE_VERSION = "1.0.0"
API_PREFIX = "/api/v1"

# Shared secret the Node API sends as X-Service-Token. Empty disables the API —
# it never means "accept anything".
SERVICE_TOKEN = os.getenv("SATELLITE_SERVICE_TOKEN", "")

# Upper bound on the points one clustering request may carry. A parcel is
# sampled at a coarser pixel above ~5,000, so a real request is well under this;
# the ceiling bounds the work one caller can ask for.
MAX_POINTS = int(os.getenv("SATELLITE_MAX_POINTS", "20000"))

# ── Imagery ──────────────────────────────────────────────────────────────────
# gee | earth-search | off. Unset: Earth Engine when its project and key are
# both set, Earth Search otherwise — so a fresh checkout monitors real fields
# with no account at all.
SATELLITE_PROVIDER = os.getenv("SATELLITE_PROVIDER", "").strip().lower()

# Google Earth Engine. A service-account JSON key, not an API key: Earth Engine's
# compute endpoints need an OAuth bearer token. The project must be registered for
# Earth Engine, with the service account granted Service Usage Consumer and Earth
# Engine Resource Viewer on it. See docs/SATELLITE-SETUP.md.
GEE_PROJECT = os.getenv("GEE_PROJECT", "").strip()
GEE_SERVICE_ACCOUNT_KEY_FILE = os.getenv("GEE_SERVICE_ACCOUNT_KEY_FILE", "").strip()
GEE_SERVICE_ACCOUNT_KEY = os.getenv("GEE_SERVICE_ACCOUNT_KEY", "").strip()   # the same JSON, inline
GEE_TIMEOUT_S = int(os.getenv("GEE_TIMEOUT_S", "120"))
