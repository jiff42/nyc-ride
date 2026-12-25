"""Road graph, lane layout and painted markings.

build/roads.pkl    edges with lanes, crosswalks, walking graph, marks (used by chunks.py)
game/world/data/roads.bin   run-time graph (format documented in game/world/road_graph.gd)
"""
import json
import math
import pickle
import struct
import warnings
import zlib
from collections import defaultdict

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import substring, unary_union

from common import BUILD, CACHE, DATA, ll2w
from ground import Fields, G_LAND, G_ROAD, G_TRANS
from layers import polys

warnings.filterwarnings("ignore")
MOTOR = {"motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link", "secondary", "secondary_link", "tertiary",
         "tertiary_link", "residential", "unclassified", "living_street", "service"}
CLS = ["avenue", "street", "local", "service", "drive", "highway", "cycleway", "path", "bridleway", "pedestrian", "sidewalk", "crossing", "steps"]
BIKE = ["none", "shared", "lane", "protected", "greenway"]
WHITE, YELLOW, GREEN, RED = (0.82, 0.82, 0.80), (0.86, 0.62, 0.12), (0.18, 0.42, 0.24), (0.46, 0.17, 0.14)
# mark kinds understood by marks.gdshader
K_PAINT, K_FILL, K_WEAR, K_PATCH, K_MANHOLE, K_GRATE, K_CRACK, K_STAIN = range(8)


def norm(v):
    return v / (np.linalg.norm(v) + 1e-12)


def kind_of(t, inpark):
    h = t["highway"]
    if t.get("access") == "private" and h == "service":
        return None
    if h in ("motorway", "motorway_link") or (h.startswith("trunk") and "Joe DiMaggio" in t.get("name", "") and float(t.get("layer", 0) or 0) > 0):
        return "highway"
    if h.startswith(("trunk", "primary", "secondary")):
        return "avenue"
    if inpark and h in ("unclassified", "tertiary", "pedestrian", "residential", "service") and "Drive" in t.get("name", ""):
        return "drive"
    if h.startswith("tertiary") or h == "residential" or h == "unclassified":
        return "street"
    if h == "living_street":
        return "local"
    if h == "service":
        return "service"
    if h == "cycleway":
        return "cycleway"
    if h == "bridleway":
        return "bridleway"
    if h == "pedestrian":
        return "pedestrian"
    if h == "steps":
        return "steps"
    if h in ("footway", "path"):
        if t.get("footway") == "crossing":
            return "crossing"
        if t.get("footway") in ("sidewalk", "traffic_island"):
            return "sidewalk"
        return "path"
    return None


class Roads:
    def __init__(self):
        with open(BUILD / "layers.pkl", "rb") as f:
            self.L = pickle.load(f)
        self.F = Fields()
        self.road = self.L["road"]
        self.rparts = np.array(polys(self.road), object)
        self.rtree = shapely.STRtree(self.rparts)
        self.marks = []
        self.rng = np.random.default_rng(7)
        self.signals = {}
        for e in json.load(open(CACHE / "osm_nodes.json"))["elements"]:
            if e.get("tags", {}).get("highway") == "traffic_signals":
                x, z = ll2w(e["lon"], e["lat"])
                self.signals[e["id"]] = (float(x), float(z))

    # ---------------------------------------------------------------- graph
    def contract(self, segs, force):
        """segs: list of (nodes, pts, attrs, key). Join chains through plain degree-2 nodes."""
        inc = defaultdict(list)
        parts = []
        deg = defaultdict(int)
        for nodes, pts, at, key in segs:
            for i, n in enumerate(nodes):
                deg[n] += 1 if i in (0, len(nodes) - 1) else 2
        cut = {n for n, d in deg.items() if d != 2} | force
        for nodes, pts, at, key in segs:
            s = 0
            for i in range(1, len(nodes)):
                if i == len(nodes) - 1 or nodes[i] in cut:
                    parts.append([list(nodes[s:i + 1]), pts[s:i + 1], at, key])
                    s = i
        for i, p in enumerate(parts):
            inc[p[0][0]].append(i)
            inc[p[0][-1]].append(i)
        alive = [True] * len(parts)
        for n in list(inc):
            if n in cut:
                continue
            ii = [i for i in inc[n] if alive[i]]
            if len(ii) != 2 or ii[0] == ii[1]:
                continue
            a, b = parts[ii[0]], parts[ii[1]]
            if a[3] != b[3]:
                continue
            ow = a[2]["oneway"]
            if a[0][-1] != n:
                if b[0][-1] == n:
                    a, b = b, a
                    ii = ii[::-1]
                elif ow:
                    continue
                else:
                    a[0], a[1] = a[0][::-1], a[1][::-1]
            if a[0][-1] != n:
                continue
            if b[0][0] != n:
                if ow:
                    continue
                b[0], b[1] = b[0][::-1], b[1][::-1]
            if len(b[1]) > 1 and shapely.length(LineString(b[1])) > shapely.length(LineString(a[1])):
                at = b[2]
            else:
                at = a[2]
            m = [a[0] + b[0][1:], np.concatenate([a[1], b[1][1:]]), at, a[3]]
            parts[ii[0]] = m
            alive[ii[1]] = False
            e = m[0][-1]
            inc[e] = [ii[0] if k == ii[1] else k for k in inc[e]]
        return [p for i, p in enumerate(parts) if alive[i]]

    def graph(self):
        L = self.L
        ride, walk = [], []
        cp = L["cpark"]
        shapely.prepare(cp)
        shapely.prepare(L["area"])
        area = L["area"].buffer(60)
        shapely.prepare(area)
        for w in L["ways"]:
            t = w["tags"]
            if "highway" not in t:
                continue
            l = LineString(w["pts"])
            if not area.intersects(l):
                continue
            inpark = cp.contains(l.interpolate(0.5, normalized=True))
            k = kind_of(t, inpark)
            if k is None:
                continue
            tun = t.get("tunnel") in ("yes", "underground") and not inpark
            lay = float(str(t.get("layer", "0")).split(";")[0] or 0)
            if tun or t.get("tunnel") == "building_passage" and k in ("path", "sidewalk") or t.get("indoor") == "yes":
                continue
            elevated = (not inpark and lay > 0 and k in ("highway", "avenue", "service", "path", "steps") and
                        any(g.buffer(4).contains(l.interpolate(0.5, normalized=True)) for n, g in L["decks"]))
            if lay < 0 and not inpark:
                elevated = True   # expressway trench: scenery only
            ow = t.get("oneway") in ("yes", "1", "-1")
            pts, nodes = w["pts"], w["nodes"]
            if t.get("oneway") == "-1":
                pts, nodes = pts[::-1], nodes[::-1]
            at = dict(tags=t, kind=k, oneway=ow, name=t.get("name", ""), elevated=elevated)
            key = (k, at["name"], ow, t.get("lanes"), t.get("cycleway:left"), t.get("cycleway:right"), elevated)
            if k not in ("sidewalk", "crossing", "steps"):
                ride.append((nodes, pts, at, key))
            if k in ("sidewalk", "crossing", "steps", "path", "pedestrian") and not elevated:
                walk.append((nodes, pts, at, (k, "")))
        R = self.contract(ride, set())
        W = self.contract(walk, set())
        # keep the largest connected component of each graph
        R = self.largest([e for e in R if not e[2]["elevated"]]) + [e for e in R if e[2]["elevated"]]
        W = self.largest(W)
        self.R, self.W = R, W
        print("ride edges", len(R), "walk edges", len(W))

    @staticmethod
    def largest(E):
        par = {}

        def find(a):
            while par.setdefault(a, a) != a:
                par[a] = par[par[a]]
                a = par[a]
            return a
        for e in E:
            par[find(e[0][0])] = find(e[0][-1])
        size = defaultdict(float)
        for e in E:
            size[find(e[0][0])] += LineString(e[1]).length
        best = max(size, key=size.get)
        out = [e for e in E if find(e[0][0]) == best]
        print("  component keeps", len(out), "of", len(E), "length", round(size[best]), "/", round(sum(size.values())))
        return out

    # ---------------------------------------------------------------- lanes
    def kerbs(self, line, step=3.0, reach=22.0):
        """Distance to the road edge on the left and right at stations along the line."""
        n = max(2, int(line.length / step) + 1)
        s = np.linspace(0, line.length, n)
        p = shapely.get_coordinates(shapely.line_interpolate_point(line, s))
        q = shapely.get_coordinates(shapely.line_interpolate_point(line, np.minimum(s + 0.5, line.length)))
        o = shapely.get_coordinates(shapely.line_interpolate_point(line, np.maximum(s - 0.5, 0)))
        d = q - o
        d /= np.linalg.norm(d, axis=1, keepdims=True) + 1e-9
        left = np.column_stack([d[:, 1], -d[:, 0]])     # left of travel in (x east, z south)
        near = unary_union(list(self.rparts[self.rtree.query(line.buffer(reach), predicate="intersects")]) or [Polygon()])
        near = near.intersection(line.buffer(reach + 5))
        lr = []
        for sg in (1, -1):
            rays = shapely.linestrings(np.stack([p, p + sg * left * reach], 1))
            inter = shapely.intersection(rays, near)
            out = []
            for r, g, a in zip(rays, inter, p):
                w = 0.0
                for part in shapely.get_parts(g):
                    c = shapely.get_coordinates(part)
                    if len(c) and np.min(np.linalg.norm(c - a, axis=1)) < 0.35:
                        w = max(w, part.length)
                out.append(w)
            lr.append(np.array(out))
        return s, lr[0], lr[1]

    def layout(self, at, L, R):
        """Offsets (left positive) of every strip between the kerbs for one block."""
        t = at["tags"]
        W = L + R
        ow = at["oneway"]
        both = t.get("cycleway:both", t.get("cycleway"))
        cl, cr = t.get("cycleway:left", both), t.get("cycleway:right", both)
        good = ("track", "lane")
        strips = []    # from left kerb to right kerb: (type, width, direction)
        try:
            n = int(t.get("lanes", 0))
        except ValueError:
            n = 0
        drive = at["kind"] == "drive"

        def side(c, sname):
            """Kerb-side strips from the kerb inwards."""
            if c == "track":
                contra = t.get(f"cycleway:{sname}:oneway") in ("no",)
                return [("bikeP", 3.0 if contra else 1.9, 1), ("buffer", 0.9, 0), ("park", 2.3, 0)]
            if c == "lane":
                return [("park", 2.3, 0), ("bike", 1.6, 1), ("gap", 0.35, 0)]
            return [("park", 2.3, 0)]
        ls = side(cl if cl in good else None, "left") if not drive else []
        rs = side(cr if cr in good else None, "right") if not drive else []
        if t.get("parking:left") == "no" or t.get("parking:both") == "no":
            ls = [s for s in ls if s[0] != "park"]
        if t.get("parking:right") == "no" or t.get("parking:both") == "no":
            rs = [s for s in rs if s[0] != "park"]
        if at["kind"] in ("service", "highway") or W < 7:
            ls = [s for s in ls if s[0] != "park"]
            rs = [s for s in rs if s[0] != "park"]

        def used():
            return sum(s[1] for s in ls + rs)
        if n == 0:
            n = max(1 if ow else 2, int((W - used()) / 3.4))
        if drive:
            n = 2
        for _ in range(8):
            lw = (W - used()) / n
            if lw >= 2.65:
                break
            pk = [q for q in (rs, ls) if any(s[0] == "park" for s in q)]
            if n > (1 if ow else 2) and lw * n / (n - 1) < 3.7:
                n -= 1
            elif pk:
                q = pk[0]
                q.remove(next(s for s in q if s[0] == "park"))
            elif n > 1:
                n -= 1
            else:
                break
        lw = (W - used()) / n
        if lw > 4.1 and not drive:
            m = int((W - used()) / 3.3)
            if at["kind"] == "avenue" and m > n:
                n = m
                lw = (W - used()) / n
        nb = 0 if ow else n // 2
        nf = n - nb
        if not ow and "lanes:backward" in t and t["lanes:backward"].isdigit():
            b = int(t["lanes:backward"])
            if 0 < b < n:
                nb, nf = b, n - b
        # travelling forward, oncoming traffic is on the left
        seq = ls + [("lane", lw, -1)] * nb + [("lane", lw, 1)] * nf + rs[::-1]
        o = L
        for typ, w, d in seq:
            if typ in ("bikeP", "bike") and not ow and o - w / 2 > 0 and typ != "bikeP":
                d = -1
            strips.append((typ, o - w / 2, w, d))
            o -= w
        return strips

    def lanes(self):
        cross_nodes = defaultdict(list)
        L = self.L
        self.cross = self.crosswalks()
        ctree = shapely.STRtree([c["line"] for c in self.cross]) if self.cross else None
        for e in self.R:
            at = e[2]
            line = LineString(e[1])
            at["line"] = line
            at["strips"], at["trim"] = [], (0.0, line.length)
            at["width"] = 4.0
            k = at["kind"]
            if k in ("cycleway", "path", "bridleway", "pedestrian") or at["elevated"] or line.length < 4:
                at["width"] = {"cycleway": 4.2, "path": 3.5, "bridleway": 5.2, "pedestrian": 6.0}.get(k, 7.0)
                continue
            s, l, r = self.kerbs(line)
            w = l + r
            ok = (l > 0.8) & (r > 0.8)
            if ok.sum() < 2:
                at["width"] = 6.0
                continue
            base = np.percentile(w[ok], 35)
            mid = ok & (w < base * 1.22 + 0.6)
            if mid.sum() < 2:
                mid = ok
            Lm, Rm = float(np.median(l[mid])), float(np.median(r[mid]))
            at["width"] = Lm + Rm
            at["kl"], at["kr"] = Lm, Rm
            at["strips"] = self.layout(at, Lm, Rm)
            a, b = s[mid][0], s[mid][-1]
            # crosswalks clip the painted length and give stop lines
            at["stops"] = [None, None]
            if ctree is not None:
                for ci in ctree.query(line, predicate="intersects"):
                    c = self.cross[ci]
                    p = c["line"].intersection(line)
                    if p.geom_type != "Point":
                        continue
                    t = line.project(p)
                    c["edges"].append(id(e))
                    half = c["w"] / 2 + 0.3
                    if t < line.length * 0.5 and t < 45:
                        a = max(a, t + half)
                        at["stops"][0] = max(at["stops"][0] or 0, t + half)
                    elif line.length - t < 45:
                        b = min(b, t - half)
                        at["stops"][1] = min(at["stops"][1] or 1e9, t - half)
            at["trim"] = (a, b)

    def crosswalks(self):
        L = self.L
        segs = [e for e in self.W if e[2]["kind"] == "crossing"]
        lines = [LineString(e[1]) for e in segs]
        out = []
        m = shapely.line_merge(unary_union(lines))
        for l in shapely.get_parts(m):
            near = unary_union(list(self.rparts[self.rtree.query(l, predicate="intersects")]) or [Polygon()])
            g = l.intersection(near)
            for part in shapely.get_parts(g):
                if part.length < 2.5 or part.geom_type != "LineString":
                    continue
                c = shapely.get_coordinates(part)
                ln = LineString([c[0], c[-1]])
                if ln.length < part.length * 0.9:
                    ln = part
                out.append(dict(line=ln, w=3.6, edges=[], sig=False, marked=True))
        # unmarked crossings by tag
        unm = [LineString(e[1]) for e in segs if e[2]["tags"].get("crossing:markings") == "no" or e[2]["tags"].get("crossing") == "unmarked"]
        ut = shapely.STRtree(unm) if unm else None
        sp = shapely.points(np.array(list(self.signals.values())))
        st = shapely.STRtree(sp)
        for c in out:
            if ut is not None and len(ut.query(c["line"].centroid.buffer(0.7), predicate="intersects")):
                c["marked"] = False
            c["sig"] = len(st.query(c["line"].centroid.buffer(28), predicate="intersects")) > 0
        print("crosswalks", len(out))
        return out

    # ---------------------------------------------------------------- markings
    def mark(self, poly, o, d, hw, color, kind, ln=0.0):
        """poly (N,2) world; frame origin o and direction d; hw half width used for edge anti-aliasing."""
        self.marks.append((np.asarray(poly, np.float64), np.asarray(o, float), norm(np.asarray(d, float)), hw, color, kind, ln, self.rng.random()))

    def stripe(self, line, off, w, color, a, b, dash=None, kind=K_PAINT, pad=0.02):
        """Painted line following an edge at a lateral offset, between stations a and b."""
        if b - a < 0.6:
            return
        spans = [(a, b)]
        if dash:
            on, gap = dash
            n = max(1, int((b - a + gap) / (on + gap)))
            st = (b - a - n * (on + gap) + gap) / 2
            spans = [(a + st + i * (on + gap), a + st + i * (on + gap) + on) for i in range(n)]
        cc = shapely.get_coordinates(line)
        cum = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(cc, axis=0), axis=1))])
        for s0, s1 in spans:
            s = [s0] + [c for c in cum if s0 + .3 < c < s1 - .3] + [s1]
            s2 = [s[0]]
            for v in s[1:]:
                k = int((v - s2[-1]) / 24)
                s2 += list(np.linspace(s2[-1], v, k + 2)[1:])
            p = shapely.get_coordinates(shapely.line_interpolate_point(line, s2))
            q = shapely.get_coordinates(shapely.line_interpolate_point(line, np.minimum(np.array(s2) + .4, line.length)))
            o = shapely.get_coordinates(shapely.line_interpolate_point(line, np.maximum(np.array(s2) - .4, 0)))
            d = q - o
            d /= np.linalg.norm(d, axis=1, keepdims=True) + 1e-9
            lf = np.column_stack([d[:, 1], -d[:, 0]])
            c = p + lf * off
            h = w / 2 + pad
            for i in range(len(c) - 1):
                poly = [c[i] + lf[i] * h, c[i + 1] + lf[i + 1] * h, c[i + 1] - lf[i + 1] * h, c[i] - lf[i] * h]
                self.mark(poly, (c[i] + c[i + 1]) / 2, c[i + 1] - c[i], w / 2, color, kind, np.linalg.norm(c[i + 1] - c[i]) / 2)

    def at_station(self, line, s, off=0.0):
        p = np.array(line.interpolate(s).coords[0])
        q = np.array(line.interpolate(min(line.length, s + 0.5)).coords[0])
        o = np.array(line.interpolate(max(0, s - 0.5)).coords[0])
        d = norm(q - o)
        return p + np.array([d[1], -d[0]]) * off, d

    def glyph(self, shape, p, d, sc, color=WHITE):
        """Symbol polygons defined in (right, forward) metres."""
        r = np.array([-d[1], d[0]])
        for poly in shape:
            w = np.array([p + r * a * sc + d * b * sc for a, b in poly])
            self.mark(w, p, d, 9.0, color, K_FILL)

    def paint(self):
        arrow = [[(-.08, 0), (.08, 0), (.08, 1.9), (-.08, 1.9)], [(-.32, 1.7), (.32, 1.7), (0, 2.9)]]
        left = [[(-.08, 0), (.08, 0), (.08, 1.5), (-.08, 1.5)], [(-.08, 1.34), (-.08, 1.5), (-.5, 1.5), (-.5, 1.34)], [(-.45, 1.05), (-.45, 1.79), (-.95, 1.42)]]
        right = [[(-a, b) for a, b in q] for q in left]

        def ring(cx, cy, r, t=0.05, n=12):
            out = []
            for i in range(n):
                a, b = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n
                out.append([(cx + r * math.cos(a), cy + r * math.sin(a)), (cx + r * math.cos(b), cy + r * math.sin(b)),
                            (cx + (r - t) * math.cos(b), cy + (r - t) * math.sin(b)), (cx + (r - t) * math.cos(a), cy + (r - t) * math.sin(a))])
            return out

        def bar(x0, y0, x1, y1, t=0.055):
            d = norm(np.array([x1 - x0, y1 - y0]))
            n = np.array([-d[1], d[0]]) * t / 2
            return [(x0 + n[0], y0 + n[1]), (x1 + n[0], y1 + n[1]), (x1 - n[0], y1 - n[1]), (x0 - n[0], y0 - n[1])]
        bike = ring(-.42, .3, .28) + ring(.42, .3, .28) + [bar(-.42, .3, -.18, .78), bar(-.18, .78, .24, .78), bar(.24, .78, .42, .3),
                                                          bar(-.18, .78, .02, .3), bar(.02, .3, .24, .78), bar(-.42, .3, .02, .3), bar(.24, .78, .2, .95),
                                                          bar(.1, .97, .32, .97), bar(-.3, .86, -.06, .86), bar(-.18, .78, -.2, .88)]
        bike = [[(a, b * 1.35) for a, b in q] for q in bike]
        chev = [[(-.45, 0), (0, .38), (0, .56), (-.45, .18)], [(.45, 0), (0, .38), (0, .56), (.45, .18)]]
        rng = self.rng
        for e in self.R:
            at = e[2]
            if at["elevated"] or not at["strips"]:
                continue
            line, st, (a, b), k = at["line"], at["strips"], at["trim"], at["kind"]
            if b - a < 5:
                continue
            n = len(st)
            stopf = at.get("stops", [None, None])[1]
            stopb = at.get("stops", [None, None])[0]
            la, lb = a + (1.6 if stopb is not None else 0.3), b - (1.6 if stopf is not None else 0.3)
            for i, (typ, off, w, d) in enumerate(st):
                lo, hi = off + w / 2, off - w / 2      # left and right borders
                nxt = st[i + 1] if i + 1 < n else None
                if typ in ("lane",):
                    self.stripe(line, off, w, (0, 0, 0), a, b, kind=K_WEAR, pad=0)
                    if nxt and nxt[0] == "lane":
                        if nxt[3] != d:
                            for q in (.12, -.12):
                                self.stripe(line, hi + q, .11, YELLOW, la, lb)
                        elif k == "drive":
                            self.stripe(line, hi, .10, WHITE, la, lb)
                        else:
                            near = min(lb, max(la, lb - 14))
                            self.stripe(line, hi, .11, WHITE, la, near, dash=(3.0, 6.0))
                            self.stripe(line, hi, .11, WHITE, near, lb)
                    if k == "avenue" and lb - la > 50 and rng.random() < .5 and d > 0 and stopf is not None:
                        t = at["tags"].get("turn:lanes", "").split("|")
                        ln = [s for s in st if s[0] == "lane" and s[3] > 0]
                        j = ln.index((typ, off, w, d))
                        if len(t) == len(ln) and t[j] in ("left", "right", "through"):
                            for back in (7, 22):
                                p, dd = self.at_station(line, lb - back, off)
                                self.glyph({"left": left, "right": right, "through": arrow}[t[j]], p, dd, 1.25)
                elif typ == "park":
                    # parking lane line towards the traffic side
                    side = hi if off > 0 else lo
                    if nxt and off > 0 and nxt[0] in ("lane",) or off <= 0 and i > 0 and st[i - 1][0] == "lane":
                        if k in ("avenue", "street") and at["width"] > 9.5:
                            self.stripe(line, side, .10, WHITE, la + 2, lb - 2)
                elif typ in ("bike", "bikeP"):
                    green = typ == "bikeP" or zlib.crc32(at["name"].encode()) % 3 != 0
                    if green:
                        self.stripe(line, off, w - .15, GREEN, la, lb + (0 if stopf is None else .6), kind=K_PAINT, pad=0)
                    self.stripe(line, lo, .11, WHITE, la, lb)
                    self.stripe(line, hi, .11, WHITE, la, lb)
                    s = la + 5
                    while s < lb - 4:
                        p, dd = self.at_station(line, s, off)
                        dd = dd * (1 if d > 0 else -1)
                        self.glyph(bike, p, dd, 1.0)
                        self.glyph(arrow, p + dd * 1.9, dd, .62)
                        s += 48
                elif typ == "buffer":
                    self.stripe(line, lo, .10, WHITE, la, lb)
                    self.stripe(line, hi, .10, WHITE, la, lb)
                    s = la + 2
                    while s < lb - 2:
                        p, dd = self.at_station(line, s, off)
                        r = np.array([-dd[1], dd[0]])
                        q0, q1 = p - r * w * .45 - dd * .45, p + r * w * .45 + dd * .45
                        x = norm(q1 - q0)
                        m = np.array([-x[1], x[0]]) * .11
                        self.mark([q0 + m, q1 + m, q1 - m, q0 - m], p, x, .09, WHITE, K_PAINT)
                        s += 3.0
            # shared lane symbols
            t = at["tags"]
            if "shared_lane" in (t.get("cycleway:left"), t.get("cycleway:right"), t.get("cycleway"), t.get("cycleway:both")):
                ln = [s for s in st if s[0] == "lane" and s[3] > 0]
                if ln:
                    s = la + 8
                    while s < lb - 6:
                        p, dd = self.at_station(line, s, ln[-1][1] if t.get("cycleway:left") != "shared_lane" else ln[0][1])
                        self.glyph(bike, p, dd, 1.05)
                        self.glyph(chev, p + dd * 1.8, dd, 1.05)
                        self.glyph(chev, p + dd * 2.35, dd, 1.05)
                        s += 70
            # stop lines
            for which, s, sgn in ((stopf, 1, 1), (stopb, 0, -1)):
                if which is None or k in ("service", "drive"):
                    continue
                lanes = [q for q in st if q[0] in ("lane", "bike", "bikeP") and (q[3] == sgn)]
                if not lanes:
                    continue
                l0 = max(q[1] + q[2] / 2 for q in lanes) - .1
                r0 = min(q[1] - q[2] / 2 for q in lanes) + .1
                sp = which - sgn * 1.2
                pl, d = self.at_station(line, sp, l0)
                pr, d = self.at_station(line, sp, r0)
                h = d * .2
                self.mark([pl + h, pr + h, pr - h, pl - h], (pl + pr) / 2, pr - pl, .3, WHITE, K_PAINT)
            self.wear(line, st, a, b, k)
        for c in self.cross:
            if c["marked"]:
                self.zebra(c)
        self.painted_areas()
        print("marks", len(self.marks))

    def wear(self, line, st, a, b, k):
        """Manholes, utility cuts, cracks, stains and kerb drains."""
        rng = self.rng
        ln = b - a
        lanes = [s for s in st if s[0] == "lane"]
        if not lanes:
            return
        if k != "drive":
            for _ in range(rng.poisson(ln / 26)):
                off = lanes[rng.integers(len(lanes))]
                p, d = self.at_station(line, rng.uniform(a, b), off[1] + rng.uniform(-.8, .8))
                r = .36 if rng.random() < .8 else .3
                self.mark([p + np.array(q) * (r + .06) for q in ((-1, -1), (1, -1), (1, 1), (-1, 1))], p, (1, 0), r, (.2, .2, .2), K_MANHOLE, r)
            for _ in range(rng.poisson(ln / 40)):
                off = lanes[rng.integers(len(lanes))]
                p, d = self.at_station(line, rng.uniform(a, b), off[1] + rng.uniform(-1.2, 1.2))
                w, h = rng.uniform(.5, 1.5), rng.uniform(.8, 5.5)
                r = np.array([-d[1], d[0]])
                self.mark([p - r * w - d * h, p + r * w - d * h, p + r * w + d * h, p - r * w + d * h], p, d, w, (.1, .1, .1), K_PATCH, h)
            for s in (a + .8, b - .8):
                for side in (st[0][1] + st[0][2] / 2 - .3, st[-1][1] - st[-1][2] / 2 + .3):
                    if rng.random() < .75:
                        p, d = self.at_station(line, s, side)
                        r = np.array([-d[1], d[0]])
                        self.mark([p - r * .25 - d * .45, p + r * .25 - d * .45, p + r * .25 + d * .45, p - r * .25 + d * .45], p, d, .25, (.15, .15, .15), K_GRATE, .45)
        for _ in range(rng.poisson(ln / (22 if k != "drive" else 45))):
            off = lanes[rng.integers(len(lanes))]
            p, d = self.at_station(line, rng.uniform(a, b), off[1] + rng.uniform(-1.5, 1.5))
            an = rng.choice([0, math.pi / 2]) + rng.normal(0, .25)
            d = np.array([d[0] * math.cos(an) - d[1] * math.sin(an), d[0] * math.sin(an) + d[1] * math.cos(an)])
            h, w = rng.uniform(1.5, 5), .45
            r = np.array([-d[1], d[0]])
            self.mark([p - r * w - d * h, p + r * w - d * h, p + r * w + d * h, p - r * w + d * h], p, d, w, (.05, .05, .05), K_CRACK, h)

    def zebra(self, c):
        l = c["line"]
        cc = shapely.get_coordinates(l)
        A, B = cc[0], cc[-1]
        x = norm(B - A)
        # bars run along the traffic direction of the crossed edge
        best, bd = np.array([-x[1], x[0]]), None
        for e in self.R:
            if id(e) in c["edges"]:
                ln = e[2]["line"]
                p = l.intersection(ln)
                if p.geom_type == "Point":
                    _, d = self.at_station(ln, ln.project(p))
                    if abs(np.dot(d, x)) < .75:
                        best = d
                break
        d = best
        L = np.linalg.norm(B - A)
        c["dir"] = d
        n = int((L - .5) / 1.2)
        st = (L - (n * 1.2 - .6)) / 2
        for i in range(n):
            m = A + x * (st + .3 + i * 1.2)
            h, w = d * c["w"] / 2, x * .32
            self.mark([m - w - h, m + w - h, m + w + h, m - w + h], m, d, .3, WHITE, K_PAINT, c["w"] / 2)

    def painted_areas(self):
        """Painted medians: outline plus diagonal hatching."""
        for p in polys(self.L["painted"].intersection(self.L["roadA"])):
            if p.area < 3:
                continue
            r = p.minimum_rotated_rectangle
            c = shapely.get_coordinates(r)
            e = max(((c[i + 1] - c[i]) for i in range(2)), key=np.linalg.norm)
            d = norm(e)
            ln = np.linalg.norm(e)
            o = shapely.get_coordinates(p.centroid)[0]
            col = YELLOW if p.area > 25 and self.rng.random() < .35 else WHITE
            ring = p.exterior.simplify(.08)
            rc = shapely.get_coordinates(ring)
            for i in range(len(rc) - 1):
                q = rc[i + 1] - rc[i]
                if np.linalg.norm(q) < .1:
                    continue
                q = norm(q)
                m = np.array([-q[1], q[0]]) * .08
                self.mark([rc[i] + m, rc[i + 1] + m, rc[i + 1] - m, rc[i] - m], (rc[i] + rc[i + 1]) / 2, q, .06, col, K_PAINT)
            dg = norm(d + np.array([-d[1], d[0]]))
            mm = np.array([-dg[1], dg[0]])
            for s in np.arange(-ln / 2, ln / 2, 3.0):
                m = o + d * s
                bar = Polygon([m - dg * 30 + mm * .16, m + dg * 30 + mm * .16, m + dg * 30 - mm * .16, m - dg * 30 - mm * .16]).intersection(p)
                for q in polys(bar):
                    if q.area > .15:
                        self.mark(shapely.get_coordinates(q.exterior)[:-1], m, dg, .15, col, K_PAINT)

    # ---------------------------------------------------------------- output
    def ramps(self):
        """Dropped kerbs: crossing ends, path mouths and driveways. Lowers the land field in place."""
        rb = self.road.boundary
        t = shapely.STRtree(np.array([g for p in polys(self.road) for g in [p.exterior, *p.interiors]], object))
        pts = []
        for e in list(self.W) + [x for x in self.R if x[2]["kind"] in ("path", "cycleway", "bridleway", "service", "pedestrian")]:
            l = LineString(e[1])
            for i in t.query(l, predicate="intersects"):
                g = l.intersection(t.geometries[i])
                pts += [q.coords[0] for q in shapely.get_parts(g) if q.geom_type == "Point"]
        for c in self.cross:
            cc = shapely.get_coordinates(c["line"])
            pts += [tuple(cc[0]), tuple(cc[-1])]
        return np.array(pts)

    def save(self):
        ids = {}
        nodes = []

        def nid(n, p):
            if n not in ids:
                ids[n] = len(nodes)
                nodes.append((float(p[0]), float(p[1]), n in self.signals))
            return ids[n]
        names, nmi = [""], {"": 0}
        E, P, LN = [], [], []
        for e in self.R:
            at = e[2]
            a, b = nid(e[0][0], e[1][0]), nid(e[0][-1], e[1][-1])
            nm = at["name"]
            if nm not in nmi:
                nmi[nm] = len(names)
                names.append(nm)
            st = at["strips"]
            t = at["tags"]
            fac = 0
            vals = [t.get(k) for k in ("cycleway:left", "cycleway:right", "cycleway", "cycleway:both")]
            if at["kind"] in ("cycleway",):
                fac = 4
            elif "track" in vals:
                fac = 3
            elif "lane" in vals:
                fac = 2
            elif "shared_lane" in vals or at["kind"] == "drive":
                fac = 1
            surf = {"path": "park_path", "bridleway": "dirt", "cycleway": "asphalt", "pedestrian": "concrete"}.get(at["kind"], "asphalt")
            pts = np.asarray(at["line"].simplify(.05).coords)
            y = self.F.h(G_ROAD if at["kind"] in ("avenue", "street", "local", "drive", "service") else G_LAND, pts[:, 0], pts[:, 1])
            if "Transverse" in nm:
                y = self.F.h(G_TRANS, pts[:, 0], pts[:, 1])
            lanes = [(q[1], q[2], q[3], {"lane": 0, "bike": 1, "bikeP": 1, "park": 2}[q[0]]) for q in st if q[0] in ("lane", "bike", "bikeP", "park")]
            sp = t.get("maxspeed", "25 mph").split()[0]
            E.append((a, b, len(P), len(pts), len(LN), len(lanes), at["width"], at["line"].length, CLS.index(at["kind"]), int(at["oneway"]), fac,
                      ["asphalt", "concrete", "park_path", "dirt"].index(surf), nmi[nm], int(at["elevated"]),
                      int(sp) if sp.isdigit() else 25, at["trim"][0], at["trim"][1]))
            P += [(float(x), float(h), float(z)) for (x, z), h in zip(pts, y)]
            LN += lanes
        # junction signal flag: any OSM signal within 26 m of a motor junction
        deg = defaultdict(int)
        for e in E:
            if e[8] <= 4 and not e[13]:
                deg[e[0]] += 1
                deg[e[1]] += 1
        sg = shapely.STRtree(shapely.points(np.array(list(self.signals.values()))))
        nodes = [(x, z, bool(s) or (deg[i] >= 3 and len(sg.query(Point(x, z).buffer(26), predicate="intersects")) > 0)) for i, (x, z, s) in enumerate(nodes)]
        # walking graph
        wid, wn, we, wp = {}, [], [], []
        for e in self.W:
            for n, p in ((e[0][0], e[1][0]), (e[0][-1], e[1][-1])):
                if n not in wid:
                    wid[n] = len(wn)
                    wn.append((float(p[0]), float(p[1])))
            pts = np.asarray(LineString(e[1]).simplify(.1).coords)
            we.append((wid[e[0][0]], wid[e[0][-1]], len(wp), len(pts), CLS.index(e[2]["kind"])))
            wp += [(float(x), float(self.F.h(G_LAND, np.array([x]), np.array([z]))[0]), float(z)) for x, z in pts]
        eidx = {id(e): i for i, e in enumerate(self.R)}
        cr = []
        for c in self.cross:
            cc = shapely.get_coordinates(c["line"])
            cr.append((cc[0][0], cc[0][1], cc[-1][0], cc[-1][1], c["w"], int(c["marked"]) | int(c["sig"]) << 1,
                       eidx.get(c["edges"][0], -1) if c["edges"] else -1))
        ny = self.F.h(G_ROAD, np.array([n[0] for n in nodes]), np.array([n[1] for n in nodes]))
        blob = [struct.pack("<4sI", b"NYRG", 1)]

        def arr(a, dt):
            a = np.asarray(a, dt).ravel()
            blob.append(struct.pack("<I", len(a)))
            blob.append(a.tobytes())
        arr([(n[0], h, n[1]) for n, h in zip(nodes, ny)], "<f4")
        arr([int(n[2]) for n in nodes], "<i4")
        E_ = np.array(E, float)
        arr(E_[:, [0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14]], "<i4")
        arr(E_[:, [6, 7, 15, 16]], "<f4")
        arr(P, "<f4")
        arr([(l[0], l[1], l[2], l[3]) for l in LN], "<f4")
        arr([(c[0], c[1], c[2], c[3], c[4]) for c in cr], "<f4")
        arr([(c[5], c[6]) for c in cr], "<i4")
        arr([(x, z) for x, z in wn], "<f4")
        arr(we, "<i4")
        arr(wp, "<f4")
        nb = "\n".join(names).encode()
        blob += [struct.pack("<I", len(nb)), nb]
        (DATA / "roads.bin").write_bytes(b"".join(blob))
        print("roads.bin", sum(map(len, blob)), "nodes", len(nodes), "edges", len(E), "names", len(names))


def main():
    R = Roads()
    R.graph()
    R.lanes()
    R.paint()
    pts = R.ramps()
    np.save(BUILD / "ramps.npy", pts)
    # drop the kerb: re-derive from the untouched copy so reruns do not dig deeper
    z = dict(np.load(BUILD / "heights.npz"))
    if "land0" not in z:
        z["land0"] = z["land"].copy()
        z["top0"] = z["top"].copy()
    from layers import DX0, DZ0, sstep
    for k in ("land", "top"):
        f = z[k + "0"].copy()
        dmin = np.full(f.shape, 9.0, np.float32)
        for x, zz in pts:
            i, j = int(zz - DZ0), int(x - DX0)
            if 4 < i < f.shape[0] - 5 and 4 < j < f.shape[1] - 5:
                I, J = np.mgrid[i - 4:i + 5, j - 4:j + 5]
                d = np.hypot(I + .5 + DZ0 - zz, J + .5 + DX0 - x)
                s = np.s_[i - 4:i + 5, j - 4:j + 5]
                dmin[s] = np.minimum(dmin[s], d)
        w = 1 - sstep(1.3, 3.2, dmin)
        close = np.abs(f - z["road"]) < 0.6
        z[k] = (f - np.where(close, 0.14 * w, 0)).astype(np.float32)
    np.savez(BUILD / "heights.npz", **z)
    R.save()
    with open(BUILD / "roads.pkl", "wb") as f:
        for e in R.R:
            e[2]["tags"] = dict(e[2]["tags"])
        pickle.dump(dict(ride=R.R, walk=R.W, cross=R.cross, marks=R.marks, signals=R.signals), f, protocol=5)


if __name__ == "__main__":
    main()
