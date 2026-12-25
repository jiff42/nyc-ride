"""Turn layers, marks, buildings and props into raw per-chunk files for bake_chunks.gd.

    python chunks.py [--only="cx,cz cx,cz"] [-j N]
"""
import argparse
import json
import multiprocessing as mp
import pickle
import time

import numpy as np
import shapely
from shapely.geometry import box

from common import BUILD, CHUNK
from ground import Ground

RAW = BUILD / "raw"


def write_pack(path, surfaces, extra):
    """JSON header line followed by raw little-endian arrays."""
    head, blobs, off = {"surfaces": [], **extra}, [], 0

    def put(a, dt):
        nonlocal off
        b = np.ascontiguousarray(a, dt).tobytes()
        blobs.append(b)
        r = [off, len(b)]
        off += len(b)
        return r
    for s in surfaces:
        h = {"name": s["name"], "mesh": s.get("mesh", s["name"]), "n": len(s["pos"])}
        for k in ("pos", "nrm", "uv", "uv2", "color", "custom0", "custom1"):
            if s.get(k) is not None:
                h[k] = put(s[k], "<f4")
        h["idx"] = put(s["idx"], "<i4")
        head["surfaces"].append(h)
    for k, (a, dt) in extra.get("_arrays", {}).items():
        head[k] = put(a, dt)
    head.pop("_arrays", None)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        f.write(json.dumps(head).encode() + b"\n")
        for b in blobs:
            f.write(b)


class Marks:
    def __init__(self, marks):
        self.poly = shapely.polygons([shapely.linearrings(m[0]) for m in marks])
        self.o = np.array([m[1] for m in marks])
        self.d = np.array([m[2] for m in marks])
        self.par = np.array([(m[3], m[6], m[7], m[5]) for m in marks])
        self.col = np.array([m[4] for m in marks])
        bad = ~shapely.is_valid(self.poly)
        self.poly[bad] = shapely.convex_hull(self.poly[bad])
        self.tree = shapely.STRtree(self.poly)

    def drape(self, rtri, x0, z0):
        """Clip marks to road triangles so they are exactly coplanar with the road."""
        if not len(rtri):
            return None
        tp = shapely.polygons(np.concatenate([rtri[:, :, :2], rtri[:, :1, :2]], 1))
        ti, mi = self.tree.query(tp, predicate="intersects")
        if not len(ti):
            return None
        o = np.argsort(self.par[mi, 3] == 2, kind="stable")[::-1]   # wear strips first
        k = self.par[mi, 3]
        prio = np.select([k == 2, k == 3, k == 6, k == 7, (k == 0) | (k == 1)], [0, 1, 2, 3, 4], 5)
        o = np.lexsort((mi, prio))
        ti, mi = ti[o], mi[o]
        g = shapely.intersection(self.poly[mi], tp[ti])
        parts, pi = shapely.get_parts(g, return_index=True)
        ok = (shapely.get_type_id(parts) == 3) & (shapely.area(parts) > 2e-4)
        parts, pi = parts[ok], pi[ok]
        c, ci = shapely.get_coordinates(shapely.get_exterior_ring(parts), return_index=True)
        last = np.r_[ci[1:] != ci[:-1], True]
        c, ci = c[~last], ci[~last]
        cnt = np.bincount(ci, minlength=len(parts))
        st = np.r_[0, np.cumsum(cnt)[:-1]]
        t, m = ti[pi[ci]], mi[pi[ci]]
        A, B, C = rtri[t, 0], rtri[t, 1], rtri[t, 2]
        n = np.cross(B - A, C - A)
        y = A[:, 2] - (n[:, 0] * (c[:, 0] - A[:, 0]) + n[:, 1] * (c[:, 1] - A[:, 1])) / n[:, 2]
        nn = np.column_stack([n[:, 0], n[:, 2], n[:, 1]])
        nn *= np.sign(nn[:, 1:2])
        nn /= np.linalg.norm(nn, axis=1, keepdims=True)
        r = c - self.o[m]
        d = self.d[m]
        uv = np.column_stack([r[:, 0] * d[:, 1] - r[:, 1] * d[:, 0], (r * d).sum(1)])
        idx = []
        for k in range(1, cnt.max() - 1):
            s = st[cnt > k + 1]
            idx.append(np.column_stack([s, s + k, s + k + 1]))
        # keep paint order: sort triangles by their part
        idx = np.concatenate(idx)
        idx = idx[np.argsort(ci[idx[:, 0]], kind="stable")]
        a, b, e = c[idx[:, 0]], c[idx[:, 1]], c[idx[:, 2]]
        fl = (b[:, 0] - a[:, 0]) * (e[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (e[:, 0] - a[:, 0]) < 0
        idx[fl] = idx[fl][:, [0, 2, 1]]
        p = self.par[m]
        return dict(name="marks", pos=np.column_stack([c[:, 0] - x0, y, c[:, 1] - z0]), nrm=nn, uv=uv, uv2=p[:, :2],
                    color=np.column_stack([self.col[m], p[:, 3] / 255.0]), idx=idx)


W = {}


def init():
    t0 = time.time()
    W["ground"] = Ground()
    t1 = time.time()
    with open(BUILD / "roads.pkl", "rb") as f:
        W["marks"] = Marks(pickle.load(f)["marks"])
    t2 = time.time()
    try:
        from buildings import Buildings
        W["bld"] = Buildings()
    except ImportError:
        pass
    t3 = time.time()
    try:
        from props import Props
        W["props"] = Props()
    except ImportError:
        pass
    print(f"init: ground={t1-t0:.2f}s marks={t2-t1:.2f}s bld={t3-t2:.2f}s", flush=True)


def one(c):
    cx, cz = c
    t = time.time()
    x0, z0 = cx * CHUNK, cz * CHUNK
    r = W["ground"].build(cx, cz)
    tg = time.time()
    S = []
    if "pos" in r:
        m = r["mat"].astype(np.float32)
        S.append(dict(name="ground", pos=r["pos"], nrm=r["nrm"], color=np.column_stack([m / 255, m * 0, m * 0, m * 0 + 1]), idx=r["idx"]))
    if "wpos" in r:
        n = len(r["wpos"])
        S.append(dict(name="water", pos=r["wpos"], nrm=np.tile([0, 1.0, 0], (n, 1)), color=np.column_stack([r["wriver"]] * 3 + [np.ones(n)]), idx=r["widx"]))
    mk = W["marks"].drape(r["rtri"], x0, z0)
    if mk:
        S.append(mk)
    tm = time.time()
    extra = {"cx": cx, "cz": cz, "_arrays": {}}
    if "col" in r:
        extra["_arrays"]["col"] = (r["col"], "<f4")
    if "bld" in W:
        W["bld"].add(cx, cz, S, extra)
    tb = time.time()
    if "props" in W:
        W["props"].add(cx, cz, S, extra)
    write_pack(RAW / f"c_{cx}_{cz}.bin", S, extra)
    return c, {s["name"]: len(s["idx"]) for s in S}, f"g={tg-t:.2f}s m={tm-tg:.2f}s b={tb-tm:.2f}s tot={time.time()-t:.2f}s"


def all_chunks():
    with open(BUILD / "layers.pkl", "rb") as f:
        a = pickle.load(f)["area"]
    x0, z0, x1, z1 = a.bounds
    return [(i, j) for i in range(int(x0 // CHUNK), int(x1 // CHUNK) + 1) for j in range(int(z0 // CHUNK), int(z1 // CHUNK) + 1)
            if a.intersects(box(i * CHUNK, j * CHUNK, (i + 1) * CHUNK, (j + 1) * CHUNK))]


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", help="space separated cx,cz pairs in one string")
    ap.add_argument("-j", type=int, default=3)
    ap.add_argument("--rebuild-buildings", action="store_true")
    a = ap.parse_args()
    cs = [tuple(map(int, s.split(","))) for s in a.only.split()] if a.only else all_chunks()
    t = time.time()
    try:
        from buildings import Buildings
        Buildings(rebuild=a.rebuild_buildings)
    except ImportError:
        pass
    if len(cs) < 3 or a.j == 1:
        init()
        it = map(one, cs)
        for r in it:
            print(*r, flush=True)
    else:
        with mp.Pool(a.j, init) as p:
            for r in p.imap_unordered(one, cs):
                print(*r, flush=True)
    print(len(cs), "chunks", round(time.time() - t, 2), "s")
