"""Synthetic Sentinel-2 for tests: COG files, STAC items and a fake `fetch`.

Written independently of the reader under test (app/imagery/cog.py), so a bug in
one is not mirrored in the other. Pixel values are a function of ground position
in UTM metres, so a test can say "this 80 m square is stressed" and then check
where the stressed pixels came out in longitude and latitude.

Ported from the Node API's tests/fixtures/sentinel2.js.
"""
from __future__ import annotations

import json
import math
import re
import struct
import zlib

from app.imagery.http import Response
from app.pipeline import utm


def write_tiff(*, width, height, tile_w, tile_h, value, bits=16, predictor=2, compression=8):
    """A tiled, little-endian TIFF. Tiles are padded past the image edge, as real
    writers do. Deflate + horizontal predictor by default: what Sentinel-2 COGs use."""
    across = -(-width // tile_w)
    down = -(-height // tile_h)
    mod = 2 ** bits
    tiles = []
    for ty in range(down):
        for tx in range(across):
            v = []
            for r in range(tile_h):
                for c in range(tile_w):
                    col, row = tx * tile_w + c, ty * tile_h + r
                    v.append(value(col, row) if col < width and row < height else 0)
            if predictor == 2:
                for r in range(tile_h):
                    for c in range(tile_w - 1, 0, -1):
                        i = r * tile_w + c
                        v[i] = (v[i] - v[i - 1]) % mod
            raw = struct.pack(f"<{len(v)}{'H' if bits == 16 else 'B'}", *v)
            tiles.append(zlib.compress(raw) if compression == 8 else raw)

    short = lambda tag, x: {"tag": tag, "type": 3, "values": [x]}  # noqa: E731
    tags = sorted([
        short(256, width), short(257, height), short(258, bits), short(259, compression),
        short(277, 1), short(317, predictor), short(322, tile_w), short(323, tile_h),
        {"tag": 324, "type": 4, "values": None}, {"tag": 325, "type": 4, "values": [len(t) for t in tiles]},
        short(339, 1),
    ], key=lambda t: t["tag"])

    ifd_size = 2 + len(tags) * 12 + 4
    data_start = 8 + ifd_size + 2 * len(tiles) * 4
    offsets, at = [], data_start
    for t in tiles:
        offsets.append(at)
        at += len(t)
    next(t for t in tags if t["tag"] == 324)["values"] = offsets

    head = bytearray(data_start)
    head[0:2] = b"II"
    struct.pack_into("<HI", head, 2, 42, 8)
    struct.pack_into("<H", head, 8, len(tags))
    array_at = 8 + ifd_size
    for i, t in enumerate(tags):
        e = 10 + i * 12
        struct.pack_into("<HHI", head, e, t["tag"], t["type"], len(t["values"]))
        if len(t["values"]) == 1:
            struct.pack_into("<H" if t["type"] == 3 else "<I", head, e + 8, t["values"][0])
        else:
            struct.pack_into("<I", head, e + 8, array_at)
            for x in t["values"]:
                struct.pack_into("<I", head, array_at, x)
                array_at += 4
    return bytes(head) + b"".join(tiles)


class FakeNet:
    """A `fetch` over in-memory files and JSON endpoints, honouring Range, logging calls."""

    def __init__(self, files=None, json_routes=None):
        self.files = files or {}
        self.json_routes = json_routes or {}
        self.log = []

    def __call__(self, url, *, method="GET", headers=None, body=None, timeout=None):
        rng = (headers or {}).get("Range")
        self.log.append({"url": url, "range": rng, "body": json.loads(body) if body else None})
        if url in self.json_routes:
            route = self.json_routes[url]
            payload = route(json.loads(body) if body else {}) if callable(route) else route
            return Response(200, json.dumps(payload).encode())
        data = self.files.get(url)
        if data is None:
            return Response(404, b"")
        m = re.search(r"bytes=(\d+)-(\d+)", rng or "")
        if m:
            return Response(206, data[int(m.group(1)):int(m.group(2)) + 1])
        return Response(200, data)


BAND_RES = {"red": 10, "nir": 10, "nir08": 20, "swir16": 20, "scl": 20}


def make_item(*, id, datetime, ring, value, epsg=32643, applied=True, cloud=5,
              host="https://cogs.example.test"):
    """One Sentinel-2 tile over `ring`: a STAC item plus its five band files.

    `value(band, easting, northing)` gives the DN at each pixel centre. The tile is
    the ring's bounding box plus a 200 m margin, aligned to 20 m like a real tile,
    so the 10 m and 20 m grids share edges.
    """
    pts = [utm.forward(lon, lat, epsg) for lon, lat in ring]
    x0 = math.floor((min(p[0] for p in pts) - 200) / 20) * 20
    y0 = math.ceil((max(p[1] for p in pts) + 200) / 20) * 20
    width_m = math.ceil((max(p[0] for p in pts) + 200 - x0) / 20) * 20
    height_m = math.ceil((y0 - min(p[1] for p in pts) + 200) / 20) * 20

    files, assets = {}, {}
    for band, res in BAND_RES.items():
        href = f"{host}/{id}/{band}.tif"
        files[href] = write_tiff(
            width=width_m // res, height=height_m // res, tile_w=32, tile_h=32,
            bits=8 if band == "scl" else 16,
            value=lambda c, r, band=band, res=res: value(band, x0 + (c + 0.5) * res, y0 - (r + 0.5) * res))
        assets[band] = {"href": href, "proj:transform": [res, 0, x0, 0, -res, y0],
                        "raster:bands": [{} if band == "scl" else {"scale": 0.0001, "offset": -0.1}]}
    item = {"id": id, "properties": {"datetime": datetime, "proj:epsg": epsg, "eo:cloud_cover": cloud,
                                     "earthsearch:boa_offset_applied": applied},
            "assets": assets}
    return {"item": item, "files": files}


SEARCH_URL = "https://stac.example.test/search"


def fake_earth_search(made):
    """A FakeNet serving one STAC search (all items, one page) and their files."""
    files = {}
    for m in made:
        files.update(m["files"])
    return FakeNet(files, {SEARCH_URL: {"type": "FeatureCollection",
                                        "features": [m["item"] for m in made], "links": []}})
