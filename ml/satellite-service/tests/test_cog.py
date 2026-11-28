"""The COG reader, driven by TIFFs written byte by byte in sentinel2_fixtures.
Ported case for case from the Node API's satellite.earthsearch.test.js."""
from __future__ import annotations

import struct

import pytest

from app.imagery.cog import Cog, CogError
from app.imagery.http import Response
from tests.sentinel2_fixtures import FakeNet, write_tiff

URL = "https://example.test/B04.tif"


def value(c, r):
    return (c * 977 + r * 131 + 5) % 65536


def big():
    # 70 x 50 in 32 x 32 tiles: 3 x 2 tiles, the last column and row padded.
    return write_tiff(width=70, height=50, tile_w=32, tile_h=32, value=value)


def test_reads_16_bit_deflate_predictor_exactly_across_tile_edges():
    c = Cog(URL, FakeNet({URL: big()}))
    assert (c.width, c.height, c.tile_width, c.tiles_across) == (70, 50, 32, 3)
    at = [(0, 0), (31, 31), (32, 31), (31, 32), (69, 49), (45, 7), (64, 40)]
    assert c.sample(at) == [value(col, row) for col, row in at]


def test_reads_8_bit_and_uncompressed_files_too():
    v8 = lambda c, r: (c + 3 * r) % 256  # noqa: E731
    data = write_tiff(width=40, height=40, tile_w=16, tile_h=16, bits=8, value=v8, compression=1, predictor=1)
    c = Cog(URL, FakeNet({URL: data}))
    assert c.sample([(0, 0), (17, 33), (39, 39)]) == [v8(0, 0), v8(17, 33), v8(39, 39)]


def test_positions_outside_the_image_are_none_not_a_neighbours_value():
    c = Cog(URL, FakeNet({URL: big()}))
    assert c.sample([(-1, 0), (70, 0), (0, 50), (5, 5)]) == [None, None, None, value(5, 5)]


def test_fetches_only_the_tiles_it_needs_once_each():
    net = FakeNet({URL: big()})
    c = Cog(URL, net)
    header = len(net.log)
    c.sample([(1, 1), (2, 2), (40, 3)])
    c.sample([(3, 3), (41, 4)])
    assert len(net.log) - header == 2   # two tiles touched across both calls


def test_a_transient_5xx_is_retried_once_a_404_is_not():
    net = FakeNet({URL: big()})
    failures = {"n": 1}

    def flaky(url, **kw):
        if failures["n"] > 0:
            failures["n"] -= 1
            return Response(503, b"")
        return net(url, **kw)

    assert Cog(URL, flaky).sample([(5, 5)]) == [value(5, 5)]
    assert failures["n"] == 0

    missing = FakeNet({})
    with pytest.raises(CogError, match="HTTP 404"):
        Cog(URL, missing)
    assert len(missing.log) == 1


def test_refuses_what_it_cannot_decode_instead_of_returning_garbage():
    bad = bytearray(write_tiff(width=8, height=8, tile_w=8, tile_h=8, value=value, compression=1, predictor=1))
    struct.pack_into("<H", bad, 10 + 3 * 12 + 8, 3)   # compression tag -> CCITT
    with pytest.raises(CogError, match="compression 3 not supported"):
        Cog(URL, FakeNet({URL: bytes(bad)}))
