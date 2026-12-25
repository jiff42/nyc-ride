"""Shared constants and helpers for the NYC Ride map pipeline.

World frame: x = UTM18N easting - origin, z = -(northing - origin), y = metres NAVD88.
Inside the pipeline 2D geometry is kept as (x, z) so that it matches Godot directly.
"""
import json
import os
from pathlib import Path

import numpy as np
from pyproj import Transformer

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
CACHE = Path(os.environ.get("NYC_CACHE", HERE / "cache"))
BUILD = Path(os.environ.get("NYC_BUILD", HERE / "build"))
WORLD = ROOT / "game" / "world"
DATA = WORLD / "data"
for _p in (CACHE, BUILD, DATA):
    _p.mkdir(parents=True, exist_ok=True)

ORIGIN_LAT, ORIGIN_LON = 40.76807, -73.98193
_fwd = Transformer.from_crs(4326, 32618, always_xy=True)
_inv = Transformer.from_crs(32618, 4326, always_xy=True)
E0, N0 = _fwd.transform(ORIGIN_LON, ORIGIN_LAT)
CHUNK = 256.0
FT = 0.3048006096


def ll2w(lon, lat):
    e, n = _fwd.transform(lon, lat)
    return np.asarray(e) - E0, -(np.asarray(n) - N0)


def w2ll(x, z):
    return _inv.transform(np.asarray(x) + E0, N0 - np.asarray(z))


# Playable area, lon/lat corners (33rd St to 75th St, Hudson to a little past Park Avenue).
AREA_LL = [
    (-74.0100, 40.7580),   # Hudson off W 33rd
    (-73.9795, 40.7453),   # E 33rd, just past Park Ave
    (-73.9595, 40.7727),   # E 75th, just past Park Ave
    (-73.9905, 40.7858),   # Hudson off W 75th
]
FETCH_BOX = (-74.0140, 40.7410, -73.9550, 40.7900)     # detailed layers
SKYLINE_BOX = (-74.0300, 40.6990, -73.9300, 40.8200)   # tall buildings only


def load_json(name):
    with open(CACHE / name) as f:
        return json.load(f)
