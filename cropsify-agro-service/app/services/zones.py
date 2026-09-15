"""Resolve a parcel to its agro-ecological zones, and choose the one zone to score it in."""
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


def polygon_centroid(vertices: list[tuple[float, float]]) -> tuple[float, float]:
    """Area centroid of a (lat, lon) ring, on a local plane around its first vertex.

    Falls back to the vertex mean for a degenerate (zero-area) ring.
    """
    lat0, lon0 = vertices[0]
    kx = math.cos(math.radians(sum(lat for lat, _ in vertices) / len(vertices)))
    xy = [((lon - lon0) * kx, lat - lat0) for lat, lon in vertices]
    twice_area = cx = cy = 0.0
    for (x0, y0), (x1, y1) in zip(xy, xy[1:] + xy[:1]):
        cross = x0 * y1 - x1 * y0
        twice_area += cross
        cx += (x0 + x1) * cross
        cy += (y0 + y1) * cross
    if abs(twice_area) < 1e-14:
        return (sum(lat for lat, _ in vertices) / len(vertices),
                sum(lon for _, lon in vertices) / len(vertices))
    return lat0 + cy / (3 * twice_area), lon0 + cx / (3 * twice_area) / kx


def resolve(store: Store, *, district: str | None = None, lat: float | None = None,
            lon: float | None = None, boundary: list[dict] | None = None) -> dict:
    """Return a ZoneResolution-shaped dict, or raise LookupError.

    A district name wins. Otherwise the boundary polygon's centroid - or lat/lon - is
    placed in the district with the nearest headquarters, and boundary corners that lie
    nearer another district are reported in `other_districts`.
    """
    warnings: list[str] = []
    distance_km: float | None = None
    other_districts: list[str] = []

    vertices = [(p["lat"], p["lon"]) for p in boundary] if boundary else []
    if vertices:
        point = dict(zip(("lat", "lon"), polygon_centroid(vertices)))
    elif lat is not None and lon is not None:
        point = {"lat": lat, "lon": lon}
    else:
        point = None

    if district:
        rec = store.district(district)
        if rec is None:
            raise LookupError(f"unknown district '{district}'")
        method = "district name"
        point = point or rec.get("centroid")
    elif point:
        rec, km = nearest_district(store, point["lat"], point["lon"])
        method = ("boundary centroid, nearest district centroid" if vertices
                  else "nearest district centroid")
        distance_km = round(km, 1)
        if distance_km > MAX_CREDIBLE_DISTANCE_KM:
            warnings.append(
                f"nearest district centroid is {distance_km} km away - the point may lie "
                "outside the districts covered by this dataset; treat the zone as unverified")
        else:
            warnings.append(
                "zone resolved by nearest district headquarters, not by polygon lookup; "
                "a parcel near a district boundary may belong to the neighbouring zone")
        for vlat, vlon in vertices:
            near, _ = nearest_district(store, vlat, vlon)
            if near["name"] != rec["name"] and near["name"] not in other_districts:
                other_districts.append(near["name"])
        if other_districts:
            warnings.append(
                f"part of the boundary lies nearer {', '.join(other_districts)} than "
                f"{rec['name']} - the parcel may straddle a district line; it was scored "
                f"as {rec['name']}")
    else:
        raise LookupError("supply a district name, lat/lon or a boundary")

    return {
        "district": rec["name"],
        "province": rec["province"],
        "national_zones": [store.national_zones[z] for z in rec["national_zones"]
                           if z in store.national_zones],
        "punjab_zones": [store.punjab_zones[z] for z in rec["punjab_zones"]
                         if z in store.punjab_zones],
        "method": method,
        "distance_km": distance_km,
        "warning": " ".join(warnings) or None,
        "point": point,
        "other_districts": other_districts,
    }


def zone_ids_for(resolution: dict) -> list[str]:
    """Punjab sub-zones first - they are the finer layer - then the national zones."""
    return ([z["id"] for z in resolution["punjab_zones"]]
            + [z["id"] for z in resolution["national_zones"]])


def zone_centroid(store: Store, zone: dict) -> tuple[float, float] | None:
    """The mean of the zone's district centroids."""
    points = [d["centroid"] for name in zone["districts"]
              if (d := store.district(name)) and d.get("centroid")]
    if not points:
        return None
    return (sum(p["lat"] for p in points) / len(points),
            sum(p["lon"] for p in points) / len(points))


def select_zone(store: Store, resolution: dict) -> dict:
    """The ONE zone a parcel's crops are scored in, and the zones passed over.

    The national AEZ is found first, then the Punjab sub-zones: when the district has a
    sub-zone, the sub-zone is scored (it is the finer layer); otherwise its AEZ is. A
    district listed in several zones of that layer is scored in the zone whose centroid
    is nearest the parcel - not the one that happens to score its crops highest.
    """
    point = resolution.get("point")
    district = resolution["district"]
    for layer, zones in (("punjab", resolution["punjab_zones"]),
                         ("national", resolution["national_zones"])):
        if not zones:
            continue
        candidates = []
        for zone in zones:
            centre = zone_centroid(store, zone)
            km = (round(haversine_km(point["lat"], point["lon"], *centre), 1)
                  if centre and point else None)
            candidates.append({"zone_id": zone["id"], "zone_name": zone["name"],
                               "zone_layer": layer, "distance_km": km})
        candidates.sort(key=lambda c: (c["distance_km"] is None, c["distance_km"] or 0.0,
                                       c["zone_id"]))
        chosen, alternatives = candidates[0], candidates[1:]
        if layer == "punjab":
            reason = "Punjab sub-zone - the finer layer - scored instead of the national zone"
        else:
            reason = f"national zone - {district} has no Punjab sub-zone"
        if alternatives:
            kind = "Punjab sub-zones" if layer == "punjab" else "national zones"
            reason += f"; the nearest of the {len(candidates)} {kind} that list {district}"
        return {**chosen, "reason": reason, "alternatives": alternatives}
    raise LookupError(f"district '{district}' belongs to no zone")
