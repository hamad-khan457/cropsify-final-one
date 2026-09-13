"""Resolve a parcel to its agro-ecological zone(s)."""
from __future__ import annotations

import math

from app.data_loader import Store

EARTH_RADIUS_KM = 6371.0088
# Beyond this, a nearest-centroid match is not credible enough to act on.
MAX_CREDIBLE_DISTANCE_KM = 120.0


def haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * EARTH_RADIUS_KM * math.asin(math.sqrt(a))


def nearest_district(store: Store, lat: float, lon: float) -> tuple[dict, float]:
    best: dict | None = None
    best_km = float("inf")
    for district in store.districts.values():
        c = district.get("centroid")
        if not c:
            continue
        km = haversine_km(lat, lon, c["lat"], c["lon"])
        if km < best_km:
            best, best_km = district, km
    if best is None:
        raise LookupError("no district centroids available")
    return best, best_km


def resolve(store: Store, *, district: str | None = None,
            lat: float | None = None, lon: float | None = None) -> dict:
    """Return a ZoneResolution-shaped dict, or raise LookupError."""
    warning: str | None = None
    distance_km: float | None = None

    if district:
        rec = store.district(district)
        if rec is None:
            raise LookupError(f"unknown district '{district}'")
        method = "district name"
    elif lat is not None and lon is not None:
        rec, distance_km = nearest_district(store, lat, lon)
        method = "nearest district centroid"
        distance_km = round(distance_km, 1)
        if distance_km > MAX_CREDIBLE_DISTANCE_KM:
            warning = (
                f"nearest district centroid is {distance_km} km away - the point may lie "
                "outside the districts covered by this dataset; treat the zone as unverified"
            )
        else:
            warning = (
                "zone resolved by nearest district headquarters, not by polygon lookup; "
                "a parcel near a district boundary may belong to the neighbouring zone"
            )
    else:
        raise LookupError("supply either a district name or lat/lon")

    return {
        "district": rec["name"],
        "province": rec["province"],
        "national_zones": [store.national_zones[z] for z in rec["national_zones"]
                           if z in store.national_zones],
        "punjab_zones": [store.punjab_zones[z] for z in rec["punjab_zones"]
                         if z in store.punjab_zones],
        "method": method,
        "distance_km": distance_km,
        "warning": warning,
    }


def zone_ids_for(resolution: dict) -> list[str]:
    """Punjab sub-zones first - they are the finer layer - then the national zones."""
    return ([z["id"] for z in resolution["punjab_zones"]]
            + [z["id"] for z in resolution["national_zones"]])
