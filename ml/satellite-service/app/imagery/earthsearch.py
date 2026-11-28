"""Sentinel-2 from Element 84's Earth Search — the provider that needs no account.

Every clear pixel of every pass over a parcel, as [lon, lat, ndvi, ndmi]. Earth
Search is a public STAC catalogue over the Sentinel-2 L2A Cloud-Optimised GeoTIFFs
in the AWS open-data bucket: no key, no quota project, no service account.

Per pass: STAC search -> one item per tile -> five bands per item (red, NIR,
narrow NIR, SWIR 1.6 um, scene classification) -> read only the COG tiles under
the parcel -> mask, then NDVI and NDMI per pixel.

Ported from the Node API's satellite.earthsearch.js.

Configuration (optional):
  EARTH_SEARCH_URL              STAC search endpoint (default: Element 84's v1)
  EARTH_SEARCH_RETRY_DELAY_MS   pause before the one search retry (default 5000)
"""
from __future__ import annotations

import json
import math
import os
import re
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from typing import Callable, Sequence

from app.imagery import cog as cogmod
from app.imagery import http
from app.imagery.common import CLEAR_SCL, MAX_TILE_CLOUD_PCT, ProviderError, clean_pixels, group_passes
from app.pipeline import utm
from app.pipeline.rules import inside_ring

DEFAULT_SEARCH_URL = "https://earth-search.aws.element84.com/v1/search"
COLLECTION = "sentinel-2-l2a"
MAX_PAGES = 10            # a month is ~12 items per tile; bounds a runaway pagination loop
SEARCH_TIMEOUT_S = 60
SEARCH_RETRIES = 1

BANDS = ("red", "nir", "nir08", "swir16", "scl")
CLEAR = set(CLEAR_SCL)


def _retry_delay_s() -> float:
    return float(os.getenv("EARTH_SEARCH_RETRY_DELAY_MS", "5000")) / 1000


# ---------------------------------------------------------------------------
# Pure helpers
# ---------------------------------------------------------------------------

def epsg_of(item: dict) -> int:
    """The item's UTM EPSG code, from `proj:epsg` or the newer `proj:code`."""
    p = item.get("properties") or {}
    if p.get("proj:epsg"):
        return int(p["proj:epsg"])
    m = re.match(r"^EPSG:(\d+)$", p.get("proj:code") or "")
    if m:
        return int(m.group(1))
    raise ProviderError(f"item {item.get('id')} has no projection")


def reflectance_fn(item: dict, band: str) -> Callable[[float], float]:
    """DN -> surface reflectance for one band of one item.

    Since processing baseline 04.00 (January 2022) ESA adds 1000 to every L2A
    value, and the STAC asset declares `offset: -0.1` to undo it. But Earth Search
    republishes some scenes with that offset *already removed* and marks them
    `earthsearch:boa_offset_applied: true` — while still declaring the offset.
    Applying it twice turns a bare field's red reflectance into ~0 and its NDVI
    into something above 1. NDVI is a ratio, so the scale cancels; the offset is
    the part that has to be right.
    """
    meta = (((item.get("assets") or {}).get(band) or {}).get("raster:bands") or [{}])[0] or {}
    scale = meta.get("scale", 0.0001)
    applied = (item.get("properties") or {}).get("earthsearch:boa_offset_applied")
    offset = 0 if applied else meta.get("offset", 0)
    return lambda dn: dn * scale + offset


def _nd(a: float, b: float) -> float | None:
    return None if a + b == 0 else (a - b) / (a + b)


def pixel_grid(ring: Sequence[Sequence[float]], srid: int, pixel_size: float) -> list[tuple[float, float]]:
    """The parcel's pixel centres on a `pixel_size` grid in its own UTM zone.

    A pixel belongs to the parcel when its centre is inside the boundary — the same
    rule Earth Engine's `sample` applies, and PostGIS's ST_SquareGrid. The grid is
    aligned to multiples of `pixel_size`, as Sentinel-2's own tile grid is, so each
    centre falls in the middle of a real pixel.
    """
    projected = [utm.forward(lon, lat, srid) for lon, lat in ring]
    xs = [p[0] for p in projected]
    ys = [p[1] for p in projected]
    half = pixel_size / 2
    grid = []
    x = (min(xs) // pixel_size) * pixel_size + half
    while x < max(xs):
        y = (min(ys) // pixel_size) * pixel_size + half
        while y < max(ys):
            if inside_ring(x, y, projected):
                grid.append(utm.inverse(x, y, srid))
            y += pixel_size
        x += pixel_size
    return grid


def to_pixel(ground: tuple[float, float], transform: Sequence[float]) -> tuple[int, int]:
    """Ground (easting, northing) -> integer (col, row) through an asset's affine transform."""
    a, _, c, _, e_scale, f = transform[:6]
    return math.floor((ground[0] - c) / a), math.floor((ground[1] - f) / e_scale)


# ---------------------------------------------------------------------------
# Network
# ---------------------------------------------------------------------------

def _search_page(url: str, method: str, body: dict, fetch, attempt: int = 0) -> dict:
    """One page of results, retried once after a short pause on a network error,
    a timeout or a 5xx. Found on live data: a momentary DNS failure failed three
    parcels in one second and parked each for the six-hour retry. 4xx: not retried."""
    try:
        res = fetch(url, method=method,
                    headers={"Content-Type": "application/json", "Accept": "application/geo+json"},
                    body=json.dumps(body).encode() if method == "POST" else None,
                    timeout=SEARCH_TIMEOUT_S)
        if res.status >= 500:
            raise ProviderError(f"Earth Search returned HTTP {res.status}")
    except Exception as exc:  # noqa: BLE001
        if attempt < SEARCH_RETRIES:
            time.sleep(_retry_delay_s())
            return _search_page(url, method, body, fetch, attempt + 1)
        if isinstance(exc, ProviderError):
            raise
        reason = getattr(getattr(exc, "reason", None), "strerror", None) or getattr(exc, "reason", None) or exc
        raise ProviderError(f"Earth Search unreachable: {reason}") from exc
    if not res.ok:
        raise ProviderError(f"Earth Search returned HTTP {res.status}")
    return res.json()


def search_items(ring, since: datetime, until: datetime, fetch, search_url: str) -> list[dict]:
    """Every item over the ring in [since, until), following STAC `next` links."""
    url, method = search_url, "POST"
    body = {
        "collections": [COLLECTION],
        "intersects": {"type": "Polygon", "coordinates": [ring]},
        "datetime": f"{_iso(since)}/{_iso(until)}",
        "query": {"eo:cloud_cover": {"lt": MAX_TILE_CLOUD_PCT}},
        "limit": 100,
    }
    items = []
    for _ in range(MAX_PAGES):
        page = _search_page(url, method, body, fetch)
        features = page.get("features") or []
        items.extend(features)
        nxt = next((link for link in page.get("links") or [] if link.get("rel") == "next"), None)
        if not nxt or not features:
            break
        url = nxt["href"]
        method = (nxt.get("method") or "GET").upper()
        if nxt.get("body"):
            body = {**body, **nxt["body"]} if nxt.get("merge") else nxt["body"]
    return items


def _iso(d: datetime) -> str:
    """The same text Node's Date.toISOString() gives: milliseconds and a Z."""
    return d.strftime("%Y-%m-%dT%H:%M:%S.") + f"{d.microsecond // 1000:03d}Z"


def sample_pass(items: list[dict], grid: list[tuple[float, float]], open_band) -> list[list]:
    """One day's mosaic: [lon, lat, ndvi, ndmi] for every clear grid pixel.

    Items are tried in turn; a pixel is settled by the first tile that has data
    there (SCL != 0). A tile edge running through the parcel is therefore filled
    from the neighbouring tile of the same pass rather than counted as cloud.
    """
    # None = no tile has data here yet; False = seen and masked; (ndvi, ndmi) = clear.
    settled: list = [None] * len(grid)
    for item in items:
        todo = [i for i, v in enumerate(settled) if v is None]
        if not todo:
            break
        epsg = epsg_of(item)
        ground = [utm.forward(grid[i][0], grid[i][1], epsg) for i in todo]
        assets = item.get("assets") or {}
        for band in BANDS:
            asset = assets.get(band) or {}
            if not asset.get("href") or not asset.get("proj:transform"):
                raise ProviderError(f"item {item.get('id')} has no usable {band} band")
        # Headers are a few KB: open all five at once. Tiles are ~1.6 MB each: read
        # them one band at a time, so each download has the whole link and the
        # size-based timeout means what it says.
        with ThreadPoolExecutor(max_workers=len(BANDS)) as pool:
            handles = list(pool.map(lambda b: open_band(assets[b]["href"]), BANDS))
        values = {}
        for handle, band in zip(handles, BANDS):
            transform = assets[band]["proj:transform"]
            values[band] = handle.sample([to_pixel(g, transform) for g in ground])

        r = {band: reflectance_fn(item, band) for band in BANDS}
        for k, gi in enumerate(todo):
            scl = values["scl"][k]
            if scl is None or scl == 0:
                continue  # not covered by this tile
            red, nir = values["red"][k], values["nir"][k]
            if scl not in CLEAR or not red or not nir:
                settled[gi] = False
                continue
            ndvi = _nd(r["nir"](nir), r["red"](red))
            nir08, swir = values["nir08"][k], values["swir16"][k]
            ndmi = _nd(r["nir08"](nir08), r["swir16"](swir)) if nir08 and swir else None
            settled[gi] = False if ndvi is None else (ndvi, ndmi)

    pixels = [[grid[i][0], grid[i][1], v[0], v[1]] for i, v in enumerate(settled) if v]
    return clean_pixels(pixels)


class EarthSearchProvider:
    name = "earth-search"

    def __init__(self, fetch=http.fetch, search_url: str | None = None):
        self.fetch = fetch
        self.search_url = search_url

    @staticmethod
    def is_configured() -> bool:
        """Public data: there is nothing to configure."""
        return True

    def fetch_scenes(self, *, ring, srid: int, pixel_size: float, since: datetime, until: datetime) -> list[dict]:
        """Every pass over the parcel in [since, until), oldest first, as
        {acquired_on, acquired_at, image_ids, pixels}."""
        url = self.search_url or os.getenv("EARTH_SEARCH_URL") or DEFAULT_SEARCH_URL
        items = search_items(ring, since, until, self.fetch, url)
        if not items:
            return []
        by_id = {it["id"]: it for it in items}
        passes = group_passes(
            (datetime.fromisoformat(it["properties"]["datetime"].replace("Z", "+00:00")).timestamp() * 1000, it["id"])
            for it in items)
        grid = pixel_grid(ring, srid, pixel_size)

        # One handle per file for the whole parcel: each COG header and tile is
        # fetched once, however many passes or pixels touch it.
        handles: dict[str, cogmod.Cog] = {}

        def open_band(href: str) -> cogmod.Cog:
            if href not in handles:
                handles[href] = cogmod.Cog(href, self.fetch)
            return handles[href]

        scenes = []
        for p in passes:
            # The parcel's own zone first: no reprojection error to speak of there.
            pass_items = sorted((by_id[i] for i in p["image_ids"]), key=lambda it: 0 if epsg_of(it) == srid else 1)
            try:
                pixels = sample_pass(pass_items, grid, open_band)
            except ProviderError:
                raise
            except Exception as exc:  # noqa: BLE001
                raise ProviderError(f"reading pass {p['acquired_on']}: {exc}") from exc
            scenes.append({**p, "pixels": pixels})
        return scenes
