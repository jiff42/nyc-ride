"""Reduce the big raw downloads to small intermediates in tools/map/build.

  dem.npy          1 m bare-earth grid in world axes (row = z, col = x), metres
  gml.pkl          per-building roof and wall polygons from the NYC 3D building model
"""
import io
import pickle
import sys
import zipfile

import numpy as np
import rasterio
from pyproj import Transformer
from rasterio.merge import merge
from scipy import ndimage

from common import BUILD, CACHE, E0, N0, ll2w, FETCH_BOX, SKYLINE_BOX

# DEM window in world metres
DX0, DZ0, DX1, DZ1 = -2600, -2500, 2400, 3000


def dem():
    srcs = [rasterio.open(CACHE / "dem_a.tif"), rasterio.open(CACHE / "dem_b.tif")]
    print([(s.crs, s.bounds, s.res, s.nodata) for s in srcs])
    b = (E0 + DX0, N0 - DZ1, E0 + DX1, N0 - DZ0)
    a, _ = merge(srcs, bounds=b, res=1.0, nodata=-9999, resampling=rasterio.enums.Resampling.bilinear)
    a = a[0].astype(np.float32)
    bad = a < -100
    print("dem", a.shape, "nodata", bad.mean(), a[~bad].min(), a[~bad].max())
    idx = ndimage.distance_transform_edt(bad, return_distances=False, return_indices=True)
    a = a[tuple(idx)]
    np.save(BUILD / "dem.npy", a)


def gml():
    t = Transformer.from_crs(2263, 32618, always_xy=True)
    x0, z1 = ll2w(FETCH_BOX[0], FETCH_BOX[1])
    x1, z0 = ll2w(FETCH_BOX[2], FETCH_BOX[3])
    sx0, sz1 = ll2w(SKYLINE_BOX[0], SKYLINE_BOX[1])
    sx1, sz0 = ll2w(SKYLINE_BOX[2], SKYLINE_BOX[3])
    out = {}
    zf = zipfile.ZipFile(CACHE / "citygml.zip")
    for name in zf.namelist():
        if not name.endswith(".gml"):
            continue
        with zf.open(name) as raw:
            f = io.TextIOWrapper(raw, "utf-8", errors="replace")
            head = "".join(next(f) for _ in range(9))
            lo = [float(v) for v in head.split("lowerCorner>")[1].split("<")[0].split()]
            hi = [float(v) for v in head.split("upperCorner>")[1].split("<")[0].split()]
            e, n = t.transform([lo[0], hi[0]], [lo[1], hi[1]])
            if e[1] - E0 < sx0 or e[0] - E0 > sx1 or -(n[1] - N0) > sz1 or -(n[0] - N0) < sz0:
                print("skip", name)
                continue
            cur, kind, binid, want, inner, kept, seen = None, None, None, None, False, 0, 0

            def finish(polys, binid):
                nonlocal kept
                if not polys:
                    return
                sizes = [len(p[2]) for p in polys]
                pts = np.concatenate([p[2] for p in polys])
                ee, nn = t.transform(pts[:, 0], pts[:, 1])
                w = np.column_stack([ee - E0, pts[:, 2] * 0.3048006096, -(nn - N0)])
                c = w.mean(0)
                hgt = w[:, 1].max() - w[:, 1].min()
                near = x0 < c[0] < x1 and z0 < c[2] < z1
                far = hgt > 55 and sx0 < c[0] < sx1 and sz0 < c[2] < sz1
                if not (near or far):
                    return
                rings, o = [], 0
                for (k, inn, _), s in zip(polys, sizes):
                    rings.append((k, inn, w[o:o + s].astype(np.float32)))
                    o += s
                out.setdefault(binid, []).extend(rings)
                kept += 1

            for line in f:
                if line.startswith("<gml:posList>"):
                    a = np.array(line[13:line.index("</")].split(), dtype=np.float64).reshape(-1, 3)
                    cur.append((kind, inner, a))
                elif line.startswith("<bldg:Building "):
                    cur, binid, seen = [], None, seen + 1
                elif line.startswith("</bldg:Building>"):
                    finish(cur, binid)
                elif line.startswith("<bldg:RoofSurface"):
                    kind = "R"
                elif line.startswith("<bldg:WallSurface"):
                    kind = "W"
                elif line.startswith("<bldg:GroundSurface"):
                    kind = "G"
                elif line.startswith("<gml:interior"):
                    inner = True
                elif line.startswith("<gml:exterior"):
                    inner = False
                elif line.startswith('<gen:stringAttribute name="BIN"'):
                    want = True
                elif want and line.startswith("<gen:value>"):
                    binid = line[11:line.index("</")]
                    want = False
            print(name, "seen", seen, "kept", kept, flush=True)
    with open(BUILD / "gml.pkl", "wb") as f:
        pickle.dump(out, f, protocol=5)
    print("buildings", len(out))


if __name__ == "__main__":
    what = sys.argv[1:] or ["dem", "gml"]
    for w in what:
        globals()[w]()
