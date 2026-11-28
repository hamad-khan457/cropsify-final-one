"""Strategy steps 3-6, for every pass of one parcel.

    3  NDVI and NDMI per pixel, kept only inside the trimmed field; cloudy or usable
    4  Remove the healthy pixels
    5  DBSCAN model -> clusters and centroids; zones too small to be a patch dropped
    6  Compare each zone with the rest of the field, and with the last pass

Steps 1-2 (the boundary from PostGIS, trimmed inwards) happen in the Node API,
which owns the database and sends the trimmed ring here. Step 7 (the Risk Log and
the investigation task) also stays there: it is a business action, not analysis.

Step 6 runs before step 7 on purpose: the comparison decides whether a zone is
worth a trip. A field that is low everywhere (bare soil, a fresh sowing) is one
big cluster every week, and sending a manager to it each time would teach them to
ignore satellite tasks.

Pure: no database, no network. The one thing this cannot know — the previous
usable pass when it is not in this batch — is sent by the caller as `previous`.
Ported unchanged from the Node API's satellite.strategy.js.
"""
from __future__ import annotations

from typing import Sequence

from app.pipeline import dbscan, rules, utm

Pixel = Sequence[float | None]


def step3(pixels: Sequence[Pixel], *, ring, area_m2: float, pixel_size: float) -> dict:
    """The indices measured, kept only inside the trimmed field; usable or cloudy.

    The imagery is fetched for the trimmed boundary already; this makes it hold
    whatever a provider returns (Earth Engine samples pixels that merely touch the
    region). The pass is then judged against the trimmed area.
    """
    kept = [list(p) for p in pixels if rules.inside_ring(p[0], p[1], ring)]
    stats = rules.summarise_pixels(kept)
    cloud = rules.cloud_pct_for(stats["pixel_count"], area_m2, pixel_size)
    status = "cloudy" if stats["pixel_count"] == 0 or cloud > rules.CLOUDY_ABOVE_PCT else "usable"
    return {"received": len(pixels), "outside_trim": len(pixels) - len(kept),
            "pixels": kept, "stats": stats, "cloud_pct": cloud, "status": status}


def step4(pixels: Sequence[Pixel], threshold: float = rules.STRESS_NDVI) -> dict:
    """Drop every pixel at or above the stress threshold; what is left is weak."""
    weak = [p for p in pixels if p[2] < threshold]
    return {"threshold": threshold, "weak": weak, "removed_healthy": len(pixels) - len(weak)}


def step5(weak: Sequence[Pixel], *, srid: int, pixel_size: float) -> dict:
    """The DBSCAN model, then zones too small to be a patch at 10 m are dropped."""
    out = dbscan.cluster(weak, srid=srid, pixel_size=pixel_size)
    pixel_ha = (pixel_size * pixel_size) / 10000
    zones = []
    too_small = 0
    for c in out["clusters"]:
        area_ha = rules.js_round(c["pixel_count"] * pixel_ha * 1000) / 1000
        if area_ha < rules.MIN_ZONE_HA:
            too_small += 1
            continue
        zones.append({**c, "pixels": [weak[i] for i in c["indices"]], "area_ha": area_ha})
    return {"model": out["model"], "params": out["params"], "clusters_found": len(out["clusters"]),
            "noise": out["noise"], "too_small": too_small, "min_zone_ha": rules.MIN_ZONE_HA,
            "zones": zones}


def _cell_key(lon: float, lat: float, srid: int, pixel_size: float) -> str:
    """Grid-cell key of a pixel centre in metres, so two passes' pixels can be matched."""
    e, n = utm.forward(lon, lat, srid)
    return f"{rules.js_round((e - pixel_size / 2) / pixel_size)}:{rules.js_round((n - pixel_size / 2) / pixel_size)}"


def step6(zone: dict, *, stats: dict, previous: dict | None, srid: int, pixel_size: float) -> dict:
    """How the zone compares with the rest of the field in this pass, and with the
    same ground in the previous pass — then whether it is worth a trip."""
    rest_count = stats["pixel_count"] - zone["pixel_count"]
    rest_mean_ndvi = ((stats["ndvi_mean"] * stats["pixel_count"] - zone["mean_ndvi"] * zone["pixel_count"])
                      / rest_count) if rest_count > 0 else None

    # The same pixels last time. Counted only if last time saw at least half of them.
    prev_mean_ndvi = None
    ndvi_drop_pct = None
    if previous and previous.get("pixels"):
        before = {_cell_key(p[0], p[1], srid, pixel_size): p[2] for p in previous["pixels"]}
        matched = [before[k] for k in (_cell_key(p[0], p[1], srid, pixel_size) for p in zone["pixels"])
                   if k in before]
        if matched and len(matched) >= zone["pixel_count"] * rules.PREV_COVERAGE_MIN:
            prev_mean_ndvi = sum(matched) / len(matched)
            if prev_mean_ndvi > 0:
                ndvi_drop_pct = (prev_mean_ndvi - zone["mean_ndvi"]) / prev_mean_ndvi * 100

    flat = {
        "area_ha": zone["area_ha"],
        "pixel_count": zone["pixel_count"],
        "lat": zone["centroid"]["lat"],
        "lng": zone["centroid"]["lng"],
        "mean_ndvi": rules.r3(zone["mean_ndvi"]),
        "mean_ndmi": rules.r3(zone["mean_ndmi"]),
        "rest_mean_ndvi": rules.r3(rest_mean_ndvi),
        "rest_share": rest_count / stats["pixel_count"] if stats["pixel_count"] else 0,
        "prev_mean_ndvi": rules.r3(prev_mean_ndvi),
        "prev_acquired_on": None if prev_mean_ndvi is None else previous["acquired_on"],
        "ndvi_drop_pct": rules.r2(ndvi_drop_pct),
    }
    flat["severity"] = rules.severity_for(flat["mean_ndvi"])
    cause = rules.likely_cause(flat["mean_ndvi"], flat["mean_ndmi"], flat["ndvi_drop_pct"])
    flat["likely_cause"] = cause["cause"]
    flat["cause_explanation"] = cause["explanation"]
    verdict = rules.confirm_zone(flat["mean_ndvi"], flat["rest_mean_ndvi"], flat["rest_share"],
                                 flat["ndvi_drop_pct"], flat["prev_acquired_on"])
    flat["confirmed"] = verdict["confirmed"]
    flat["confirmation"] = verdict["reason"]
    return flat


def analyse_pass(pass_: dict, *, ring, area_m2: float, srid: int, pixel_size: float,
                 previous: dict | None) -> dict:
    """Steps 3-6 for one pass. A cloudy pass stops after step 3: its pixels are a
    fraction of the field, and clustering them would map the clouds' gaps."""
    s3 = step3(pass_["pixels"], ring=ring, area_m2=area_m2, pixel_size=pixel_size)
    out = {"acquired_on": pass_["acquired_on"], "acquired_at": pass_.get("acquired_at"),
           "image_ids": list(pass_.get("image_ids") or []),
           "step3": s3, "step4": None, "step5": None, "zones": []}
    if s3["status"] != "usable":
        return out

    s4 = step4(s3["pixels"])
    s5 = step5(s4["weak"], srid=srid, pixel_size=pixel_size)
    out["step4"] = {"threshold": s4["threshold"], "weak_count": len(s4["weak"]),
                    "removed_healthy": s4["removed_healthy"]}
    out["step5"] = {k: v for k, v in s5.items() if k != "zones"}
    out["zones"] = [
        {"zone_no": i + 1, "model_version": s5["model"], "pixels": z["pixels"],
         **step6(z, stats=s3["stats"], previous=previous, srid=srid, pixel_size=pixel_size)}
        for i, z in enumerate(s5["zones"])
    ]
    return out


def analyse_parcel(passes: Sequence[dict], *, ring, area_m2: float, srid: int, pixel_size: float,
                   previous: dict | None) -> list[dict]:
    """Steps 3-6 for every pass, oldest first, each compared with the usable pass
    before it — from this batch when there is one, otherwise `previous`."""
    results = []
    prev = previous
    for p in sorted(passes, key=lambda x: x["acquired_on"]):
        a = analyse_pass(p, ring=ring, area_m2=area_m2, srid=srid, pixel_size=pixel_size, previous=prev)
        results.append(a)
        if a["step3"]["status"] == "usable":
            prev = {"pixels": a["step3"]["pixels"], "acquired_on": a["acquired_on"]}
    return results
