"""Service configuration."""
from __future__ import annotations

import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent

SERVICE_NAME = "cropsify-agro-service"
SERVICE_VERSION = "1.0.0"
API_PREFIX = "/api/v1"

# PostgreSQL holding the knowledge base, e.g. postgresql+psycopg://agro_kb:pass@host:5432/cropsify_db
# (a bare postgresql:// URL works too). Required - there is no file fallback.
DATABASE_URL = os.getenv("DATABASE_URL", "")

# Schema holding the knowledge-base tables; set as search_path on every connection.
DATABASE_SCHEMA = os.getenv("DATABASE_SCHEMA", "agro_kb")

# How long a loaded Store is served before it is re-read from the database.
CACHE_TTL_SECONDS = int(os.getenv("CACHE_TTL_SECONDS", "600"))

# With no measured water figure, a tubewell / drip / sprinkler parcel is assumed to get
# zone rainfall plus this share of each crop's minimum water need.
TUBEWELL_WATER_SHARE = float(os.getenv("TUBEWELL_WATER_SHARE", "0.5"))

# Shared secret the Node gateway sends as X-Service-Token on /api/v1/admin calls.
# Empty disables the admin API entirely.
ADMIN_SERVICE_TOKEN = os.getenv("ADMIN_SERVICE_TOKEN", "")

# Shared secret the Node gateway sends as X-Service-Token on POST /api/v1/recommend,
# after checking the caller is a landowner. Separate from the admin token so that
# credential can never write. Empty disables the endpoint.
RECOMMEND_SERVICE_TOKEN = os.getenv("RECOMMEND_SERVICE_TOKEN", "")

# AMIS.pk, the Punjab Agriculture Marketing Information Service: daily wholesale prices
# per mandi. Plain HTTP - the site's TLS handshake fails - so every page is checked for
# the expected shape and unit before a figure from it is stored.
AMIS_BASE_URL = os.getenv("AMIS_BASE_URL", "http://www.amis.pk").rstrip("/")
AMIS_TIMEOUT_SECONDS = float(os.getenv("AMIS_TIMEOUT_SECONDS", "45"))

# The assistant's knowledge base: the multilingual embedding model behind meaning-based
# search (app/services/kb_embed.py). Changing it re-embeds every passage on the next load.
KB_EMBED_MODEL = os.getenv("KB_EMBED_MODEL", "intfloat/multilingual-e5-small")
# A passage less similar than this to the question is not a vector match at all, so a
# question the knowledge base does not cover still gets "no passage matched". Empty: the
# model's own calibrated default (kb_embed.MIN_SIMILARITY).
KB_VECTOR_MIN_SIMILARITY = os.getenv("KB_VECTOR_MIN_SIMILARITY", "")
# Load the model at startup rather than on the first search. Off in tests (tests/conftest.py).
KB_EMBED_WARMUP = os.getenv("KB_EMBED_WARMUP", "1") == "1"

# Comma-separated allowlist. Empty by default: the only caller is the Node gateway,
# server-to-server on a private network, and that needs no CORS.
CORS_ORIGINS = [o.strip() for o in os.getenv("CROPSIFY_CORS_ORIGINS", "").split(",") if o.strip()]
