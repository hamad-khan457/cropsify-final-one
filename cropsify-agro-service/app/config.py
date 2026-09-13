"""Service configuration."""
from __future__ import annotations

import os
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = Path(os.getenv("CROPSIFY_DATA_DIR", BASE_DIR / "data"))

SERVICE_NAME = "cropsify-agro-service"
SERVICE_VERSION = "1.0.0"
API_PREFIX = "/api/v1"

# Comma-separated list, or "*" for any origin.
CORS_ORIGINS = [o.strip() for o in os.getenv("CROPSIFY_CORS_ORIGINS", "*").split(",") if o.strip()]

DATA_FILES = {
    "crops": "crops.json",
    "zones_national": "zones_national.json",
    "zones_punjab": "zones_punjab.json",
    "districts": "districts.json",
    "crop_calendar": "crop_calendar.json",
    "zone_crop_suitability": "zone_crop_suitability.json",
}
