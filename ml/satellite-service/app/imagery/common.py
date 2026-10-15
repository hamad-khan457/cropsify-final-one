"""What every imagery provider shares: the cloud mask, how tiles become passes,
and how raw indices are cleaned before anything is judged from them.

Ported from the pure helpers in the Node API's satellite.provider.js.
"""
from __future__ import annotations

import math
from datetime import datetime, timezone
from typing import Iterable, Sequence

from app.pipeline.rules import js_round

#: Scene Classification Layer values kept as clear ground: dark area (2),
#: vegetation (4), bare soil (5), water (6), unclassified (7). Everything else —
#: no data, saturated, cloud shadow, cloud, cirrus, snow — is masked, because a
#: cloud's NDVI is near zero and would read as a dead crop.
CLEAR_SCL = (2, 4, 5, 6, 7)

#: Tiles this cloudy overall are not worth reading for one small parcel.
MAX_TILE_CLOUD_PCT = 80

#: Earth Engine refuses much more than ~5,000 elements in one response; parcels
#: above that are sampled at a coarser pixel instead (pixel_size_for).
MAX_PIXELS = 5000


class ProviderError(Exception):
    """The imagery could not be fetched. The Node API marks the parcel `retry`."""


def pixel_size_for(area_m2: float) -> int:
    """Ground size of one sampled pixel: 10 m (Sentinel-2's native red and NIR)
    up to ~120 acres; above that, the next multiple of 10 m under MAX_PIXELS."""
    at_10m = area_m2 / 100
    if at_10m <= MAX_PIXELS:
        return 10
    return 10 * math.ceil(math.sqrt(at_10m / MAX_PIXELS))


def group_passes(rows: Iterable[tuple[float, str]]) -> list[dict]:
    """[(time_ms, image_id)] -> one pass per UTC date, oldest first.

    Two tiles from the same orbit overlap by ~10 km; a parcel in the overlap shows
    up in both. They are the same observation, so they become one pass.
    """
    by_date: dict[str, dict] = {}
    for ms, image_id in rows:
        at = datetime.fromtimestamp(ms / 1000, tz=timezone.utc)
        day = at.strftime("%Y-%m-%d")
        p = by_date.setdefault(day, {"acquired_on": day, "acquired_at": at, "image_ids": []})
        if at < p["acquired_at"]:
            p["acquired_at"] = at
        p["image_ids"].append(image_id)
    return [by_date[k] for k in sorted(by_date)]


def _round(v: float, dp: int) -> float:
    return js_round(v * 10 ** dp) / 10 ** dp


def _finite(v) -> bool:
    return isinstance(v, (int, float)) and math.isfinite(v)


def clean_pixels(rows: Iterable[Sequence]) -> list[list]:
    """Raw rows -> [lon, lat, ndvi, ndmi], rounded to what the data can carry
    (6 dp ~ 0.1 m; three decimals of an index). A row with a non-finite index — a
    zero-reflectance pixel divides by zero — is dropped, not stored as 0."""
    out = []
    for row in rows:
        lon, lat, ndvi = row[0], row[1], row[2]
        ndmi = row[3] if len(row) > 3 else None
        if not (_finite(lon) and _finite(lat) and _finite(ndvi)):
            continue
        if ndvi < -1 or ndvi > 1:
            continue
        out.append([_round(lon, 6), _round(lat, 6), _round(ndvi, 3),
                    _round(ndmi, 3) if _finite(ndmi) else None])
    return out
