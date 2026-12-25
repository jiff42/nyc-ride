"""Buildings: real massing from the NYC 3D model plus current footprints for new construction.

Per chunk this adds surfaces:
  shell     LOD0 walls and roofs with the facade shader (one mesh per chunk)
  shellfar  LOD1 footprint boxes (visibility range set by the runtime)
  skyline   tall towers outside the play area, silhouette shader
plus col_solid (wall boxes, chunk-local) and occ_v/occ_i occluder boxes (chunk-local).

Per-vertex layout for shell/shellfar/skyline:
  pos, nrm, uv=(along-wall metres, height above base),
  color=(tint rgb, flags/255: bit0 storefront, bit1 fire escape),
  custom0=(archetype, ground floor height, seed, top height above base)

Godot 4 3D front faces are clockwise when viewed from the outward normal side:
for every triangle (a, b, c) with outward normal n, (b - a) x (c - a) · n < 0.
"""
import math
import pickle
import time
import zlib
from collections import defaultdict

import mapbox_earcut as earcut
import numpy as np
import shapely
from shapely.geometry import box

from common import BUILD, CHUNK, FT, load_json
from ground import Fields, G_LAND
from layers import layer, polys

# archetypes
BROWN, TENEMENT, PREWAR, DECO, MODERN, GLASS, LOFT, UTIL = range(8)
F_STORE, F_FIRE = 1, 2
BLD_CACHE = BUILD / "buildings.pkl"


def newell(ring):
    n = np.zeros(3, dtype=np.float64)
    a, b = ring, np.roll(ring, -1, 0)
    n[0] = ((a[:, 1] - b[:, 1]) * (a[:, 2] + b[:, 2])).sum()
    n[1] = ((a[:, 2] - b[:, 2]) * (a[:, 0] + b[:, 0])).sum()
    n[2] = ((a[:, 0] - b[:, 0]) * (a[:, 1] + b[:, 1])).sum()
    ln = np.linalg.norm(n)
    return n / ln if ln > 1e-9 else n


def largest_poly(geom):
    ps = [p for p in polys(geom) if not p.is_empty and p.area > 0.1]
    return max(ps, key=lambda p: p.area) if ps else None


def orient_cw(pts, tris, n):
    """Ensure triangles are clockwise when viewed from outward normal n (Godot front face)."""
    if len(tris) == 0:
        return tris
    a, b, c = pts[tris[:, 0]], pts[tris[:, 1]], pts[tris[:, 2]]
    fn = np.cross(b - a, c - a)
    if float((fn * n).sum()) > 0.0:
        return tris[:, [0, 2, 1]]
    return tris


def tri3(rings, outward_n=None):
    """Triangulate 3D rings (outer + optional inner holes). Returns (tris, pts)."""
    clean_rings = []
    for r in rings:
        arr = np.asarray(r, dtype=np.float64)
        if len(arr) >= 4 and np.allclose(arr[0], arr[-1]):
            arr = arr[:-1]
        if len(arr) >= 3:
            clean_rings.append(arr)
    if not clean_rings:
        return np.zeros((0, 3), dtype=np.int32), np.zeros((0, 3), dtype=np.float32)
    pts = np.concatenate(clean_rings, axis=0)
    n = newell(clean_rings[0]) if outward_n is None else np.asarray(outward_n, dtype=np.float64)
    ax = int(np.argmax(np.abs(n)))
    keep = [i for i in range(3) if i != ax]
    p2 = pts[:, keep]
    ends = np.cumsum([len(r) for r in clean_rings], dtype=np.uint32)
    t = earcut.triangulate_float64(p2, ends)
    if len(t) == 0:
        return np.zeros((0, 3), dtype=np.int32), pts.astype(np.float32)
    t = t.reshape(-1, 3).astype(np.int32)
    t = orient_cw(pts, t, n)
    return t, pts.astype(np.float32)


def group_rings(raw_rings):
    """Group flat [(is_inner, pts_Nx3), ...] sequence into [[outer, hole1, ...], ...]."""
    groups = []
    cur = None
    for is_inner, pts in raw_rings:
        if pts is None or len(pts) < 3:
            continue
        if not is_inner or cur is None:
            cur = [pts]
            groups.append(cur)
        else:
            cur.append(pts)
    return groups


def _owner_chunk(x, z):
    return (math.floor(x / CHUNK), math.floor(z / CHUNK))


class Mesh:
    def __init__(self):
        self.p, self.n, self.u, self.c, self.k, self.i = [], [], [], [], [], []
        self.nv = 0

    def face(self, pts, tris, nrm, uv, col, cust):
        if len(pts) == 0 or len(tris) == 0:
            return
        nrm_arr = np.asarray(nrm, dtype=np.float32)
        if nrm_arr.ndim == 1:
            nrm_arr = np.tile(nrm_arr, (len(pts), 1))
        self.p.append(np.asarray(pts, dtype=np.float32))
        self.n.append(nrm_arr)
        self.u.append(np.asarray(uv, dtype=np.float32))
        self.c.append(np.tile(np.asarray(col, dtype=np.float32), (len(pts), 1)))
        self.k.append(np.tile(np.asarray(cust, dtype=np.float32), (len(pts), 1)))
        self.i.append(np.asarray(tris, dtype=np.int32) + self.nv)
        self.nv += len(pts)

    def out(self, x0, z0):
        if not self.p:
            return None
        p = np.concatenate(self.p)
        p[:, 0] -= x0
        p[:, 2] -= z0
        return dict(
            pos=p,
            nrm=np.concatenate(self.n),
            uv=np.concatenate(self.u),
            color=np.concatenate(self.c),
            custom0=np.concatenate(self.k),
            idx=np.concatenate(self.i),
        )


def _archetype(year, cls, use, h, area):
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


def _fallback_box_rings(poly, base, h):
    sp = largest_poly(poly.simplify(0.2, preserve_topology=True))
    if sp is None:
        return None, None
    fp = shapely.get_coordinates(sp.exterior)[:-1]
    if len(fp) < 3:
        return None, None
    # Make ring CW in (x, z) so outward wall normals are consistent.
    if shapely.is_ccw(shapely.LinearRing(sp.exterior.coords)):
        fp = fp[::-1]
    walls, roofs = [], []
    w = np.concatenate([fp, fp[:1]])
    for i in range(len(fp)):
        a, b = w[i], w[i + 1]
        quad = np.array(
            [[a[0], base, a[1]], [b[0], base, b[1]], [b[0], base + h, b[1]], [a[0], base + h, a[1]]],
            dtype=np.float32,
        )
        walls.append([quad])
    roof_group = [np.column_stack([fp[:, 0], np.full(len(fp), base + h), fp[:, 1]]).astype(np.float32)]
    for hole in sp.interiors:
        hc = shapely.get_coordinates(hole)[:-1]
        if len(hc) >= 3:
            roof_group.append(np.column_stack([hc[:, 0], np.full(len(hc), base + h), hc[:, 1]]).astype(np.float32))
    roofs.append(roof_group)
    return walls, roofs


def _precompute_tanks(fp, arch, h, top, seed):
    if arch not in (TENEMENT, PREWAR, LOFT, BROWN) or not (10 < h < 75) or fp.area < 130:
        return []
    rng = np.random.default_rng(int(seed * 1e6))
    n = 1 if fp.area < 500 or rng.random() < 0.6 else 2
    inner = largest_poly(fp.buffer(-4.0))
    if inner is not None:
        shapely.prepare(inner)
    rep = fp.representative_point()
    ctr = fp.centroid
    out = []
    for _ in range(n):
        c = np.array([ctr.x + rng.uniform(-1, 1) * 2.0, ctr.y + rng.uniform(-1, 1) * 2.0])
        if inner is None or not inner.contains(shapely.Point(c)):
            c = np.array([rep.x, rep.y])
        out.append((float(c[0]), float(top), float(c[1])))
    return out


def _build_cache():
    t0 = time.time()
    with open(BUILD / "gml.pkl", "rb") as f:
        gml = pickle.load(f)
    with open(BUILD / "layers.pkl", "rb") as f:
        area = pickle.load(f)["area"].buffer(120)
    shapely.prepare(area)
    sky_area = box(*area.bounds).buffer(2600, join_style=2)
    shapely.prepare(sky_area)
    fields = Fields()
    pluto = {r["bbl"].split(".")[0]: r for r in load_json("pluto.json")}

    t_parse = time.time()
    print(f"buildings: loaded gml ({len(gml)}), pluto ({len(pluto)}) in {t_parse - t0:.2f}s", flush=True)

    near_buckets = defaultdict(list)
    sky_buckets = defaultdict(list)
    n_near = 0
    n_sky = 0
    n_gml = 0

    for g, p in layer("building"):
        h = float(p.get("height_roof") or 0) * FT
        if h < 3 or g.area < 10:
            continue
        poly = largest_poly(g)
        if poly is None:
            continue
        c = poly.centroid
        if not sky_area.contains(c):
            continue
        near = bool(area.contains(c))
        if not near and h < 55:
            continue

        bbl = (p.get("mappluto_bbl") or p.get("base_bbl") or "").split(".")[0]
        pl = pluto.get(bbl, {})
        raw_rings = gml.get(p["bin"])
        base = float(p.get("ground_elevation") or 0) * FT
        if base < 1:
            base = float(fields.h(G_LAND, np.array([c.x]), np.array([c.y]))[0])
        yr_raw = pl.get("yearbuilt") or p.get("construction_year") or 1930
        try:
            year = float(yr_raw)
        except (TypeError, ValueError):
            year = 1930.0
        arch, tint = _archetype(year, pl.get("bldgclass", ""), pl.get("landuse", ""), h, poly.area)
        seed = (zlib.crc32(p["bin"].encode()) & 0xFFFF) / 65535.0
        retail = float(pl.get("retailarea") or 0) > 200

        is_gml = False
        walls, roofs, top = None, None, base + h
        if raw_rings and near:
            # prep.py stores (kind, is_inner, pts_Nx3)
            non_ground = [pts for k, _inn, pts in raw_rings if k != "G" and pts is not None and len(pts) >= 3]
            if non_ground:
                top_gml = max(float(pts[:, 1].max()) for pts in non_ground)
                if h <= (top_gml - base) * 1.25 + 4.0:
                    w_seq = [(inn, pts) for k, inn, pts in raw_rings if k == "W"]
                    r_seq = [(inn, pts) for k, inn, pts in raw_rings if k == "R"]
                    walls = group_rings(w_seq)
                    roofs = group_rings(r_seq)
                    if walls:
                        top = top_gml
                        is_gml = True
                        n_gml += 1
                    else:
                        walls, roofs = None, None

        if walls is None:
            if not near and h < 60:
                continue
            walls, roofs = _fallback_box_rings(poly, base, h)
            if not walls:
                continue
            top = base + h

        flags = 0
        if retail and near:
            flags |= F_STORE
        if arch == TENEMENT:
            flags |= F_FIRE
        gh = 4.2 if retail else (4.6 if h > 40 else 3.4)

        sp_far = largest_poly(poly.simplify(0.8 if near else 1.2, preserve_topology=True))
        fp_far = (
            shapely.get_coordinates(sp_far.exterior)[:-1].astype(np.float32)
            if sp_far is not None
            else None
        )
        sp_occ = largest_poly(poly.simplify(0.3, preserve_topology=True))
        fp_occ = (
            shapely.get_coordinates(sp_occ.exterior)[:-1].astype(np.float32)
            if (near and sp_occ is not None)
            else None
        )
        tanks = _precompute_tanks(poly, arch, top - base, top, seed) if near else []

        item = dict(
            c=(float(c.x), float(c.y)),
            base=float(base),
            top=float(top),
            h=float(top - base),
            walls=walls if near else [],
            roofs=roofs if near else [],
            arch=arch,
            tint=tint,
            seed=seed,
            flags=flags,
            gh=gh,
            near=near,
            is_gml=is_gml,
            fp_far=fp_far,
            fp_occ=fp_occ,
            tanks=tanks,
            bin=p["bin"],
        )
        ck = _owner_chunk(c.x, c.y)
        if near:
            near_buckets[ck].append(item)
            n_near += 1
        elif item["h"] > 55:
            sky_buckets[ck].append(item)
            n_sky += 1

    # Free heavy raw CityGML table before pickling
    del gml
    data = dict(near=dict(near_buckets), sky=dict(sky_buckets))
    with open(BLD_CACHE, "wb") as f:
        pickle.dump(data, f, protocol=5)
    print(
        f"buildings: built cache near={n_near} (gml={n_gml}) sky={n_sky} "
        f"in {time.time() - t0:.2f}s -> {BLD_CACHE.name}",
        flush=True,
    )
    return data


class Buildings:
    def __init__(self, rebuild=False):
        t0 = time.time()
        if not rebuild and BLD_CACHE.exists():
            with open(BLD_CACHE, "rb") as f:
                data = pickle.load(f)
            print(
                f"buildings: loaded cache ({sum(len(v) for v in data['near'].values())} near, "
                f"{sum(len(v) for v in data['sky'].values())} sky) in {time.time() - t0:.2f}s",
                flush=True,
            )
        else:
            data = _build_cache()
        self.near_buckets = data["near"]
        self.sky_buckets = data["sky"]

    def emit_wall(self, m, ring_group, base, gh, it, col_out):
        pts3 = ring_group
        n = newell(pts3[0])
        if abs(n[1]) > 0.9:  # near-horizontal strip in wall set: treat as roof
            n = np.array([0.0, 1.0 if n[1] >= 0 else -1.0, 0.0], dtype=np.float64)
            tang = np.array([1.0, 0.0, 0.0], dtype=np.float64)
            t, pts = tri3(pts3, n)
        else:
            n[1] = 0.0
            ln = np.linalg.norm(n)
            n = n / ln if ln > 1e-6 else np.array([0.0, 0.0, 1.0], dtype=np.float64)
            t, pts = tri3(pts3, n)
            if len(t) == 0:
                return
            # Only flip fallback footprint prisms via centroid; CityGML walls on L/U/twin towers
            # legitimately face inward toward courtyards/plazas.
            if not it.get("is_gml", False):
                ctr = pts.mean(0)
                if (ctr[0] - it["c"][0]) * n[0] + (ctr[2] - it["c"][1]) * n[2] < 0:
                    n = -n
                    t = orient_cw(pts, t, n)
            tang = np.array([n[2], 0.0, -n[0]], dtype=np.float64)
        if len(t) == 0:
            return
        u = pts @ tang
        v = pts[:, 1] - base
        if col_out is not None:
            col_out.append(pts[t])
        m.face(
            pts,
            t,
            n,
            np.column_stack([u, v]),
            it["tint"][:3] + (it["flags"] / 255.0,),
            (it["arch"], gh, it["seed"], it["top"] - base),
        )

    def emit_roof(self, m, ring_group, it):
        pts3 = ring_group
        n = newell(pts3[0])
        if n[1] < 0:
            n = -n
        t, pts = tri3(pts3, n)
        if len(t) == 0:
            return
        m.face(pts, t, n, np.column_stack([pts[:, 0], pts[:, 2]]), (1, 1, 1, 0), (it["arch"], 0, it["seed"], 0))

    def add(self, cx, cz, S, extra):
        x0, z0 = cx * CHUNK, cz * CHUNK
        shell, far, sky = Mesh(), Mesh(), Mesh()
        col, occ_v, occ_i = [], [], []
        nov = 0

        # Each near building belongs to exactly ONE owning chunk (zero border overlap/duplicates).
        for it in self.near_buckets.get((cx, cz), ()):
            for ring_group in it["walls"]:
                self.emit_wall(shell, ring_group, it["base"], it["gh"], it, col)
            for ring_group in it["roofs"]:
                self.emit_roof(shell, ring_group, it)
            for tx, ty, tz in it["tanks"]:
                self.tank(shell, (tx, ty, tz), it["seed"])
            fp = it["fp_occ"]
            if fp is not None and len(fp) >= 3:
                h = min(it["h"], 45.0)
                a = np.column_stack([fp[:, 0], np.full(len(fp), it["base"], dtype=np.float32), fp[:, 1]])
                b = np.column_stack([fp[:, 0], np.full(len(fp), it["base"] + h, dtype=np.float32), fp[:, 1]])
                n = len(fp)
                v = np.concatenate([a, b]).astype(np.float32)
                ii = []
                for i in range(n):
                    j = (i + 1) % n
                    tri_pair = np.array([[i, j, n + j], [i, n + j, n + i]], dtype=np.int32)
                    # Orient occluder quads outward (CW from exterior)
                    edge = fp[j] - fp[i]
                    out_n = np.array([edge[1], 0.0, -edge[0]], dtype=np.float64)
                    mid = (fp[i] + fp[j]) * 0.5
                    if (mid[0] - it["c"][0]) * out_n[0] + (mid[1] - it["c"][1]) * out_n[2] < 0:
                        out_n = -out_n
                    tri_pair = orient_cw(v, tri_pair, out_n)
                    ii.append(tri_pair + nov)
                # Store occluder vertices in chunk-local XZ coordinates
                v[:, 0] -= x0
                v[:, 2] -= z0
                occ_v.append(v)
                occ_i.append(np.concatenate(ii))
                nov += len(v)
            self.box(far, it, False)

        # Skyline towers belong to their own owning chunk (non-overlapping across chunks).
        # Nearby chunks' skyline towers are streamed/rendered together by world.gd.
        for it in self.sky_buckets.get((cx, cz), ()):
            self.box(sky, it, True)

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
            col_arr = np.concatenate(col).astype(np.float32)
            col_arr[:, :, 0] -= x0
            col_arr[:, :, 2] -= z0
            extra.setdefault("_arrays", {})["col_solid"] = (col_arr, "<f4")
        if occ_v:
            extra.setdefault("_arrays", {})["occ_v"] = (np.concatenate(occ_v).astype(np.float32), "<f4")
            extra["_arrays"]["occ_i"] = (np.concatenate(occ_i).astype(np.int32), "<i4")

    def box(self, m, it, silhouette):
        """Footprint prism with outward normals and along-wall u, capped at the top."""
        fp = it["fp_far"]
        if fp is None or len(fp) < 3:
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
            n = np.array([d[1], 0.0, -d[0]], dtype=np.float64)
            ctr = (a + b) * 0.5
            if (ctr[0] - it["c"][0]) * n[0] + (ctr[1] - it["c"][1]) * n[2] < 0:
                n = -n
            v = np.array(
                [[a[0], base, a[1]], [b[0], base, b[1]], [b[0], base + h, b[1]], [a[0], base + h, a[1]]],
                dtype=np.float32,
            )
            u0 = float(a @ d)
            uv = np.array([[u0, 0], [u0 + ln, 0], [u0 + ln, h], [u0, h]], dtype=np.float32)
            ii = orient_cw(v, np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int32), n)
            cust = (GLASS if silhouette else it["arch"] + 100, it["gh"], it["seed"], h)
            col = (0, 0, 0, 0) if silhouette else it["tint"][:3] + (0.0,)
            m.face(v, ii, n, uv, col, cust)
        cap = earcut.triangulate_float64(fp.astype(np.float64), np.array([len(fp)], np.uint32))
        if len(cap) > 0:
            cap = cap.reshape(-1, 3).astype(np.int32)
            v = np.column_stack([fp[:, 0], np.full(len(fp), base + h, dtype=np.float32), fp[:, 1]])
            up = np.array([0.0, 1.0, 0.0], dtype=np.float64)
            cap = orient_cw(v, cap, up)
            uv = np.column_stack([fp[:, 0], fp[:, 1]])
            m.face(v, cap, up, uv, (1, 1, 1, 0), (90 if silhouette else it["arch"] + 100, 0, it["seed"], 0))

    def tank(self, m, center, seed):
        """Rooftop water tank: cylinder + conical cap with valid outward per-vertex normals."""
        cx, y, cz = center
        r, h = 2.0, 4.6
        k = 10
        an = np.linspace(0, 2 * np.pi, k, endpoint=False)
        cs, sn = np.cos(an), np.sin(an)
        bot = np.column_stack([cx + r * cs, np.full(k, y + 0.9), cz + r * sn])
        top = np.column_stack([cx + r * cs, np.full(k, y + 0.9 + h), cz + r * sn])
        nrm_side = np.column_stack([cs, np.zeros(k), sn])
        v_side = np.concatenate([bot, top]).astype(np.float32)
        n_side = np.concatenate([nrm_side, nrm_side]).astype(np.float32)
        i_side = []
        for i in range(k):
            j = (i + 1) % k
            out_n = np.array([cs[i] + cs[j], 0.0, sn[i] + sn[j]], dtype=np.float64)
            quad = orient_cw(v_side, np.array([[i, j, k + j], [i, k + j, k + i]], dtype=np.int32), out_n)
            i_side.append(quad)
        m.face(v_side, np.concatenate(i_side), n_side, np.zeros((len(v_side), 2)), (0.35, 0.27, 0.2, 0), (90, 0, seed, 0))

        # Conical cap
        apex = np.array([[cx, y + h + 2.2, cz]], dtype=np.float32)
        v_cap = np.concatenate([top, apex]).astype(np.float32)
        cone_slope = r / 1.3
        n_cap_ring = np.column_stack([cs, np.full(k, cone_slope), sn])
        n_cap_ring /= np.linalg.norm(n_cap_ring, axis=1, keepdims=True)
        n_cap = np.concatenate([n_cap_ring, [[0.0, 1.0, 0.0]]]).astype(np.float32)
        i_cap = []
        for i in range(k):
            j = (i + 1) % k
            out_n = np.array([cs[i] + cs[j], cone_slope * 2.0, sn[i] + sn[j]], dtype=np.float64)
            tri = orient_cw(v_cap, np.array([[i, j, k]], dtype=np.int32), out_n)
            i_cap.append(tri)
        m.face(v_cap, np.concatenate(i_cap), n_cap, np.zeros((len(v_cap), 2)), (0.28, 0.22, 0.17, 0), (90, 0, seed, 0))
