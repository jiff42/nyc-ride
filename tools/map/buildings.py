"""Buildings: real massing from the NYC 3D model plus current footprints for new construction.

Per chunk this adds surfaces:
  shell     LOD0 walls and roofs with the facade shader (one mesh per chunk)
  shellfar  LOD1 footprint boxes (visibility range set by the runtime)
  skyline   tall towers outside the play area, silhouette shader
plus col_solid (wall boxes) and occ_v/occ_i occluder boxes.

Per-vertex layout for shell/shellfar/skyline:
  pos, nrm, uv=(along-wall metres, height above base),
  color=(tint rgb, flags/255: bit0 storefront, bit1 fire escape),
  custom0=(archetype, ground floor height, seed, top height above base)
"""
import pickle
import zlib

import mapbox_earcut as earcut
import numpy as np
import shapely
from shapely.geometry import Polygon, box

from common import BUILD, FT, load_json
from ground import Fields, G_LAND
from layers import layer, polys

# archetypes
BROWN, TENEMENT, PREWAR, DECO, MODERN, GLASS, LOFT, UTIL = range(8)
F_STORE, F_FIRE = 1, 2


def newell(ring):
    n = np.zeros(3)
    a, b = ring, np.roll(ring, -1, 0)
    n[0] = ((a[:, 1] - b[:, 1]) * (a[:, 2] + b[:, 2])).sum()
    n[1] = ((a[:, 2] - b[:, 2]) * (a[:, 0] + b[:, 0])).sum()
    n[2] = ((a[:, 0] - b[:, 0]) * (a[:, 1] + b[:, 1])).sum()
    l = np.linalg.norm(n)
    return n / l if l > 1e-9 else n


def tri3(rings, flip):
    """Triangulate 3D rings (outer + holes). Returns (tri index into pts, projected pts)."""
    pts = np.concatenate(rings)
    n = newell(rings[0])
    ax = int(np.argmax(np.abs(n)))
    keep = [i for i in range(3) if i != ax]
    p2 = pts[:, keep]
    ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
    t = earcut.triangulate_float64(p2, ends).reshape(-1, 3)
    a, b, c = pts[t[:, 0]], pts[t[:, 1]], pts[t[:, 2]]
    fn = np.cross(b - a, c - a)
    if (fn * n).sum() < 0 != flip:
        t = t[:, [0, 2, 1]]
    return t, pts


class Mesh:
    def __init__(self):
        self.p, self.n, self.u, self.c, self.k, self.i = [], [], [], [], [], []
        self.nv = 0

    def face(self, pts, tris, nrm, uv, col, cust):
        self.p.append(pts)
        self.n.append(np.tile(nrm, (len(pts), 1)))
        self.u.append(uv)
        self.c.append(np.tile(col, (len(pts), 1)))
        self.k.append(np.tile(cust, (len(pts), 1)))
        self.i.append(tris + self.nv)
        self.nv += len(pts)

    def out(self, x0, z0):
        if not self.p:
            return None
        p = np.concatenate(self.p)
        p[:, 0] -= x0
        p[:, 2] -= z0
        return dict(pos=p, nrm=np.concatenate(self.n), uv=np.concatenate(self.u), color=np.concatenate(self.c),
                    custom0=np.concatenate(self.k), idx=np.concatenate(self.i))


class Buildings:
    def __init__(self):
        with open(BUILD / "gml.pkl", "rb") as f:
            self.gml = pickle.load(f)
        with open(BUILD / "layers.pkl", "rb") as f:
            self.L = pickle.load(f)
        self.F = Fields()
        pluto = {r["bbl"].split(".")[0]: r for r in load_json("pluto.json")}
        area = self.L["area"].buffer(120)
        sky_area = shapely.box(*self.L["area"].bounds).buffer(2600)
        road = self.L["road"].buffer(14)
        shapely.prepare(road)
        self.items = []
        for g, p in layer("building"):
            h = float(p.get("height_roof") or 0) * FT
            if h < 3 or g.area < 10:
                continue
            c = g.centroid
            if not sky_area.contains(c):
                continue
            bbl = (p.get("mappluto_bbl") or p.get("base_bbl") or "").split(".")[0]
            pl = pluto.get(bbl, {})
            rings = self.gml.get(p["bin"])
            base = float(p.get("ground_elevation") or 0) * FT
            if base < 1:
                base = float(self.F.h(G_LAND, np.array([c.x]), np.array([c.y]))[0])
            near = area.contains(c)
            year = float(pl.get("yearbuilt") or p.get("construction_year") or 1930) if (pl.get("yearbuilt") or p.get("construction_year")) else 1930.0
            try:
                year = float(year)
            except ValueError:
                year = 1930.0
            arch, tint = self.archetype(year, pl.get("bldgclass", ""), pl.get("landuse", ""), h, g.area)
            seed = (zlib.crc32(p["bin"].encode()) & 0xFFFF) / 65535
            retail = float(pl.get("retailarea") or 0) > 200
            if rings:
                top = max(v[2][:, 1].max() for k, i, v in rings if k != "G")
                walls = [v for k, i, v in rings if k == "W"]
                roofs = [v for k, i, v in rings if k == "R"]
                if h > (top - base) * 1.25 + 4:      # grew taller since 2014: extend a simple box instead
                    rings = None
            if not rings:
                if not near and h < 60:
                    continue
                fp = shapely.get_coordinates(g.simplify(0.2).exterior)[:-1]
                fp2 = fp[:: -1 if Polygon(fp).area > 0 else 1]
                walls, roofs = [], []
                w = np.concatenate([fp2, fp2[:1]])
                for i in range(len(fp2)):
                    a, b = w[i], w[i + 1]
                    walls.append((0, False, np.array([[a[0], base, a[1]], [b[0], base, b[1]], [b[0], base + h, b[1]], [a[0], base + h, a[1]]], np.float32)))
                roofs.append((0, False, np.column_stack([fp2[:, 0], np.full(len(fp2), base + h), fp2[:, 1]]).astype(np.float32)))
                top = base + h
            flags = 0
            if retail and near:
                flags |= F_STORE
            if arch == TENEMENT:
                flags |= F_FIRE
            gh = 4.2 if retail else (4.6 if h > 40 else 3.4)
            self.items.append(dict(c=(c.x, c.y), base=base, top=top, h=top - base, walls=walls, roofs=roofs, arch=arch,
                                   tint=tint, seed=seed, flags=flags, gh=gh, near=near, fp=g, bin=p["bin"]))
        print("buildings", len(self.items), "near", sum(i["near"] for i in self.items))

    def archetype(self, year, cls, use, h, area):
        u = zlib.crc32(f"{cls}{use}".encode()) % 100 / 100
        if h > 130 and year >= 1990:
            return GLASS, (0.9, 0.95, 1.0, 0)
        if cls.startswith("O") or use == "4":
            if year >= 1960:
                return (GLASS, (0.85, 0.9, 0.95, 0)) if (year >= 1985 or u < 0.4) else (MODERN, (0.82, 0.83, 0.84, 0))
            return (DECO, (0.86, 0.80, 0.68, 0)) if year < 1942 else (MODERN, (0.8, 0.78, 0.74, 0))
        if cls.startswith("K"):
            return LOFT, (0.62, 0.44, 0.36, 0)
        if h < 16 and area < 400:
            return BROWN, (0.55, 0.36, 0.28, 0)
        if year < 1905:
            return TENEMENT, (0.58 + 0.2 * u, 0.33, 0.26, 0)
        if year < 1942 and h > 30:
            return (DECO, (0.85, 0.79, 0.66, 0)) if u < 0.5 else (PREWAR, (0.80, 0.72, 0.60, 0))
        if year < 1942:
            return PREWAR, (0.78, 0.68, 0.55, 0)
        if year < 1975:
            return MODERN, (0.72 + 0.15 * u, 0.68, 0.62, 0)
        return (GLASS, (0.88, 0.92, 0.96, 0)) if u < 0.45 else (MODERN, (0.70, 0.70, 0.72, 0))

    def emit_wall(self, m, rings, base, gh, it, col_out):
        pts3 = [r[2] for r in rings]
        t, pts = tri3(pts3, True)
        n = newell(pts3[0])
        if n[1] > 0.9:  # near-horizontal strip in the wall set: treat as roof
            n = np.array([0.0, 1.0, 0.0])
            tang = np.array([1.0, 0.0, 0.0])
        else:
            n[1] = 0.0
            l = np.linalg.norm(n)
            n = n / l if l > 1e-6 else np.array([0.0, 0.0, 1.0])
            tang = np.array([n[2], 0.0, -n[0]])
        ctr = pts.mean(0)
        if (ctr[0] - it["c"][0]) * n[0] + (ctr[2] - it["c"][1]) * n[2] < 0:
            n, tang, t = -n, -tang, t[:, [0, 2, 1]]
        u = pts @ tang
        v = pts[:, 1] - base
        col_out and col_out.append(pts[t])
        m.face(pts, t, n, np.column_stack([u, v]), it["tint"][:3] + (it["flags"] / 255,),
               (it["arch"], gh, it["seed"], it["top"] - base))

    def emit_roof(self, m, rings, it):
        pts3 = [r[2] for r in rings]
        t, pts = tri3(pts3, False)
        n = newell(pts3[0])
        if n[1] < 0:
            t = t[:, [0, 2, 1]]
            n = -n
        m.face(pts, t, n, np.column_stack([pts[:, 0], pts[:, 2]]), (1, 1, 1, 0), (it["arch"], 0, it["seed"], 0))

    def add(self, cx, cz, S, extra):
        x0, z0 = cx * 256, cz * 256
        bb = box(x0 - 4, z0 - 4, x0 + 260, z0 + 260)
        sky_bb = box(x0 - 300, z0 - 300, x0 + 556, z0 + 556)
        shell, far, sky = Mesh(), Mesh(), Mesh()
        col, occ_v, occ_i = [], [], []
        nov = 0
        for it in self.items:
            inb = bb.contains(shapely.Point(it["c"]))
            insky = sky_bb.contains(shapely.Point(it["c"]))
            if not (inb or insky and not it["near"]):
                continue
            if inb and it["near"]:
                for rings in it["walls"]:
                    self.emit_wall(shell, [rings], it["base"], it["gh"], it, col)
                for rings in it["roofs"]:
                    self.emit_roof(shell, [rings], it)
                self.tank(shell, it)
                # occluder + collision box: footprint shrunk, capped at 45 m
                fp = it["fp"].simplify(0.3)
                co = shapely.get_coordinates(fp.exterior)[:-1]
                if len(co) >= 3:
                    h = min(it["h"], 45.0)
                    a = np.column_stack([co[:, 0], np.full(len(co), it["base"]), co[:, 1]])
                    b = np.column_stack([co[:, 0], np.full(len(co), it["base"] + h), co[:, 1]])
                    n = len(co)
                    v = np.concatenate([a, b])
                    ii = []
                    for i in range(n):
                        j = (i + 1) % n
                        ii += [[i, j, n + j], [i, n + j, n + i]]
                    occ_v.append(v)
                    occ_i.append(np.array(ii) + nov)
                    nov += len(v)
            if insky and not it["near"] and it["h"] > 55:
                self.box(sky, it, True)
            if it["near"] and inb:
                self.box(far, it, False)
        o = shell.out(x0, z0)
        if o:
            o["name"] = "shell"
            S.append(o)
        o = far.out(x0, z0)
        if o:
            o["name"] = "shellfar"
            o["mesh"] = "shellfar"
            S.append(o)
        o = sky.out(x0, z0)
        if o:
            o["name"] = "skyline"
            S.append(o)
        if col:
            extra.setdefault("_arrays", {})["col_solid"] = (np.concatenate(col).astype(np.float32), "<f4")
        if occ_v:
            extra["_arrays"]["occ_v"] = (np.concatenate(occ_v).astype(np.float32), "<f4")
            extra["_arrays"]["occ_i"] = (np.concatenate(occ_i).astype(np.int32), "<i4")

    def box(self, m, it, silhouette):
        """Footprint prism with outward normals and along-wall u, capped at the top."""
        fp = shapely.get_coordinates(it["fp"].simplify(1.2 if silhouette else 0.8).exterior)[:-1]
        if len(fp) < 3:
            return
        h = it["h"] if silhouette else it["top"] - it["base"]
        base = it["base"]
        for i in range(len(fp)):
            a, b = fp[i], fp[(i + 1) % len(fp)]
            d = b - a
            ln = float(np.linalg.norm(d))
            if ln < 0.4:
                continue
            d = d / ln
            n = np.array([d[1], 0.0, -d[0]])
            ctr = (a + b) / 2
            if (ctr[0] - it["c"][0]) * n[0] + (ctr[1] - it["c"][1]) * n[2] < 0:
                n = -n
            v = np.array([[a[0], base, a[1]], [b[0], base, b[1]], [b[0], base + h, b[1]], [a[0], base + h, a[1]]])
            u0 = float(a @ d)
            uv = np.array([[u0, 0], [u0 + ln, 0], [u0 + ln, h], [u0, h]])
            ii = np.array([[0, 1, 2], [0, 2, 3]])
            cust = (GLASS if silhouette else it["arch"] + 100, it["gh"], it["seed"], h)
            col = (0, 0, 0, 0) if silhouette else it["tint"][:3] + (0.0,)
            m.face(v, ii, n, uv, col, cust)
        cap = earcut.triangulate_float64(fp, np.array([len(fp)], np.uint32)).reshape(-1, 3)
        v = np.column_stack([fp[:, 0], np.full(len(fp), base + h), fp[:, 1]])
        uv = np.column_stack([fp[:, 0], np.full(len(fp), base + h)])
        m.face(v, cap, np.array([0.0, 1.0, 0.0]), uv, (1, 1, 1, 0), (90 if silhouette else it["arch"] + 100, 0, it["seed"], 0))

    def tank(self, m, it):
        """Rooftop water tanks: cylinder + cone on legs for older mid-rise blocks."""
        if it["arch"] not in (TENEMENT, PREWAR, LOFT, BROWN) or not (10 < it["h"] < 75) or it["fp"].area < 130:
            return
        rng = np.random.default_rng(int(it["seed"] * 1e6))
        n = 1 if it["fp"].area < 500 or rng.random() < 0.6 else 2
        for q in range(n):
            f = 0.3 + 0.2 * q + rng.uniform(-0.05, 0.05)
            pt = it["fp"].representative_point()
            c = np.array([it["fp"].centroid.x + rng.uniform(-1, 1) * 2, it["fp"].centroid.y + rng.uniform(-1, 1) * 2])
            if not it["fp"].buffer(-4).contains(shapely.Point(c)):
                c = np.array([pt.x, pt.y])
            y = it["top"]
            r, h = 2.0, 4.6
            k = 10
            an = np.linspace(0, 2 * np.pi, k, endpoint=False)
            ring = np.column_stack([c[0] + r * np.cos(an), np.full(k, y + 0.9), c[1] + r * np.sin(an)])
            top = ring + [0, h, 0]
            apex = np.array([[c[0], y + h + 2.0, c[1]]])
            v = np.concatenate([ring, top, apex])
            ii = []
            for i in range(k):
                j = (i + 1) % k
                ii += [[i, j, k + j], [i, k + j, k + i], [k + i, k + j, 2 * k]]
            m.face(v, np.array(ii), np.tile([0.0, 0.0, 0.0], (len(v), 1)), np.zeros((len(v), 2)), (0.35, 0.27, 0.2, 0),
                   (90, 0, it["seed"], 0))
