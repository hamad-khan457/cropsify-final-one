"""The crop ids the knowledge base may name, from data/crops.json.

A copy of the agro service's crop list (cropsify-agro-service/data/crops.json): this
service owns its data and does not read the agro database or call it to validate a
crop. tests/test_crops.py fails when the copy drifts from the original.
"""
from __future__ import annotations

import json
from functools import lru_cache

from app.config import BASE_DIR

CROPS_PATH = BASE_DIR / "data" / "crops.json"


@lru_cache(maxsize=1)
def crop_ids() -> frozenset[str]:
    data = json.loads(CROPS_PATH.read_text(encoding="utf-8"))
    return frozenset(c["id"] for c in data["crops"])
