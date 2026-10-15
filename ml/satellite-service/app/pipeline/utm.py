"""WGS 84 <-> UTM, in plain Python.

DBSCAN measures distance in metres, so pixels are projected into the parcel's
UTM zone before clustering, and a cluster's centroid is projected back to
longitude/latitude — the point a manager is sent to.

Krüger's series as given in Karney (2011), "Transverse Mercator with an accuracy
of a few nanometers", truncated at n^3: good to under a millimetre within a zone,
and still to centimetres a few degrees outside it (a parcel near a zone edge).
A 10 m pixel needs centimetres. The tests check it against PostGIS ST_Transform.

Ported from the Node API's satellite.utm.js, which this service replaces.
"""
from __future__ import annotations

import math

_A_WGS84 = 6378137.0
_F_WGS84 = 1 / 298.257223563
_K0 = 0.9996
_E0 = 500000.0
_N0_SOUTH = 10000000.0

_n = _F_WGS84 / (2 - _F_WGS84)
_n2 = _n * _n
_n3 = _n2 * _n
_A = (_A_WGS84 / (1 + _n)) * (1 + _n2 / 4 + (_n2 * _n2) / 64)
_ALPHA = (_n / 2 - (2 * _n2) / 3 + (5 * _n3) / 16,
          (13 * _n2) / 48 - (3 * _n3) / 5,
          (61 * _n3) / 240)
_BETA = (_n / 2 - (2 * _n2) / 3 + (37 * _n3) / 96,
         _n2 / 48 + _n3 / 15,
         (17 * _n3) / 480)
_DELTA = (2 * _n - (2 * _n2) / 3 - 2 * _n3,
          (7 * _n2) / 3 - (8 * _n3) / 5,
          (56 * _n3) / 15)
_C = (2 * math.sqrt(_n)) / (1 + _n)

_RAD = math.pi / 180


def zone_of(srid: int) -> tuple[int, bool]:
    """EPSG 326zz / 327zz -> (zone, south). Raises for anything that is not WGS 84 UTM."""
    code = int(srid)
    if 32600 < code <= 32660:
        return code - 32600, False
    if 32700 < code <= 32760:
        return code - 32700, True
    raise ValueError(f"EPSG:{srid} is not a WGS 84 UTM zone")


def srid_for(lon: float, lat: float) -> int:
    """The WGS 84 / UTM EPSG code for a point. Pakistan spans 32641-32643."""
    zone = int((lon + 180) // 6) + 1
    return (32600 if lat >= 0 else 32700) + zone


def _central_meridian(zone: int) -> float:
    return (zone * 6 - 183) * _RAD


def forward(lon: float, lat: float, srid: int) -> tuple[float, float]:
    """(lon, lat) in degrees -> (easting, northing) in metres, in the given UTM EPSG."""
    zone, south = zone_of(srid)
    phi = lat * _RAD
    d_lambda = lon * _RAD - _central_meridian(zone)

    t = math.sinh(math.atanh(math.sin(phi)) - _C * math.atanh(_C * math.sin(phi)))
    xi_p = math.atan(t / math.cos(d_lambda))
    eta_p = math.atanh(math.sin(d_lambda) / math.sqrt(1 + t * t))

    e = eta_p
    nn = xi_p
    for j in range(1, 4):
        e += _ALPHA[j - 1] * math.cos(2 * j * xi_p) * math.sinh(2 * j * eta_p)
        nn += _ALPHA[j - 1] * math.sin(2 * j * xi_p) * math.cosh(2 * j * eta_p)
    return _E0 + _K0 * _A * e, (_N0_SOUTH if south else 0.0) + _K0 * _A * nn


def inverse(easting: float, northing: float, srid: int) -> tuple[float, float]:
    """(easting, northing) in metres in the given UTM EPSG -> (lon, lat) in degrees."""
    zone, south = zone_of(srid)
    xi = (northing - (_N0_SOUTH if south else 0.0)) / (_K0 * _A)
    eta = (easting - _E0) / (_K0 * _A)

    xi_p = xi
    eta_p = eta
    for j in range(1, 4):
        xi_p -= _BETA[j - 1] * math.sin(2 * j * xi) * math.cosh(2 * j * eta)
        eta_p -= _BETA[j - 1] * math.cos(2 * j * xi) * math.sinh(2 * j * eta)
    chi = math.asin(math.sin(xi_p) / math.cosh(eta_p))
    phi = chi
    for j in range(1, 4):
        phi += _DELTA[j - 1] * math.sin(2 * j * chi)
    lam = _central_meridian(zone) + math.atan(math.sinh(eta_p) / math.cos(xi_p))
    return lam / _RAD, phi / _RAD
