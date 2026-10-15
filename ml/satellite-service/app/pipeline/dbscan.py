"""The stress-zone model: DBSCAN over a field's weak pixels (strategy step 5).

Input is the pixels left after the healthy ones were removed (step 4), as
[lon, lat, ndvi, ndmi]. Output is clusters of neighbouring weak pixels, each with
its centroid — the point a manager is sent to — and its mean indices.

DBSCAN, not a trained network. It needs no labelled data, which Pakistan's fields
do not have, and every decision it makes can be explained in one sentence: "these
pixels are weak and touch each other". The SRS's U-Net autoencoder would need
thousands of labelled anomaly patches to train.

Distances are in metres: pixels are projected into the parcel's UTM zone first,
so `eps` means the same thing anywhere in Pakistan. With eps = 1.5 x pixel size a
pixel reaches its eight neighbours (diagonals are 1.41 x away) and nothing
further, so a cluster is one contiguous patch.

The tests check this against PostGIS ST_ClusterDBSCAN on the same points: the two
must agree on every noise point and on the partition of every core point.
"""
from __future__ import annotations

from collections import defaultdict
from typing import Sequence

from app.pipeline import utm

# Bump when anything below changes what a cluster is. The Node API stores it on
# every zone, so a drawn zone can always be traced to the model that drew it.
MODEL_VERSION = "dbscan-py-v1"

EPS_PIXELS = 1.5   # neighbour distance, as a multiple of the pixel size
MIN_POINTS = 4     # a core pixel needs this many weak pixels within eps, itself included (as PostGIS counts)

NOISE = -1
_UNVISITED = -2


def dbscan(points: Sequence[Sequence[float]], eps: float, min_points: int) -> list[int]:
    """Plain DBSCAN on planar points [x, y] in metres.

    Returns one label per point: 0..k-1 for a cluster, -1 for noise.
    """
    n = len(points)
    if n == 0:
        return []
    labels = [_UNVISITED] * n
    eps2 = eps * eps

    # Spatial hash with eps-sized cells: a neighbour can only be in the 3 x 3
    # cells around a point, so 5,000 pixels is not 25 million comparisons.
    cells: dict[tuple[int, int], list[int]] = defaultdict(list)
    for i, p in enumerate(points):
        cells[(int(p[0] // eps), int(p[1] // eps))].append(i)

    def neighbours(i: int) -> list[int]:
        px, py = points[i][0], points[i][1]
        cx, cy = int(px // eps), int(py // eps)
        out = []
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for j in cells.get((cx + dx, cy + dy), ()):
                    ddx = points[j][0] - px
                    ddy = points[j][1] - py
                    if ddx * ddx + ddy * ddy <= eps2:
                        out.append(j)  # includes i itself
        return out

    cluster_id = 0
    for i in range(n):
        if labels[i] != _UNVISITED:
            continue
        seeds = neighbours(i)
        if len(seeds) < min_points:
            labels[i] = NOISE
            continue

        labels[i] = cluster_id
        queue = list(seeds)
        q = 0
        while q < len(queue):
            j = queue[q]
            q += 1
            if labels[j] == NOISE:
                labels[j] = cluster_id  # noise reached by a core: a border point
            if labels[j] != _UNVISITED:
                continue
            labels[j] = cluster_id
            more = neighbours(j)
            if len(more) >= min_points:
                queue.extend(more)
        cluster_id += 1
    return labels


def _mean(values: list[float]) -> float:
    return sum(values) / len(values)


def cluster(pixels: Sequence[Sequence[float | None]], *, srid: int, pixel_size: float,
            eps_pixels: float = EPS_PIXELS, min_points: int = MIN_POINTS) -> dict:
    """Run the model on weak pixels [lon, lat, ndvi, ndmi].

    Clusters come back worst first: lowest mean NDVI, then largest. `indices`
    point back into `pixels`, so the caller keeps its own pixel data and nothing
    is matched up by coordinate.
    """
    eps = eps_pixels * pixel_size
    metres = [utm.forward(p[0], p[1], srid) for p in pixels]
    labels = dbscan(metres, eps, min_points)

    groups: dict[int, list[int]] = defaultdict(list)
    for i, label in enumerate(labels):
        if label >= 0:
            groups[label].append(i)

    clusters = []
    for idx in groups.values():
        # Centroid in metres, then back to lon/lat: the middle of the patch on the
        # ground, which is where the manager is sent.
        lng, lat = utm.inverse(_mean([metres[i][0] for i in idx]),
                               _mean([metres[i][1] for i in idx]), srid)
        ndmis = [pixels[i][3] for i in idx if len(pixels[i]) > 3 and pixels[i][3] is not None]
        clusters.append({
            "indices": idx,
            "pixel_count": len(idx),
            "centroid": {"lat": lat, "lng": lng},
            "mean_ndvi": _mean([pixels[i][2] for i in idx]),
            "mean_ndmi": _mean(ndmis) if ndmis else None,
        })
    clusters.sort(key=lambda c: (c["mean_ndvi"], -c["pixel_count"]))

    return {
        "model": MODEL_VERSION,
        "params": {"eps_m": eps, "min_points": min_points, "eps_pixels": eps_pixels},
        "clusters": clusters,
        "noise": sum(1 for label in labels if label == NOISE),
    }
