"""Just enough of a Cloud-Optimised GeoTIFF reader to sample Sentinel-2 bands.

A Sentinel-2 band is a 100-250 MB file; a parcel is a few dozen pixels of it. A COG
is laid out so a client can fetch the directory with one HTTP range request and
then only the tiles it needs, which is what this does.

Scope, deliberately narrow — what the Sentinel-2 L2A COGs on AWS actually are:
classic little-endian TIFF, tiled, one sample per pixel, unsigned 8 or 16 bit,
Deflate or uncompressed, predictor none or horizontal. Anything else is refused by
name rather than decoded wrongly; the georeferencing comes from the STAC item, not
from GeoTIFF tags. Python's own zlib and urllib, no new dependency.

Ported from the Node API's satellite.cog.js.
"""
from __future__ import annotations

import struct
import sys
import zlib
from array import array
from itertools import accumulate

from app.imagery import http

# A Sentinel-2 COG's first directory and tile tables sit in the first ~3 KB;
# anything that does not fit is fetched separately.
HEADER_BYTES = 16384
# Per request: a fixed allowance for latency plus the size at a floor of 16 KB/s.
# From Pakistan a 2 MB tile from us-west-2 measured ~12 s at ~170 KB/s.
TIMEOUT_BASE_S = 30.0
TIMEOUT_BYTES_PER_S = 16000
RETRIES = 1

TAG = {"width": 256, "height": 257, "bits_per_sample": 258, "compression": 259,
       "samples_per_pixel": 277, "predictor": 317, "tile_width": 322, "tile_height": 323,
       "tile_offsets": 324, "tile_byte_counts": 325, "sample_format": 339}
# TIFF field type -> (byte size, struct code). Only the integer types a COG directory uses.
TYPES = {1: (1, "B"), 3: (2, "H"), 4: (4, "I"), 16: (8, "Q")}
DEFLATE = {8, 32946}


class CogError(Exception):
    pass


def read_range(url: str, start: int, length: int, fetch=http.fetch, attempt: int = 0) -> bytes:
    """One HTTP range read. Accepts a server that ignores Range and sends it all.

    Retried once on a network error, a timeout or a 5xx — a dropped connection
    halfway through a run should not cost the parcel a six-hour wait for its retry.
    A 4xx is not retried: the file is not there, and asking again will not help.
    """
    try:
        res = fetch(url, headers={"Range": f"bytes={start}-{start + length - 1}"},
                    timeout=TIMEOUT_BASE_S + length / TIMEOUT_BYTES_PER_S)
        if res.status >= 500:
            raise CogError(f"HTTP {res.status} reading {url}")
    except Exception:  # noqa: BLE001 - network error or 5xx: retry once
        if attempt < RETRIES:
            return read_range(url, start, length, fetch, attempt + 1)
        raise
    if res.status not in (200, 206):
        raise CogError(f"HTTP {res.status} reading {url}")
    return res.body[start:start + length] if res.status == 200 else res.body


def _entry_values(entry: dict, buf: bytes, url: str, fetch) -> list[int]:
    if entry["type"] not in TYPES:
        raise CogError(f"unsupported TIFF field type {entry['type']}")
    size, code = TYPES[entry["type"]]
    nbytes = size * entry["count"]
    if nbytes <= 4:
        src, at = buf, entry["at"] + 8
    else:
        offset = struct.unpack_from("<I", buf, entry["at"] + 8)[0]
        if offset + nbytes <= len(buf):
            src, at = buf, offset
        else:
            src, at = read_range(url, offset, nbytes, fetch), 0
    return list(struct.unpack_from(f"<{entry['count']}{code}", src, at))


class Cog:
    """An open COG: its first (full-resolution) directory and a tile cache, so one
    handle per file means each tile is fetched once however many pixels touch it."""

    def __init__(self, url: str, fetch=http.fetch):
        self.url = url
        self.fetch = fetch
        buf = read_range(url, 0, HEADER_BYTES, fetch)
        if len(buf) < 8:
            raise CogError(f"not a TIFF: {url}")
        if buf[:2] != b"II":
            raise CogError("big-endian TIFF not supported")
        magic = struct.unpack_from("<H", buf, 2)[0]
        if magic == 43:
            raise CogError("BigTIFF not supported")
        if magic != 42:
            raise CogError(f"not a TIFF: {url}")

        ifd = struct.unpack_from("<I", buf, 4)[0]
        if ifd + 2 > len(buf):
            raise CogError("image directory is not in the file header")
        count = struct.unpack_from("<H", buf, ifd)[0]
        if ifd + 2 + count * 12 > len(buf):
            raise CogError("image directory is not in the file header")
        entries = {}
        for i in range(count):
            at = ifd + 2 + i * 12
            tag, typ, n = struct.unpack_from("<HHI", buf, at)
            entries[tag] = {"at": at, "type": typ, "count": n}

        def get(name, fallback=None):
            entry = entries.get(TAG[name])
            if entry is None:
                if fallback is None:
                    raise CogError(f"TIFF has no {name} tag (not tiled?)")
                return [fallback]
            return _entry_values(entry, buf, url, fetch)

        self.width = get("width")[0]
        self.height = get("height")[0]
        self.bits = get("bits_per_sample")[0]
        self.compression = get("compression", 1)[0]
        samples = get("samples_per_pixel", 1)[0]
        self.predictor = get("predictor", 1)[0]
        sample_format = get("sample_format", 1)[0]
        self.tile_width = get("tile_width")[0]
        self.tile_height = get("tile_height")[0]

        if samples != 1:
            raise CogError(f"{samples} samples per pixel not supported")
        if sample_format != 1:
            raise CogError(f"sample format {sample_format} not supported")
        if self.bits not in (8, 16):
            raise CogError(f"{self.bits}-bit samples not supported")
        if self.compression != 1 and self.compression not in DEFLATE:
            raise CogError(f"compression {self.compression} not supported")
        if self.predictor not in (1, 2):
            raise CogError(f"predictor {self.predictor} not supported")

        self.tiles_across = -(-self.width // self.tile_width)
        self.tile_offsets = get("tile_offsets")
        self.tile_byte_counts = get("tile_byte_counts")
        self._tiles: dict[int, array | None] = {}

    def _decode(self, raw: bytes) -> array:
        """Decompress one tile and undo the horizontal predictor."""
        data = zlib.decompress(raw) if self.compression in DEFLATE else raw
        n = self.tile_width * self.tile_height
        expected = n * (self.bits // 8)
        if len(data) < expected:
            raise CogError(f"tile decoded to {len(data)} bytes, expected {expected}")
        values = array("H" if self.bits == 16 else "B")
        values.frombytes(data[:expected])
        if self.bits == 16 and sys.byteorder == "big":
            values.byteswap()
        if self.predictor == 2:
            # Each sample was stored as the difference from its left neighbour;
            # wrap modulo 2^bits exactly as the encoder did.
            mask = (1 << self.bits) - 1
            w = self.tile_width
            out = array(values.typecode)
            for row in range(self.tile_height):
                out.extend(accumulate(values[row * w:(row + 1) * w], lambda a, b: (a + b) & mask))
            values = out
        return values

    def _tile(self, index: int):
        if index not in self._tiles:
            length = self.tile_byte_counts[index]
            # A zero-length tile is an all-nodata tile the writer chose not to store.
            # A failed fetch raises before caching, so it is not remembered as a failure.
            self._tiles[index] = None if not length else self._decode(
                read_range(self.url, self.tile_offsets[index], length, self.fetch))
        return self._tiles[index]

    def sample(self, positions: list[tuple[int, int]]) -> list[int | None]:
        """Raw values at integer (col, row) positions of the full-resolution image.
        Positions outside the image, or in an unstored tile, come back as None."""
        out = []
        for col, row in positions:
            if col < 0 or row < 0 or col >= self.width or row >= self.height:
                out.append(None)
                continue
            t = (row // self.tile_height) * self.tiles_across + (col // self.tile_width)
            values = self._tile(t)
            out.append(None if values is None
                       else values[(row % self.tile_height) * self.tile_width + (col % self.tile_width)])
        return out
