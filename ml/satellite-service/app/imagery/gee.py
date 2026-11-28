"""Sentinel-2 from Google Earth Engine (SI-4, OE-10).

Same contract as the Earth Search provider: every clear pixel of every pass over a
parcel, as [lon, lat, ndvi, ndmi]. The difference is where the reduction happens —
Earth Engine samples the parcel on Google's side, so a pass costs one small
response instead of downloading tiles.

What comes back is deliberately raw. Thresholds, clustering and severity are
decided in app/pipeline, where they can be tested and read, not inside an Earth
Engine expression graph that only runs on Google's side.

Ported from the Node API's satellite.provider.js. The two methods that build
Earth Engine expressions (`_list`, `_sample`) are the only code that talks to
Google; everything around them is tested with them stood in for.

Configuration (environment, see app/config.py):
  GEE_PROJECT                    Google Cloud project registered for Earth Engine
  GEE_SERVICE_ACCOUNT_KEY_FILE   path to the service account's JSON key, or
  GEE_SERVICE_ACCOUNT_KEY        the same JSON inline
"""
from __future__ import annotations

import json
import threading
from datetime import datetime

from app import config
from app.imagery.common import CLEAR_SCL, MAX_TILE_CLOUD_PCT, ProviderError, clean_pixels, group_passes

# Surface reflectance, harmonised so scenes from before and after ESA's 2022
# processing-baseline change are on the same scale. Without it NDVI shifts at the
# boundary and reads as a crop change.
COLLECTION = "COPERNICUS/S2_SR_HARMONIZED"

_init_lock = threading.Lock()
_initialised = False


def _key() -> dict | None:
    if config.GEE_SERVICE_ACCOUNT_KEY:
        return json.loads(config.GEE_SERVICE_ACCOUNT_KEY)
    if config.GEE_SERVICE_ACCOUNT_KEY_FILE:
        with open(config.GEE_SERVICE_ACCOUNT_KEY_FILE, encoding="utf-8") as f:
            return json.load(f)
    return None


def is_configured() -> bool:
    """Earth Engine needs both a project and a service-account key."""
    return bool(config.GEE_PROJECT and (config.GEE_SERVICE_ACCOUNT_KEY or config.GEE_SERVICE_ACCOUNT_KEY_FILE))


def unconfigured_reason() -> str:
    missing = [n for n, v in (("GEE_PROJECT", config.GEE_PROJECT),
                              ("GEE_SERVICE_ACCOUNT_KEY_FILE / GEE_SERVICE_ACCOUNT_KEY",
                               config.GEE_SERVICE_ACCOUNT_KEY_FILE or config.GEE_SERVICE_ACCOUNT_KEY)) if not v]
    return f"Earth Engine is not configured: {' and '.join(missing)} not set"


def _ee():
    """Authenticate and initialise once per process. Imported lazily: an install
    that never uses Earth Engine never pays for loading it."""
    global _initialised
    import ee  # noqa: PLC0415 - deliberately lazy
    with _init_lock:
        if not _initialised:
            key = _key()
            if not key or not config.GEE_PROJECT:
                raise ProviderError(unconfigured_reason())
            try:
                creds = ee.ServiceAccountCredentials(key["client_email"], key_data=json.dumps(key))
                ee.Initialize(credentials=creds, project=config.GEE_PROJECT)
                ee.data.setDeadline(config.GEE_TIMEOUT_S * 1000)
            except Exception as exc:  # noqa: BLE001 - surfaced as the reason the parcel waits
                # Not cached: the next run tries the handshake again.
                raise ProviderError(f"Earth Engine init failed: {exc}") from exc
            _initialised = True
    return ee


class GeeProvider:
    name = "gee"

    @staticmethod
    def is_configured() -> bool:
        return is_configured()

    # -- the only two methods that talk to Google -----------------------------

    def _list(self, ring, since: datetime, until: datetime) -> list[tuple[float, str]]:
        """[(time_start_ms, image_id)] of every tile over the parcel in the window."""
        ee = _ee()
        region = ee.Geometry.Polygon([ring])
        listed = (ee.ImageCollection(COLLECTION)
                  .filterBounds(region)
                  .filterDate(ee.Date(int(since.timestamp() * 1000)), ee.Date(int(until.timestamp() * 1000)))
                  .filter(ee.Filter.lt("CLOUDY_PIXEL_PERCENTAGE", MAX_TILE_CLOUD_PCT))
                  .reduceColumns(ee.Reducer.toList(2), ["system:time_start", "system:index"])
                  .getInfo())
        return [(row[0], row[1]) for row in (listed or {}).get("list") or []]

    def _sample(self, ring, acquired_on: str, srid: int, pixel_size: float) -> list[list]:
        """Every clear pixel of one day's mosaic, as raw [lon, lat, ndvi, ndmi].

        Sampled in the parcel's UTM zone at `pixel_size` metres, so pixel centres
        sit on a metric grid and DBSCAN's neighbour distance means the same
        thing everywhere.
            NDVI = (B8 - B4) / (B8 + B4)        both 10 m
            NDMI = (B8A - B11) / (B8A + B11)    both 20 m, resampled to the 10 m grid
        """
        ee = _ee()
        region = ee.Geometry.Polygon([ring])
        day = ee.Date(acquired_on)
        image = (ee.ImageCollection(COLLECTION).filterBounds(region)
                 .filterDate(day, day.advance(1, "day")).mosaic())
        clear = image.select("SCL").remap(list(CLEAR_SCL), [1] * len(CLEAR_SCL), 0)
        bands = (image.normalizedDifference(["B8", "B4"]).rename("ndvi")
                 .addBands(image.normalizedDifference(["B8A", "B11"]).rename("ndmi"))
                 .addBands(ee.Image.pixelLonLat())
                 .updateMask(clear))
        samples = bands.sample(region=region, projection=ee.Projection(f"EPSG:{srid}"),
                               scale=pixel_size, geometries=False, dropNulls=True)
        # One list of tuples rather than a FeatureCollection: a quarter of the bytes.
        result = samples.reduceColumns(ee.Reducer.toList(4), ["longitude", "latitude", "ndvi", "ndmi"]).getInfo()
        return (result or {}).get("list") or []

    # -- orchestration (tested) ------------------------------------------------

    def fetch_scenes(self, *, ring, srid: int, pixel_size: float, since: datetime, until: datetime) -> list[dict]:
        """Every pass over the parcel in [since, until), oldest first, as
        {acquired_on, acquired_at, image_ids, pixels}."""
        if not is_configured():
            raise ProviderError(unconfigured_reason())
        try:
            passes = group_passes(self._list(ring, since, until))
            scenes = []
            for p in passes:
                # Sequential, not parallel: Earth Engine rate-limits per project,
                # and one parcel's handful of passes is not where the time goes.
                scenes.append({**p, "pixels": clean_pixels(self._sample(ring, p["acquired_on"], srid, pixel_size))})
            return scenes
        except ProviderError:
            raise
        except Exception as exc:  # noqa: BLE001 - any Earth Engine error: the parcel is retried
            raise ProviderError(f"Earth Engine: {exc}") from exc
