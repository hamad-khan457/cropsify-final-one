"""Soil-texture handling shared by the filter engine and the suitability builder.

Textures are placed on a coarseness index derived from the USDA texture
triangle, so "sandy loam" vs "loam" is treated as a near miss while "sand" vs
"clay" is treated as a real mismatch. This matters because a plain substring
test would score a sandy parcel as a perfect match for a crop that wants sandy
LOAM - two very different soils for water holding.
"""
from __future__ import annotations

import re

# Lower number = coarser (more sand), higher = finer (more clay).
COARSENESS: dict[str, int] = {
    "sand": 0,
    "loamy sand": 1,
    "sandy loam": 2,
    "loam": 3,
    "sandy clay loam": 3,
    "silt loam": 4,
    "silt": 4,
    "clay loam": 5,
    "silty clay loam": 5,
    "sandy clay": 5,
    "silty clay": 6,
    "clay": 6,
}

SYNONYMS: dict[str, str] = {
    "sandy": "sand",
    "sandy soil": "sand",
    "loamy": "loam",
    "silty loam": "silt loam",
    "silty": "silt",
    "clayey": "clay",
    "clayey alluvium": "clay",
    "silty clay alluvium": "silty clay",
    "saline-sodic patches": "clay",
    "loam (indus alluvium)": "loam",
    "loamy sand soil": "loamy sand",
    "gravelly desert soils": "sand",
    "calcareous sandy loam": "sandy loam",
    "shallow stony soils": "loam",
    "deep clayey valley soils": "clay",
    "stony colluvium": "sandy loam",
    "deep loam valley fill": "loam",
    "shallow calcareous soils": "loam",
    "loess": "silt loam",
    "gravelly torrent deposits": "sandy loam",
    "loam on piedmont fans": "loam",
}

# Penalty applied for a mismatch of N steps on the coarseness index.
STEP_PENALTY = {0: 0.0, 1: 0.05, 2: 0.15}
FAR_PENALTY = 0.25


def normalize(texture: str | None) -> str | None:
    if not texture:
        return None
    t = re.sub(r"\s+", " ", texture.strip().casefold())
    t = SYNONYMS.get(t, t)
    return t if t in COARSENESS else None


def mismatch_penalty(parcel_texture: str | None,
                     preferred: list[str]) -> tuple[float, str | None]:
    """Return (penalty, explanation). Penalty is 0.0 when the soil is a good fit."""
    parcel = normalize(parcel_texture)
    if parcel is None:
        return 0.0, None

    candidates = [normalize(p) for p in preferred]
    candidates = [c for c in candidates if c is not None]
    if not candidates:
        return 0.0, None

    best_step = min(abs(COARSENESS[parcel] - COARSENESS[c]) for c in candidates)
    if best_step == 0:
        return 0.0, None

    penalty = STEP_PENALTY.get(best_step, FAR_PENALTY)
    readable = ", ".join(preferred)
    if best_step == 1:
        note = (f"parcel soil ({parcel}) is one texture class off this crop's "
                f"preference ({readable})")
    else:
        note = (f"parcel soil ({parcel}) is well outside this crop's preferred "
                f"textures ({readable})")
    return penalty, note
