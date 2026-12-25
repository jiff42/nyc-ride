"""Build the global 2D surface layers and height fields used by every later step.

Output: build/layers.pkl  (shapely geometry per class, structures, OSM ways)
        build/heights.npz (1 m rasters: road, land, transverse, water)
"""
import json
import pickle
import warnings

import numpy as np
import shapely
from rasterio import features
from rasterio.transform import from_origin
from scipy import ndimage
from shapely.geometry import LineString, MultiPolygon, Point, Polygon, box, shape
from shapely.ops import unary_union

from common import AREA_LL, BUILD, CACHE, ll2w, load_json
from prep import DX0, DZ0, DX1, DZ1

warnings.filterwarnings("ignore")

KERB_W = 0.2
KERB_H = 0.15

# class ids shared with the ground shader and World.surface_at
ROAD, BIKEPATH, KERB, WALK, HEX, PATH, GRASS, PLAZA, LOT, DIRT, PIER, ROCK, SPORT, COBBLE, WATER, BUILDING = range(16)


def to_world(g):
    return shapely.transform(shapely.force_2d(g), lambda c: np.column_stack(ll2w(c[:, 0], c[:, 1])))


def layer(name):
    out = []
    for f in load_json(name + ".geojson")["features"]:
        if f["geometry"]:
            g = shapely.make_valid(to_world(shape(f["geometry"])))
            out.append((g, f["properties"]))
    return out


def polys(g):
    if g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    if hasattr(g, "geoms"):
        return [p for q in g.geoms for p in polys(q)]
    return []


def clean(g, tol=0.05, eps=0.01, min_area=0.3):
    g = shapely.set_precision(g, eps)
    g = shapely.simplify(g, tol, preserve_topology=True)
    ps = [p for p in polys(shapely.make_valid(g)) if p.area > min_area]
    return MultiPolygon(ps)


def osm_ways():
    out = []
    for e in json.load(open(CACHE / "osm_ways.json"))["elements"]:
        if e["type"] != "way" or len(e.get("geometry", [])) < 2:
            continue
        c = np.array([(p["lon"], p["lat"]) for p in e["geometry"]])
        x, z = ll2w(c[:, 0], c[:, 1])
        out.append(dict(id=e["id"], tags=e.get("tags", {}), nodes=e["nodes"], pts=np.column_stack([x, z])))
    return out


def osm_areas(fn="osm_areas.json"):
    """Closed ways and multipolygon relations as (polygon, tags, id)."""
    out = []
    for e in json.load(open(CACHE / fn))["elements"]:
        t = e.get("tags", {})
        if e["type"] == "way":
            g = e.get("geometry", [])
            if len(g) >= 4 and g[0] == g[-1]:
                c = np.array([(p["lon"], p["lat"]) for p in g])
                out.append((shapely.make_valid(Polygon(np.column_stack(ll2w(c[:, 0], c[:, 1])))), t, e["id"]))
        elif e["type"] == "relation":
            rings = {"outer": [], "inner": []}
            for m in e.get("members", []):
                if m["type"] == "way" and m.get("geometry") and len(m["geometry"]) > 1:
                    c = np.array([(p["lon"], p["lat"]) for p in m["geometry"]])
                    rings["inner" if m.get("role") == "inner" else "outer"].append(
                        LineString(np.column_stack(ll2w(c[:, 0], c[:, 1]))))
            if not rings["outer"]:
                continue
            o = unary_union(list(shapely.polygonize(rings["outer"]).geoms))
            i = unary_union(list(shapely.polygonize(rings["inner"]).geoms)) if rings["inner"] else None
            if i is not None and not i.is_empty:
                o = o.difference(i)
            if not o.is_empty:
                out.append((shapely.make_valid(o), t, e["id"]))
    return out


TF = from_origin(DX0, DZ0, 1.0, -1.0)   # row = z - DZ0, col = x - DX0
SHAPE = (int(DZ1 - DZ0), int(DX1 - DX0))


def rast(g, touched=False):
    ps = polys(g)
    if not ps:
        return np.zeros(SHAPE, bool)
    return features.rasterize(ps, out_shape=SHAPE, transform=TF, all_touched=touched).astype(bool)


def nconv(d, m, sigmas):
    """Normalised gaussian blur over mask, falling back to wider kernels where the mask is thin."""
    out = np.zeros_like(d)
    have = np.zeros(d.shape, np.float32)
    mf = m.astype(np.float32)
    for s in sigmas:
        w = ndimage.gaussian_filter(mf, s, truncate=3)
        v = ndimage.gaussian_filter(d * mf, s, truncate=3) / np.maximum(w, 1e-6)
        a = np.clip(w * 6, 0, 1) * (1 - have)
        out += v * a
        have += a
    idx = ndimage.distance_transform_edt(have < 0.02, return_distances=False, return_indices=True)
    return (out / np.maximum(have, 1e-6))[tuple(idx)]


def sstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def find_underpasses(ways, cpark, keep, dem):
    """Paths that dive under a drive (corridors), and footbridges whose deck the lidar removed."""
    def hs(p):
        return float(ndimage.map_coordinates(dem, [[p[1] - DZ0 - .5], [p[0] - DX0 - .5]], order=1, mode="nearest")[0])

    hw = [w for w in ways if w["tags"].get("highway") not in (None, "steps", "proposed", "construction", "elevator", "corridor")
          and LineString(w["pts"]).intersects(cpark)]
    ends = {}
    for w in hw:
        for k in (0, -1):
            ends.setdefault(w["nodes"][k], []).append((w, k))

    def follow(w, k, dist):
        """Points continuing past end k of way w, choosing the straightest successor."""
        out, cur, seen = [], w, {w["id"]}
        pts = w["pts"] if k == -1 else w["pts"][::-1]
        d = pts[-1] - pts[-2]
        node, at = w["nodes"][k], pts[-1]
        while dist > 0:
            best, bd = None, 0.6
            for (n, kk) in ends.get(node, []):
                if n["id"] in seen:
                    continue
                q = n["pts"] if kk == 0 else n["pts"][::-1]
                e = q[1] - q[0]
                c = float(np.dot(d, e) / (np.linalg.norm(d) * np.linalg.norm(e) + 1e-9))
                if c > bd:
                    best, bd = (n, kk, q), c
            if best is None:
                out.append(at + d / np.linalg.norm(d) * dist)
                break
            n, kk, q = best
            seen.add(n["id"])
            out += list(q[1:])
            dist -= LineString(q).length
            node, at, d = n["nodes"][-1 if kk == 0 else 0], q[-1], q[-1] - q[-2]
        return out

    cands = []
    for w in hw:
        t = w["tags"]
        l = LineString(w["pts"])
        if t.get("tunnel") == "yes":
            cands.append((w, l.interpolate(0.5, normalized=True)))
    bridges = [w for w in hw if w["tags"].get("bridge") == "yes"]
    for b in bridges:
        lb = LineString(b["pts"])
        nb = set(b["nodes"])
        for w in hw:
            if w is b or nb & set(w["nodes"]) or w["tags"].get("bridge") == "yes" or w["tags"].get("tunnel") == "yes":
                continue
            l = LineString(w["pts"])
            if l.intersects(lb):
                i = l.intersection(lb)
                cands.append((w, i if i.geom_type == "Point" else i.centroid))
    under = []
    for w, m in cands:
        t = w["tags"]
        top = hs((m.x, m.y))
        full = LineString(np.array(follow(w, 0, 70)[::-1] + list(w["pts"]) + follow(w, -1, 70)))
        s = full.project(m)
        ds = np.arange(0, 68, 0.5)
        res = []
        for sg in (-1, 1):
            v = [hs(full.interpolate(max(0, min(full.length, s + sg * d))).coords[0]) for d in ds]
            i = next((i for i, x in enumerate(v) if x < top - 2.3), None)
            res.append(None if i is None else (ds[i], min(v[i:i + 10])))
        if None in res or res[0][0] + res[1][0] < 3:
            continue
        # the lidar ramp starts inside the arch, so the portal sits just before the low point
        a, b = s - res[0][0] + 0.6, s + res[1][0] - 0.6
        n = max(2, int((b - a) / 4) + 1)
        line = LineString([full.interpolate(v) for v in np.linspace(a, b, n)])
        hwt = t["highway"]
        width = 11.0 if hwt in ("secondary", "tertiary") else 5.0 if hwt in ("bridleway", "pedestrian") else 4.0
        if t.get("name") == "Bethesda Arcade":
            continue
        zone = LineString([full.interpolate(a), *line.coords[1:-1], full.interpolate(b)]).buffer(width / 2 + 3.0, cap_style="flat", join_style="mitre")
        under.append(dict(line=line, width=width, ha=res[0][1], hb=res[1][1], top=top, zone=zone, kind=hwt, name=t.get("name", "")))
    # parallel carriageway and footways of one transverse become one tunnel
    merged = []
    for u in sorted(under, key=lambda u: -u["width"]):
        host = next((m for m in merged if m["line"].distance(u["line"].centroid) < m["width"] / 2 + 5
                     and (m["width"] > 8 or m["line"].distance(u["line"].centroid) < 3)), None)
        if host is None:
            merged.append(u)
        elif host["width"] == 11.0:
            host["width"] = 14.0
            host["zone"] = host["line"].buffer(10.0, cap_style="flat", join_style="mitre")
    for u in merged:
        c = u["line"].centroid
        print(f"underpass {u['kind']} {u['name']} at {c.x:.0f},{c.y:.0f} len {u['line'].length:.0f} w {u['width']} top {u['top']:.1f} ends {u['ha']:.1f} {u['hb']:.1f}")
    foot = []
    for b in bridges:
        l = LineString(b["pts"])
        if b["tags"]["highway"] not in ("footway", "path", "pedestrian") or l.length < 6:
            continue
        v = [hs(l.interpolate(f, normalized=True).coords[0]) for f in np.linspace(0, 1, 15)]
        if min(v) < min(v[0], v[-1]) - 1.2:
            foot.append(dict(line=l, name=b["tags"].get("name", ""), h=(v[0], v[-1]), width=float(b["tags"].get("width", 4))))
            print("footbridge", b["tags"].get("name"), [round(x, 1) for x in v])
    return merged, foot


def main():
    area = Polygon([tuple(map(float, ll2w(*p))) for p in AREA_LL])
    keep = area.buffer(340)

    def near(gs):
        return [(g, p) for g, p in gs if g.intersects(keep)]

    ways = osm_ways()
    areas = osm_areas()
    cpark = max((g for g, t, _ in areas if t.get("name") == "Central Park" and t.get("leisure") == "park"), key=lambda g: g.area)

    # --- structures -----------------------------------------------------------
    structs = near(layer("transport_structure"))
    decks, caps, foot = [], [], []
    seeds = {"highway": (-730, -972), "cruise": (-1279, 127), "pabt_a": (-1093, 1152), "pabt_b": (-979, 1159),
             "pabt_c": (-1083, 1178), "park_viaduct": (411, 1702), "highline": (-1820, 1602)}
    park_structs = []
    for g, p in structs:
        c = g.centroid
        k = [n for n, s in seeds.items() if abs(c.x - s[0]) < 3 and abs(c.y - s[1]) < 3]
        if k:
            decks.append((k[0], g))
        elif p["feat_code"] == "2330":
            foot.append(g)
        elif p["feat_code"] == "2300":
            (park_structs if cpark.contains(c) else caps).append(g)
    deck_u = unary_union([g for n, g in decks if n != "highline"])
    cap_u = unary_union(caps)
    foot_u = unary_union(foot)

    # --- roads ----------------------------------------------------------------
    trans_lines = unary_union([to_world(shape(f["geometry"])) for f in load_json("centerline.geojson")["features"]
                               if f["geometry"] and "TRANSVERSE" in (f["properties"]["full_street_name"] or "")])
    dyer_lines = unary_union([to_world(shape(f["geometry"])) for f in load_json("centerline.geojson")["features"]
                              if f["geometry"] and f["properties"]["from_level_code"] == "9" and f["properties"]["to_level_code"] == "9"
                              and "TRANSVERSE" not in (f["properties"]["full_street_name"] or "")])
    roadA, roadB, elev = [], [], []
    for g, p in near(layer("roadbed")):
        in_deck = g.intersection(deck_u).area / g.area if g.area else 0
        if in_deck > 0.6:
            elev.append(g)
            continue
        c = g.buffer(-2.5)
        c = c if not c.is_empty else g
        tl = c.intersection(trans_lines).length
        if cpark.buffer(-6).intersection(g).area > 0.5 * g.area and tl > 12 and tl > 0.4 * g.length / 2.6:
            roadB.append(g)
        elif c.intersection(dyer_lines).length > 0.3 * g.length / 2.2 and not g.intersection(cap_u).area > 0.5 * g.area:
            roadB.append(g)
        else:
            roadA.append(g)
    roadA = clean(unary_union(roadA).buffer(0.04).buffer(-0.04))
    roadB = clean(unary_union(roadB).buffer(0.04).buffer(-0.04).difference(roadA.buffer(0.01)))
    # the drives stay on top where they cross a transverse
    med = near(layer("median"))
    raised = unary_union([g for g, p in med if p["sub_code"] in ("360020", "360060", "360050", "360030") or
                          (p["sub_code"] == "360080" and g.area > 2)])
    painted = unary_union([g for g, p in med if p["sub_code"] == "360010"])
    grass_med = unary_union([g for g, p in med if p["sub_code"] == "360020"])
    raised = clean(raised.buffer(-0.02), min_area=1.0)
    roadA = clean(roadA.difference(raised))
    road = clean(unary_union([roadA, roadB]))

    kerb = road.buffer(KERB_W, join_style="mitre", mitre_limit=2.0, quad_segs=2)

    walk, path = [], []
    for g, p in near(layer("sidewalk")):
        (path if p["sub_code"] == "380010" else walk).append(g)
    walk = clean(unary_union(walk), 0.08)
    path = clean(unary_union(path).difference(foot_u.buffer(0.3)), 0.08)
    walk = clean(walk.difference(foot_u.buffer(0.3)))

    hyd = near(layer("hydro"))
    river = unary_union([g for g, p in hyd if g.area > 300000])
    lakes = [g for g, p in hyd if g.area <= 300000]
    piers = clean(unary_union([g for g, p in near(layer("hydro_structure")) if g.area > 60]), 0.1)
    river = clean(river.difference(piers), 0.15)
    lakes = [clean(g, 0.12) for g in lakes]
    lakes = [g for g in lakes if g.area > 30]

    park = clean(unary_union([g for g, p in near(layer("park"))] + [cpark]), 0.15)
    openp = [(g, p) for g, p in near(layer("openspace"))]
    opens = clean(unary_union([g for g, p in openp]), 0.15)
    plaza = clean(unary_union([g for g, p in near(layer("plaza"))]), 0.1)

    greenway = []
    for w in ways:
        t = w["tags"]
        if t.get("highway") == "cycleway" and t.get("bridge") != "yes":
            l = LineString(w["pts"])
            if l.intersects(keep) and l.difference(road).length > 0.6 * l.length:
                greenway.append(l.buffer(float(t.get("width", "4.2").split()[0]) / 2 if t.get("width", "4").replace(".", "").isdigit() else 2.1,
                                         quad_segs=4))
    greenway = clean(unary_union(greenway).difference(kerb), 0.08)

    def sel(f):
        return clean(unary_union([g for g, t, _ in areas if f(t) and g.intersects(keep)] or [Polygon()]), 0.15)
    rock = sel(lambda t: t.get("natural") in ("bare_rock", "rock"))
    sport = sel(lambda t: t.get("leisure") in ("pitch",) and t.get("sport") not in ("table_tennis", "chess"))
    sport_dirt = sel(lambda t: t.get("leisure") == "pitch" and t.get("sport") in ("baseball", "softball"))
    play = sel(lambda t: t.get("leisure") == "playground")
    wood = sel(lambda t: t.get("natural") in ("wood", "scrub") or t.get("landuse") == "forest")
    grass = sel(lambda t: t.get("landuse") in ("grass", "flowerbed", "village_green") or t.get("natural") in ("grassland", "shrubbery")
                or t.get("leisure") == "garden")
    bridle = unary_union([LineString(w["pts"]).buffer(2.6) for w in ways
                          if w["tags"].get("highway") == "bridleway" and LineString(w["pts"]).intersects(keep)] or [Polygon()])
    bldg = clean(unary_union([g.buffer(0) for g, p in near(layer("building")) if float(p.get("height_roof") or 0) > 7]), 0.05)

    cp_edge = cpark.boundary.buffer(16)
    hexw = clean(walk.intersection(cp_edge).intersection(cpark.buffer(11)), 0.05) if True else None

    # --- height rasters -------------------------------------------------------
    dem = np.load(BUILD / "dem.npy")
    under, footdecks = find_underpasses(ways, cpark, keep, dem)
    zones = clean(unary_union([u["zone"] for u in under]), 0.02)
    mA, mB = rast(roadA), rast(roadB)
    mwalk, mb = rast(walk), rast(bldg)
    mwater = rast(river)
    mlake = rast(unary_union(lakes))
    mcap = rast(cap_u.buffer(3))
    mdeck = rast(deck_u)
    mpier = rast(piers)
    mpark = rast(park)
    street = (mA | (mwalk & ndimage.binary_dilation(mA, iterations=5))) & ~mcap & ~mB
    HR = nconv(dem, street & ~mb, (4, 10, 25))
    # cells spoilt by the lidar ramp between an upper and a lower level
    mz = rast(zones)
    mzx = rast(unary_union([u["zone"].buffer(1.6, join_style="mitre") for u in under]), True)
    HT = nconv(dem, mB & ~mcap & ~mzx, (4, 10, 25))
    land = ~(mA | mB | mb | mwater | mlake | mzx)
    soft = nconv(dem, land, (1.3, 3, 9, 25))
    hard = nconv(dem, land, (4, 10, 25))
    HL = np.where(mpark, soft, hard)
    m = ndimage.gaussian_filter(mpark.astype(np.float32), 3)
    HL = hard * (1 - m) + soft * m
    dA = ndimage.distance_transform_edt(~mA)
    dW = ndimage.distance_transform_edt(~(mA | (mwalk & (dA < 14))))
    diff = np.abs(HL - HR)
    wall = sstep(1.0, 2.2, diff) * (~mwalk)
    wall = ndimage.gaussian_filter(wall, 1.0)
    HL = HR + (HL - HR) * np.maximum(sstep(0.5, 9.0, dW), wall)
    HL += KERB_H + np.clip(dA, 0, 6) * 0.012 * (dA < 40)
    HP = nconv(dem, mpier & (dem > 0.8), (8, 25, 60))
    pier_d = ndimage.distance_transform_edt(~mpier)
    HL = np.where(mpier, HP + (HL - HP) * 0.0, HL)
    HL = np.where(mpier | mwater, HL, HL)
    # shore land must stay above the river
    HL = np.where(~mwater & (ndimage.distance_transform_edt(~mwater) < 12), np.maximum(HL, 1.6), HL)

    # upper surface over underpasses
    hi = np.zeros(SHAPE, bool)
    for u in under:
        r = rast(u["zone"].buffer(2.5)) & (dem > (max(u["ha"], u["hb"]) + u["top"]) / 2)
        hi |= r
    HZ = nconv(dem, hi & ~mA, (1.5, 4, 10))
    dR = ndimage.distance_transform_edt(~mA)
    HZ = HR + KERB_H + (HZ - HR) * sstep(0.5, 5.0, dR)

    lake_h = []
    for g in lakes:
        r = rast(g)
        lake_h.append(float(np.median(dem[r])) if r.any() else 0.0)
    np.savez(BUILD / "heights.npz", road=HR.astype(np.float32), land=HL.astype(np.float32), trans=HT.astype(np.float32),
             top=HZ.astype(np.float32),
             dem=dem)

    out = dict(area=area, keep=keep, cpark=cpark, road=road, roadA=roadA, roadB=roadB, kerb=kerb, raised=raised,
               grass_med=clean(grass_med), painted=clean(painted, 0.08), walk=walk, hex=hexw, path=path, river=river, lakes=lakes,
               lake_h=lake_h, piers=piers, park=park, opens=opens, plaza=plaza, greenway=greenway, rock=rock, sport=sport,
               sport_dirt=sport_dirt, play=play, wood=wood, grass=grass, bridle=clean(bridle), bldg=bldg, decks=decks, caps=caps,
               foot=foot, park_structs=park_structs, elev=elev, under=under, footdecks=footdecks, zones=zones, ways=ways)
    with open(BUILD / "layers.pkl", "wb") as f:
        pickle.dump(out, f, protocol=5)
    for k in ("road", "roadB", "walk", "path", "greenway", "park", "plaza", "rock", "piers", "river", "bldg", "hex"):
        print(k, round(out[k].area), shapely.get_num_coordinates(out[k]))


if __name__ == "__main__":
    main()
