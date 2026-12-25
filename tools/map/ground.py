"""Ground mesher: one watertight constrained triangulation per 256 m chunk.

All class boundaries plus an adaptive quadtree are noded together, so neighbouring
surfaces share vertices exactly. Each face belongs to a height group (road, transverse,
land, top-of-arch, water); where two groups disagree along an edge a wall or kerb face
closes the gap, so there can be no holes.
"""
import pickle
import warnings

import mapbox_earcut as earcut
import numpy as np
import shapely
from shapely.geometry import LineString, MultiPolygon, Polygon, box
from shapely.ops import unary_union

from common import BUILD, CHUNK
from layers import (BIKEPATH, BUILDING, COBBLE, DIRT, GRASS, HEX, KERB, KERB_W, LOT, PATH, PIER, PLAZA, ROAD, ROCK, SPORT,
                    WALK, WATER, polys)
from prep import DX0, DZ0

warnings.filterwarnings("ignore")
STONE, SEAWALL, TUNNEL = 16, 17, 18
G_ROAD, G_TRANS, G_LAND, G_TOP, G_WATER, G_UNDER, G_CEIL = range(7)
MARGIN = 16.0
EPS = 0.01


class Fields:
    def __init__(self):
        z = np.load(BUILD / "heights.npz")
        self.f = {G_ROAD: z["road"], G_TRANS: z["trans"], G_LAND: z["land"], G_TOP: z["top"]}

    def h(self, grp, x, z):
        f = self.f[grp]
        c = np.asarray(x, np.float64) - DX0 - 0.5
        r = np.asarray(z, np.float64) - DZ0 - 0.5
        c = np.clip(c, 0, f.shape[1] - 1.001)
        r = np.clip(r, 0, f.shape[0] - 1.001)
        i, j = r.astype(np.int64), c.astype(np.int64)
        u, v = c - j, r - i
        return (f[i, j] * (1 - u) + f[i, j + 1] * u) * (1 - v) + (f[i + 1, j] * (1 - u) + f[i + 1, j + 1] * u) * v

    def n(self, grp, x, z, e=1.0):
        dx = self.h(grp, x + e, z) - self.h(grp, x - e, z)
        dz = self.h(grp, x, z + e) - self.h(grp, x, z - e)
        n = np.column_stack([-dx, np.full(len(dx), 2 * e), -dz])
        return n / np.linalg.norm(n, axis=1, keepdims=True)


def segs(g):
    """Every boundary segment of a geometry as 2-point lines (kept unclipped so tiles agree)."""
    if g.geom_type.endswith("Polygon"):
        g = g.boundary
    parts = [p for p in shapely.get_parts(g) if p.geom_type in ("LineString", "LinearRing") and not p.is_empty]
    out = []
    for p in parts:
        c = shapely.get_coordinates(p)
        if len(c) > 1:
            out.append(np.stack([c[:-1], c[1:]], 1))
    if not out:
        return np.empty(0, object)
    a = np.concatenate(out)
    a = a[np.abs(a[:, 0] - a[:, 1]).sum(1) > 1e-6]
    return shapely.linestrings(a)


class Ground:
    def __init__(self):
        with open(BUILD / "layers.pkl", "rb") as f:
            self.L = L = pickle.load(f)
        self.F = Fields()
        kerb = L["kerb"]
        zone_edges = unary_union([u["zone"].boundary for u in L["under"]])
        self.corr = [u["line"].buffer(u["width"] / 2, cap_style="flat", join_style="mitre") for u in L["under"]]
        corr_edges = unary_union([c.boundary for c in self.corr])
        raised_in = L["raised"].buffer(-KERB_W, join_style="mitre")
        self.raised_in = raised_in
        self.bldg_in = shapely.make_valid(L["bldg"].buffer(-0.35, join_style="mitre", mitre_limit=2).simplify(0.1))
        lines = [L["road"].boundary, L["roadA"].boundary, kerb.boundary, raised_in.boundary, zone_edges, corr_edges]
        soft = ["walk", "path", "greenway", "park", "plaza", "rock", "piers", "river", "opens", "grass", "hex", "bridle",
                "sport_dirt", "play"]
        for k in soft:
            lines.append(shapely.difference(L[k].boundary, kerb))
        lines += [shapely.difference(g.boundary, kerb) for g in L["lakes"]]
        lines.append(shapely.difference(self.bldg_in.boundary, kerb))
        self.S = np.concatenate([segs(g) for g in lines])
        self.tree = shapely.STRtree(self.S)
        self.lake_u = unary_union(L["lakes"])
        self.under_u = unary_union([u["zone"].buffer(14) for u in L["under"]])
        order = [("road", L["road"]), ("roadA", L["roadA"]), ("raised", L["raised"]), ("raised_in", raised_in), ("grass_med", L["grass_med"]),
                 ("kerb", kerb), ("lake", self.lake_u), ("river", L["river"]), ("piers", L["piers"]), ("greenway", L["greenway"]),
                 ("path", L["path"]), ("hex", L["hex"]), ("walk", L["walk"]), ("rock", L["rock"]), ("bridle", L["bridle"]),
                 ("sport_dirt", L["sport_dirt"]), ("play", L["play"]), ("plaza", L["plaza"]), ("grass", L["grass"]), ("park", L["park"]),
                 ("opens", L["opens"]), ("bldg", self.bldg_in), ("zone", L["zones"]), ("cpark", L["cpark"])]
        self.C = {}
        for k, g in order:
            ps = np.array(polys(g), object)
            self.C[k] = shapely.STRtree(ps) if len(ps) else None

    def inside(self, k, pts):
        out = np.zeros(len(pts), bool)
        t = self.C[k]
        if t is not None and len(pts):
            i = t.query(pts, predicate="intersects")[0]
            out[i] = True
        return out

    def quad(self, b):
        """Adaptive grid lines: 16 m cells split while the surface bends."""
        x0, z0, x1, z1 = b
        out = []
        n = int(round((x1 - x0) / 16))

        def split(x, z, s):
            out.append((x, z, s))
            if s <= 2.0:
                return
            m = 5
            u = np.linspace(0, 1, m)
            X, Z = np.meshgrid(x + u * s, z + u * s)
            err = 0.0
            for g in (G_LAND, G_ROAD):
                h = self.F.h(g, X, Z)
                bil = (h[0, 0] * (1 - u)[None] + h[0, -1] * u[None]) * (1 - u)[:, None] + (h[-1, 0] * (1 - u)[None] + h[-1, -1] * u[None]) * u[:, None]
                err = max(err, float(np.abs(h - bil).max()))
            tol = {16.0: 0.05, 8.0: 0.07, 4.0: 0.12}[s]
            if err > tol or (s > 4 and self.under_near and self.under_u.intersects(box(x, z, x + s, z + s))):
                for i in (0, 1):
                    for j in (0, 1):
                        split(x + i * s / 2, z + j * s / 2, s / 2)

        self.under_near = self.under_u.intersects(box(*b))
        for i in range(n):
            for j in range(int(round((z1 - z0) / 16))):
                split(x0 + i * 16, z0 + j * 16, 16.0)
        a = np.array(out)
        x, z, s = a[:, 0], a[:, 1], a[:, 2]
        L = np.concatenate([np.stack([x, z, x + s, z], 1), np.stack([x, z, x, z + s], 1),
                            np.stack([x, z + s, x + s, z + s], 1), np.stack([x + s, z, x + s, z + s], 1)])
        L = np.unique(np.round(L, 3), axis=0)
        return shapely.linestrings(L.reshape(-1, 2, 2))

    def faces(self, cx, cz):
        x0, z0 = cx * CHUNK, cz * CHUNK
        b = (x0 - MARGIN, z0 - MARGIN, x0 + CHUNK + MARGIN, z0 + CHUNK + MARGIN)
        s = self.S[self.tree.query(box(*b), predicate="intersects")]
        u = shapely.unary_union(np.concatenate([s, self.quad(b)]), grid_size=EPS)
        fs = shapely.get_parts(shapely.polygonize(shapely.get_parts(u)))
        c = shapely.point_on_surface(fs)
        xy = shapely.get_coordinates(c)
        ok = (xy[:, 0] > b[0]) & (xy[:, 0] < b[2]) & (xy[:, 1] > b[1]) & (xy[:, 1] < b[3])
        return fs[ok], c[ok], xy[ok]

    def classify(self, c):
        n = len(c)
        I = {k: self.inside(k, c) for k in self.C}
        cls = np.full(n, LOT, np.int32)
        for k, v in (("opens", LOT), ("park", GRASS), ("grass", GRASS), ("plaza", PLAZA), ("play", SPORT), ("sport_dirt", DIRT),
                     ("bridle", DIRT), ("rock", ROCK), ("walk", WALK), ("hex", HEX), ("path", PATH), ("greenway", BIKEPATH), ("piers", PIER),
                     ("river", WATER), ("lake", WATER)):
            cls[I[k]] = v
        # bridges over the lake are separate decks; anything else on water stays water
        cls[I["bldg"]] = BUILDING
        cls[I["kerb"]] = KERB
        cls[I["raised"]] = KERB
        cls[I["raised_in"]] = WALK
        cls[I["raised_in"] & I["grass_med"]] = GRASS
        cls[I["road"]] = ROAD
        grp = np.full(n, G_LAND, np.int32)
        grp[I["zone"]] = G_TOP
        grp[cls == WATER] = G_WATER
        grp[I["road"] & I["roadA"]] = G_ROAD
        grp[I["road"] & ~I["roadA"]] = G_TRANS
        # the transverse road is cut away above its own tunnel: the park surface goes there
        t = (grp == G_TRANS) & I["zone"]
        grp[t] = G_TOP
        cls[t] = GRASS
        return cls, grp, I

    def build(self, cx, cz):
        L, F = self.L, self.F
        x0, z0 = cx * CHUNK, cz * CHUNK
        fs, c, xy = self.faces(cx, cz)
        cls, grp, I = self.classify(c)
        incore = (xy[:, 0] > x0) & (xy[:, 0] < x0 + CHUNK) & (xy[:, 1] > z0) & (xy[:, 1] < z0 + CHUNK)
        lake_level = {}
        for g, h in zip(L["lakes"], L["lake_h"]):
            if g.intersects(box(x0 - 20, z0 - 20, x0 + CHUNK + 20, z0 + CHUNK + 20)):
                for i in np.nonzero(grp == G_WATER)[0]:
                    if g.contains(c[i]):
                        lake_level[i] = h
        # vertex table
        vid, vx = {}, []

        def V(p):
            k = (int(round(p[0] * 100)), int(round(p[1] * 100)))
            i = vid.get(k)
            if i is None:
                i = vid[k] = len(vx)
                vx.append((k[0] / 100, k[1] / 100))
            return i

        tris, tface = [], []
        for i, f in enumerate(fs):
            rings = [shapely.get_coordinates(f.exterior)[:-1]] + [shapely.get_coordinates(r)[:-1] for r in f.interiors]
            pts = np.concatenate(rings)
            ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
            t = earcut.triangulate_float64(pts, ends).reshape(-1, 3)
            ids = np.array([V(p) for p in pts])
            t = ids[t]
            t = t[(t[:, 0] != t[:, 1]) & (t[:, 1] != t[:, 2]) & (t[:, 0] != t[:, 2])]
            tris.append(t)
            tface.append(np.full(len(t), i))
        tris, tface = np.concatenate(tris), np.concatenate(tface)
        P = np.array(vx)
        a, b_, c_ = P[tris[:, 0]], P[tris[:, 1]], P[tris[:, 2]]
        ar = (b_[:, 0] - a[:, 0]) * (c_[:, 1] - a[:, 1]) - (b_[:, 1] - a[:, 1]) * (c_[:, 0] - a[:, 0])
        # Godot front faces are clockwise seen from the front; from above (+Y) that is positive area in (x, z)
        fl = ar < 0
        tris[fl] = tris[fl][:, [0, 2, 1]]
        good = np.abs(ar) > 1e-7
        tris, tface = tris[good], tface[good]

        def fh(i, vi):
            """Height of vertices vi as seen from face i."""
            g = grp[i]
            if g == G_WATER:
                return np.full(len(vi), lake_level.get(i, 0.0))
            return F.h(g, P[vi, 0], P[vi, 1])

        out = {"pos": [], "nrm": [], "mat": [], "idx": []}
        col = []
        nv = 0

        def emit(p, n, m, t, collide=True):
            nonlocal nv
            out["pos"].append(p); out["nrm"].append(n); out["mat"].append(np.full(len(p), m)); out["idx"].append(t + nv)
            nv += len(p)
            if collide:
                col.append(p[t].reshape(-1, 3))

        # lowest road-side height per vertex, used to chamfer kerb collision
        Hr = {}
        for g in (G_ROAD, G_TRANS):
            sel = np.unique(tris[grp[tface] == g])
            hh = F.h(g, P[sel, 0], P[sel, 1])
            for v, h in zip(sel, hh):
                Hr[v] = min(h, Hr.get(v, 1e9))

        tcore = incore[tface]
        water = {"pos": [], "idx": [], "river": []}
        wn = 0
        for (cl, g) in {(int(cls[i]), int(grp[i])) for i in np.unique(tface[tcore])}:
            sel = tcore & (cls[tface] == cl) & (grp[tface] == g)
            T = tris[sel]
            uq, inv = np.unique(T, return_inverse=True)
            inv = inv.reshape(-1, 3)
            if cl == BUILDING:
                # under the walls: collides, never rendered, so ground_height works everywhere
                hb = F.h(g, P[uq, 0], P[uq, 1])
                col.append(np.column_stack([P[uq, 0] - x0, hb, P[uq, 1] - z0])[inv].reshape(-1, 3))
                continue
            if cl == WATER:
                h = np.zeros(len(uq))
                for t, fi in zip(inv, tface[sel]):
                    h[t] = lake_level.get(int(fi), 0.0)
                p = np.column_stack([P[uq, 0] - x0, h, P[uq, 1] - z0])
                water["pos"].append(p); water["idx"].append(inv + wn); water["river"].append((h == 0).astype(np.float32))
                wn += len(p)
                continue
            h = F.h(g, P[uq, 0], P[uq, 1])
            n = F.n(g, P[uq, 0], P[uq, 1])
            p = np.column_stack([P[uq, 0] - x0, h, P[uq, 1] - z0])
            emit(p, n, cl, inv, collide=(cl != KERB))
            if cl == KERB:
                q = p.copy()
                for k, v in enumerate(uq):
                    if v in Hr and h[k] - Hr[v] < 0.4:
                        q[k, 1] = Hr[v]
                col.append(q[inv].reshape(-1, 3))

        # corridor bookkeeping
        cb = box(x0 - MARGIN, z0 - MARGIN, x0 + CHUNK + MARGIN, z0 + CHUNK + MARGIN)
        cors = [(k, cg) for k, cg in enumerate(self.corr) if cg.intersects(cb)]
        ceil_at = {}
        cov = np.full(len(fs), -1)
        for k, cg in cors:
            cov[shapely.contains(cg, c)] = k

        def under_h(k, vi, ceil=False):
            u = L["under"][k]
            ln = u["line"]
            pts = shapely.points(P[vi])
            t = shapely.line_locate_point(ln, pts, normalized=True)
            g = G_TRANS if u["width"] >= 10 else G_LAND
            A, B = np.array(ln.coords[0]), np.array(ln.coords[-1])
            da, db = A - np.array(ln.coords[1]), B - np.array(ln.coords[-2])
            A, B = A + da / np.linalg.norm(da) * 0.6, B + db / np.linalg.norm(db) * 0.6
            fa, fb = float(F.h(g, *A)), float(F.h(g, *B))
            h = fa * (1 - t) + fb * t
            e = np.minimum(t, 1 - t) * ln.length
            w = np.clip(1 - e / 2.0, 0, 1)
            own = F.h(g, P[vi, 0], P[vi, 1])
            own = np.clip(own, h - 0.5, h + 0.5)
            h = h * (1 - w) + own * w
            if ceil:
                top = F.h(G_TOP, P[vi, 0], P[vi, 1])
                return np.minimum(h + (4.7 if u["width"] >= 10 else 3.5), top - 0.6)
            return h

        # walls and kerb faces along edges where height groups differ
        E = np.concatenate([tris[:, [0, 1]], tris[:, [1, 2]], tris[:, [2, 0]]])
        Ef = np.concatenate([tface] * 3)
        lo, hi = np.minimum(E[:, 0], E[:, 1]), np.maximum(E[:, 0], E[:, 1])
        key = lo.astype(np.int64) * len(P) + hi
        o = np.argsort(key, kind="stable")
        ks, Es, Fs = key[o], E[o], Ef[o]
        same = np.nonzero(ks[1:] == ks[:-1])[0]
        walls = {}

        def quad(va, vb, la, lb, ta, tb, m, collide=True):
            """Vertical quad over edge va->vb facing its left-hand low side."""
            A, B = P[va], P[vb]
            d = B - A
            ln = np.linalg.norm(d)
            nrm = np.array([d[1] / ln, 0, -d[0] / ln])
            p = np.array([[A[0] - x0, la, A[1] - z0], [B[0] - x0, lb, B[1] - z0], [B[0] - x0, tb, B[1] - z0], [A[0] - x0, ta, A[1] - z0]])
            t = np.array([[0, 1, 2], [0, 2, 3]])
            w = walls.setdefault((m, collide), [[], [], []])
            w[2].append(t + 4 * len(w[0])); w[0].append(p); w[1].append(np.tile(nrm, (4, 1)))

        holes = []
        for s in same:
            f1, f2 = int(Fs[s]), int(Fs[s + 1])
            if grp[f1] == grp[f2] or cls[f1] == BUILDING and cls[f2] == BUILDING:
                if not (cov[f1] != cov[f2] and (cov[f1] >= 0 or cov[f2] >= 0)):
                    continue
            va, vb = Es[s]
            vi = np.array([va, vb])
            for fi, e in ((f1, (va, vb)), (f2, (vb, va))):
                fo = f2 if fi == f1 else f1
                if not incore[fi]:
                    continue
                # corridor side wall, seen from inside the corridor
                if cov[fi] >= 0 and cov[fo] != cov[fi]:
                    k = cov[fi]
                    portal = not I["zone"][fo]
                    if not portal:
                        l_, h_ = under_h(k, np.array(e)), under_h(k, np.array(e), True)
                        quad(e[1], e[0], l_[1], l_[0], h_[1], h_[0], TUNNEL)
            h1, h2 = fh(f1, vi), fh(f2, vi)
            if cls[f1] == BUILDING or cls[f2] == BUILDING:
                continue
            for fl_, fh_, l_, h_, e in ((f1, f2, h1, h2, (0, 1)), (f2, f1, h2, h1, (1, 0))):
                if not incore[fl_]:
                    continue
                d = h_ - l_
                if d.max() < 0.002:
                    continue
                l2, h2_ = l_.copy(), np.maximum(h_, l_)
                water_edge = grp[fl_] == G_WATER
                m = STONE
                if water_edge:
                    m = SEAWALL if fl_ not in lake_level else ROCK
                    l2 = l2 - 1.5
                elif cls[fh_] == KERB or d.max() < 0.35:
                    m = KERB
                if cov[fh_] >= 0 and not I["zone"][fl_] and d.max() > 1.0:   # portal mouth
                    ce = under_h(cov[fh_], vi, True)
                    l2 = np.minimum(ce, h2_)
                    m = STONE
                # low face's own directed edge has the low side on its left when viewed from above
                va_, vb_ = vi[e[0]], vi[e[1]]
                small = m == KERB and d.max() < 0.4 and cls[fh_] == KERB
                quad(vb_, va_, l2[e[1]], l2[e[0]], h2_[e[1]], h2_[e[0]], m, collide=not small)
        for (m, collide), w in walls.items():
            emit(np.concatenate(w[0]), np.concatenate(w[1]), m, np.concatenate(w[2]), collide)

        # tunnel floors and ceilings
        for k, cg in cors:
            sel = tcore & (cov[tface] == k)
            if not sel.any():
                continue
            T = tris[sel]
            uq, inv = np.unique(T, return_inverse=True)
            inv = inv.reshape(-1, 3)
            for ceil in (False, True):
                h = under_h(k, uq, ceil)
                p = np.column_stack([P[uq, 0] - x0, h, P[uq, 1] - z0])
                n = np.tile([0, -1.0 if ceil else 1.0, 0], (len(p), 1))
                m = TUNNEL if ceil else (ROAD if L["under"][k]["width"] >= 10 else DIRT if L["under"][k]["kind"] == "bridleway" else PATH)
                emit(p, n, m, inv[:, ::-1] if ceil else inv)

        res = dict(cx=cx, cz=cz)
        if out["pos"]:
            res.update(pos=np.concatenate(out["pos"]).astype(np.float32), nrm=np.concatenate(out["nrm"]).astype(np.float32),
                       mat=np.concatenate(out["mat"]).astype(np.uint8), idx=np.concatenate(out["idx"]).astype(np.int32),
                       col=np.concatenate(col).astype(np.float32))
        if wn:
            res.update(wpos=np.concatenate(water["pos"]).astype(np.float32), widx=np.concatenate(water["idx"]).astype(np.int32),
                       wriver=np.concatenate(water["river"]).astype(np.float32))
        # road triangles for draping markings, in world coordinates
        r = tcore & ((grp[tface] == G_ROAD) | (grp[tface] == G_TRANS) | (cls[tface] == BIKEPATH))
        T = tris[r]
        gg = grp[tface[r]]
        rh = np.zeros((len(T), 3))
        for g in np.unique(gg):
            m = gg == g
            rh[m] = F.h(g, P[T[m]][:, :, 0], P[T[m]][:, :, 1])
        res["rtri"] = np.concatenate([P[T], rh[:, :, None]], 2) if len(T) else np.zeros((0, 3, 3))
        res["stats"] = dict(tris=len(res.get("idx", [])), faces=int(incore.sum()))
        return res


if __name__ == "__main__":
    import sys
    import time
    G = Ground()
    t = time.time()
    r = G.build(int(sys.argv[1]), int(sys.argv[2]))
    print(time.time() - t, r["stats"], {k: v.shape for k, v in r.items() if hasattr(v, "shape")})
