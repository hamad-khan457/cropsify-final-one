"""The satellite rules — thresholds and the judgements made from them.

What counts as stressed, how severe a zone is, what its likely cause is, and
whether it is worth sending a manager to. Pure functions, so the tests can pin
every threshold. Ported unchanged from the Node API's satellite.service.js.

Divergence from the SRS, stated rather than hidden: ER10 confirms a cluster with
a U-Net autoencoder. There is no labelled Pakistani anomaly dataset to train one
on, so confirmation is a pair of statistical checks instead — contrast with the
rest of the parcel, and a drop since the previous pass — and the `confirmation`
text says which one fired. See docs/ARCHITECTURE.md.

Numbers are rounded the way the Node API rounded them (half away from zero for
positives, JavaScript's Math.round), not Python's round-half-to-even, so a value
stored before and after the move is the same value.
"""
from __future__ import annotations

import math
from typing import Sequence

# ---------------------------------------------------------------------------
# Thresholds. Each is quoted from the SRS where the SRS gives one.
# ---------------------------------------------------------------------------

#: ER9, and FR2.2's "Stressed" badge boundary: a pixel below this is stressed.
STRESS_NDVI = 0.40
#: FE-2: NDVI below 0.3 with NDMI below 0.0 is the water-stress signature.
WATER_STRESS_NDVI = 0.30
WATER_STRESS_NDMI = 0.0
#: FE-2 rates zones Critical / High / Medium by mean NDVI.
SEVERITY_CRITICAL_BELOW = 0.20
SEVERITY_HIGH_BELOW = 0.30
#: A pass that lost more than this share of the parcel to cloud is not a map (LI-1).
CLOUDY_ABOVE_PCT = 60
#: Smaller zones are a handful of pixels — noise at 10 m, not a patch (LI-8).
MIN_ZONE_HA = 0.1
#: Confirmation: this much below the rest of the parcel in the same pass …
CONTRAST_MIN = 0.15
#: … but only if enough of the parcel is outside the zone to compare against.
MIN_REST_SHARE = 0.2
#: Confirmation: or this much lower than the same ground on the previous pass.
DROP_MIN_PCT = 20
#: The previous pass must have seen at least half the zone for the drop to count.
PREV_COVERAGE_MIN = 0.5


# ---------------------------------------------------------------------------
# Rounding, as the Node API did it
# ---------------------------------------------------------------------------

def js_round(x: float) -> int:
    """JavaScript's Math.round: halves go up (towards +infinity)."""
    return math.floor(x + 0.5)


def r3(v: float | None) -> float | None:
    return None if v is None else js_round(v * 1000) / 1000


def r2(v: float | None) -> float | None:
    return None if v is None else js_round(v * 100) / 100


# ---------------------------------------------------------------------------
# Geometry
# ---------------------------------------------------------------------------

def inside_ring(x: float, y: float, ring: Sequence[Sequence[float]]) -> bool:
    """Ray-casting point-in-polygon on a planar ring (lon/lat is fine at parcel scale)."""
    inside = False
    j = len(ring) - 1
    for i in range(len(ring)):
        xi, yi = ring[i][0], ring[i][1]
        xj, yj = ring[j][0], ring[j][1]
        if (yi > y) != (yj > y) and x < ((xj - xi) * (y - yi)) / (yj - yi) + xi:
            inside = not inside
        j = i
    return inside


# ---------------------------------------------------------------------------
# Rules
# ---------------------------------------------------------------------------

def summarise_pixels(pixels: Sequence[Sequence[float | None]]) -> dict:
    """Parcel-level figures for one pass, from its [lon, lat, ndvi, ndmi] pixels."""
    if not pixels:
        return {"pixel_count": 0, "ndvi_mean": None, "ndvi_min": None, "ndvi_max": None,
                "ndmi_mean": None, "stressed_pct": None}
    total = 0.0
    lo = math.inf
    hi = -math.inf
    stressed = 0
    ndmi_sum = 0.0
    ndmi_count = 0
    for p in pixels:
        ndvi = p[2]
        ndmi = p[3] if len(p) > 3 else None
        total += ndvi
        lo = min(lo, ndvi)
        hi = max(hi, ndvi)
        if ndvi < STRESS_NDVI:
            stressed += 1
        if ndmi is not None:
            ndmi_sum += ndmi
            ndmi_count += 1
    return {
        "pixel_count": len(pixels),
        "ndvi_mean": r3(total / len(pixels)),
        "ndvi_min": r3(lo),
        "ndvi_max": r3(hi),
        "ndmi_mean": r3(ndmi_sum / ndmi_count) if ndmi_count else None,
        "stressed_pct": r2(stressed / len(pixels) * 100),
    }


def cloud_pct_for(pixel_count: int, area_m2: float, pixel_size: float) -> float:
    """Share of the parcel the pass could not see.

    Expected pixels come from the PostGIS area, so a cloud-masked pixel and a
    missing one count the same. Clamped: edge pixels make the count wobble a few
    percent either side of the true figure.
    """
    expected = area_m2 / (pixel_size * pixel_size)
    if expected <= 0:
        return 100
    return r2(min(100, max(0, (1 - pixel_count / expected) * 100)))


def severity_for(mean_ndvi: float) -> str:
    if mean_ndvi < SEVERITY_CRITICAL_BELOW:
        return "critical"
    if mean_ndvi < SEVERITY_HIGH_BELOW:
        return "high"
    return "medium"


def likely_cause(mean_ndvi: float, mean_ndmi: float | None, drop_pct: float | None) -> dict:
    """FE-3: "identifies the likely cause using NDVI threshold rules".

    Only what the two indices can actually support. NDMI separates dry canopy from
    the rest; a sharp fall with adequate moisture points at something attacking the
    crop; anything else is weak growth with several possible causes, and says so.
    None of these is a diagnosis — the task sends a person to look.
    """
    if mean_ndmi is not None and mean_ndmi < WATER_STRESS_NDMI and mean_ndvi < WATER_STRESS_NDVI:
        return {
            "cause": "water_stress",
            "explanation": f"Low canopy moisture (NDMI {mean_ndmi:.2f}) with sparse vegetation — "
                           "likely water stress. Check that irrigation is reaching this patch.",
        }
    if drop_pct is not None and drop_pct >= DROP_MIN_PCT:
        return {
            "cause": "rapid_decline",
            "explanation": f"Vegetation fell {js_round(drop_pct)}% since the last pass while moisture "
                           "is not low — check for pest or disease damage.",
        }
    return {
        "cause": "low_vigour",
        "explanation": "Persistently weak growth — possible nutrient deficiency, poor germination "
                       "or waterlogging.",
    }


def confirm_zone(mean_ndvi: float, rest_mean_ndvi: float | None, rest_share: float,
                 drop_pct: float | None, prev_acquired_on: str | None) -> dict:
    """ER10: is this cluster worth sending someone to?

    A field that is low everywhere — bare soil, a fresh sowing, a harvested
    stubble — is one huge "stressed" cluster every single week. Acting on that
    would bury the real anomalies, so a zone acts only if it stands out from the
    rest of the parcel, or fell since the previous pass.
    """
    reasons = []
    if rest_share >= MIN_REST_SHARE and rest_mean_ndvi is not None \
            and rest_mean_ndvi - mean_ndvi >= CONTRAST_MIN:
        reasons.append(f"NDVI {mean_ndvi:.2f} against {rest_mean_ndvi:.2f} in the rest of the parcel")
    if drop_pct is not None and drop_pct >= DROP_MIN_PCT:
        reasons.append(f"down {js_round(drop_pct)}% since the pass on {prev_acquired_on}")
    if reasons:
        return {"confirmed": True, "reason": f"Confirmed: {'; '.join(reasons)}."}

    if rest_share < MIN_REST_SHARE:
        # Too little of the parcel outside the zone to compare against. Saying "not
        # distinct" here would be false — on a real bare field the zone was 0.07
        # against 0.52, over just 5 of 425 pixels — so say what actually happened.
        # One decimal, so 19.76% is not printed as "20%, under the 20% threshold".
        if drop_pct is None:
            trend = "no earlier pass to compare"
        else:
            trend = (f"{'up' if drop_pct < 0 else 'down'} {abs(drop_pct):.1f}% since the pass on "
                     f"{prev_acquired_on}, under the {DROP_MIN_PCT}% that marks a sharp fall")
        return {
            "confirmed": False,
            "reason": f"Low across nearly the whole parcel, {trend} — consistent with bare soil, a recent "
                      "sowing or a harvest. Shown on the map; no task raised.",
        }
    # Say which comparison was possible: "no sharp drop since the last pass" on a
    # parcel's first pass claimed a comparison that never happened.
    trend = ("no earlier pass to compare with" if drop_pct is None
             else f"no sharp drop since the pass on {prev_acquired_on}")
    return {
        "confirmed": False,
        "reason": f"Not distinct from the rest of the parcel, and {trend}. Shown on the map; no task raised.",
    }
