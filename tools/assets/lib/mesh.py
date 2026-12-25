"""Small mesh kit. Author space: +X right, +Y forward, +Z up, metres. glb.py converts to glTF axes."""
import mapbox_earcut as earcut
import numpy as np


def rot(axis, deg):
    a = np.asarray(axis, float)
    a = a / np.linalg.norm(a)
    t = np.radians(deg)
    K = np.array([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])
    return np.eye(3) + np.sin(t) * K + (1 - np.cos(t)) * K @ K


def align(d, up=(0, 0, 1)):
    """Rotation whose Z column is d."""
    d = np.asarray(d, float)
    d = d / np.linalg.norm(d)
    u = np.asarray(up, float)
    if abs(d @ u) > .99:
        u = np.array([0, 1., 0])
    x = np.cross(u, d)
    x /= np.linalg.norm(x)
    return np.stack([x, np.cross(d, x), d], 1)


class Mesh:
    def __init__(self, pos, nrm, uv, col, idx):
        self.pos, self.nrm, self.uv = np.asarray(pos, float), np.asarray(nrm, float), np.asarray(uv, float)
        self.col = np.ones((len(self.pos), 4)) if col is None else np.asarray(col, float)
        self.idx = np.asarray(idx, np.int64).reshape(-1, 3)

    @property
    def tris(self):
        return len(self.idx)

    def copy(self):
        return Mesh(self.pos.copy(), self.nrm.copy(), self.uv.copy(), self.col.copy(), self.idx.copy())

    def shade(self, k):
        self.col[:, :3] *= np.asarray(k).reshape(len(self.pos), -1)
        return self

    def tint(self, rgb):
        self.col[:, :3] *= np.asarray(rgb)
        return self

    def move(self, *d):
        self.pos = self.pos + np.asarray(d[0] if len(d) == 1 else d, float)
        return self

    def turn(self, R):
        self.pos, self.nrm = self.pos @ R.T, self.nrm @ R.T
        return self

    def scale(self, s):
        s = np.broadcast_to(np.asarray(s, float), 3)
        self.pos = self.pos * s
        n = self.nrm / s
        self.nrm = n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
        if np.prod(s) < 0:
            self.idx = self.idx[:, ::-1]
        return self

    def region(self, r):
        """Map 0..1 UVs into the atlas rectangle (u0, v0, u1, v1)."""
        u0, v0, u1, v1 = r
        self.uv = self.uv * [u1 - u0, v1 - v0] + [u0, v0]
        return self

    def planar(self, r, axes=(0, 1), scale=None):
        """Project UVs along an axis, fitted (or scaled in metres per region) to an atlas rectangle."""
        q = self.pos[:, list(axes)]
        lo = q.min(0)
        size = np.maximum(q.max(0) - lo, 1e-9) if scale is None else np.array([scale, scale])
        self.uv = np.clip((q - lo) / size, 0, 1) if scale is None else np.abs(((q - lo) / size) % 2 - 1)
        return self.region(r)


def join(ms):
    ms = [m for m in ms if m is not None]
    off = np.cumsum([0] + [len(m.pos) for m in ms[:-1]])
    return Mesh(np.concatenate([m.pos for m in ms]), np.concatenate([m.nrm for m in ms]),
                np.concatenate([m.uv for m in ms]), np.concatenate([m.col for m in ms]),
                np.concatenate([m.idx + o for m, o in zip(ms, off)]))


def creased(v, faces, uv=None, crease=38):
    """Build a mesh from polygons, splitting vertices where the angle between faces exceeds `crease`.

    uv is per vertex, or per face corner as a list matching `faces`.
    """
    v = np.asarray(v, float)
    tri, tuv = [], []
    for fi, f in enumerate(faces):
        for k in range(1, len(f) - 1):
            tri.append((f[0], f[k], f[k + 1]))
            if uv is not None:
                c = uv[fi] if isinstance(uv, list) else [uv[i] for i in f]
                tuv.append((c[0], c[k], c[k + 1]))
    tri = np.array(tri)
    fn = np.cross(v[tri[:, 1]] - v[tri[:, 0]], v[tri[:, 2]] - v[tri[:, 0]])
    area = np.linalg.norm(fn, axis=1)
    ok = area > 1e-14
    tri, fn, area = tri[ok], fn[ok], area[ok]
    tuv = np.array(tuv)[ok] if uv is not None else np.zeros((len(tri), 3, 2))
    un = fn / area[:, None]
    _, vid = np.unique(np.round(v, 7), axis=0, return_inverse=True)
    vid = vid.reshape(-1)
    order = [[] for _ in range(vid.max() + 1)]
    for t, tr in enumerate(tri):
        for i in tr:
            order[vid[i]].append(t)
    cos = np.cos(np.radians(crease))
    P, N, U, I, key = [], [], [], [], {}
    for t, tr in enumerate(tri):
        row = []
        for c, i in enumerate(tr):
            adj = np.array(order[vid[i]])
            use = adj[un[adj] @ un[t] > cos]
            n = fn[use].sum(0)
            n = n / max(np.linalg.norm(n), 1e-12)
            k = (vid[i], *np.round(n, 3), *np.round(tuv[t, c], 5))
            if k not in key:
                key[k] = len(P)
                P.append(v[i]), N.append(n), U.append(tuv[t, c])
            row.append(key[k])
        I.append(row)
    return Mesh(P, N, U, None, I)


def lathe(profile, n=32, arc=360, crease=38, vs=None, turns=1.0):
    """Revolve [(radius, z)] around Z. U runs around `turns` times, V along the profile (or given in vs)."""
    pr = np.asarray(profile, float)
    full = arc >= 360
    a = np.radians(np.linspace(0, arc, n + 1))
    m = len(pr)
    v = np.stack([np.outer(np.cos(a), pr[:, 0]), np.outer(np.sin(a), pr[:, 0]), np.tile(pr[:, 1], (n + 1, 1))], -1).reshape(-1, 3)
    if full:
        v[n * m:] = v[:m]
    if vs is None:
        s = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(pr, axis=0), axis=1))])
        vs = s / max(s[-1], 1e-9)
    faces, uv = [], []
    for i in range(n):
        for j in range(m - 1):
            faces.append((i * m + j, (i + 1) * m + j, (i + 1) * m + j + 1, i * m + j + 1))
            u0, u1 = i / n * turns, (i + 1) / n * turns
            uv.append([(u0, vs[j]), (u1, vs[j]), (u1, vs[j + 1]), (u0, vs[j + 1])])
    return creased(v, faces, uv, crease)


def sweep(pts, r, n=8, closed=False, section=None, crease=50, turns=1.0, cap=True, up=(0, 0, 1), length_u=None):
    """Tube along a polyline with parallel transport. r is a radius or one per point; section overrides the circle."""
    pts = np.asarray(pts, float)
    k = len(pts)
    r = np.broadcast_to(r, k)
    if closed:
        tan = np.roll(pts, -1, 0) - np.roll(pts, 1, 0)
    else:
        tan = np.gradient(pts, axis=0)
    tan /= np.linalg.norm(tan, axis=1, keepdims=True)
    if section is None:
        a = np.linspace(0, 2 * np.pi, n, endpoint=False)
        section = np.stack([np.cos(a), np.sin(a)], 1)
    section = np.asarray(section, float)
    n = len(section)
    R = align(tan[0], up)
    x = R[:, 0]
    rings = []
    for i in range(k):
        x = x - (x @ tan[i]) * tan[i]
        x /= np.linalg.norm(x)
        y = np.cross(tan[i], x)
        rings.append(pts[i] + r[i] * (np.outer(section[:, 0], x) + np.outer(section[:, 1], y)))
    v = np.concatenate(rings)
    seg = np.linalg.norm(np.diff(np.vstack([pts, pts[:1]]) if closed else pts, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    s = s / (length_u or s[-1]) if length_u else s / s[-1] * turns
    faces, uv = [], []
    for i in range(k if closed else k - 1):
        j = (i + 1) % k
        for a in range(n):
            b = (a + 1) % n
            faces.append((i * n + a, i * n + b, j * n + b, j * n + a))
            uv.append([(s[i], a / n), (s[i], (a + 1) / n), (s[i + 1], (a + 1) / n), (s[i + 1], a / n)])
    if cap and not closed:
        faces.append(tuple(range(n))[::-1])
        faces.append(tuple((k - 1) * n + a for a in range(n)))
        cuv = [(.5 + .5 * c[0] / (abs(section).max()), .5 + .5 * c[1] / (abs(section).max())) for c in section]
        uv += [cuv[::-1], cuv]
    return creased(v, faces, uv, crease)


def bezier(p, n=12):
    p = np.asarray(p, float)
    t = np.linspace(0, 1, n)[:, None]
    return (1 - t) ** 3 * p[0] + 3 * (1 - t) ** 2 * t * p[1] + 3 * (1 - t) * t ** 2 * p[2] + t ** 3 * p[3]


def spline(p, n=8):
    """Catmull-Rom through the points."""
    p = np.asarray(p, float)
    q = np.vstack([2 * p[0] - p[1], p, 2 * p[-1] - p[-2]])
    out = []
    for i in range(1, len(q) - 2):
        a, b, c, d = q[i - 1:i + 3]
        t = np.linspace(0, 1, n, endpoint=False)[:, None]
        out.append(.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t ** 2 + (3 * b - a - 3 * c + d) * t ** 3))
    return np.vstack(out + [p[-1:]])


def box(size, bevel=0.0, c=(0, 0, 0)):
    """Box with chamfered edges, UVs unwrapped per side."""
    h = np.asarray(size, float) / 2
    b = min(bevel, h.min() * .99)
    faces, v, uv = [], [], []
    corner = {}
    for ax in range(3):
        o = [(ax + 1) % 3, (ax + 2) % 3]
        for s in (-1, 1):
            q = []
            for a, d in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                p = np.zeros(3)
                p[ax], p[o[0]], p[o[1]] = s * h[ax], a * (h[o[0]] - b), d * (h[o[1]] - b)
                corner[(ax, s, a, d)] = len(v)
                q.append(len(v))
                v.append(p)
            c4 = [(0, 0), (1, 0), (1, 1), (0, 1)]
            faces.append(q if s > 0 else q[::-1])
            uv.append(c4 if s > 0 else c4[::-1])
    if b > 0:
        def cid(ax, sg):
            o = [(ax + 1) % 3, (ax + 2) % 3]
            return corner[(ax, sg[ax], sg[o[0]], sg[o[1]])]
        for ax in range(3):
            a, d = (ax + 1) % 3, (ax + 2) % 3
            for sa in (-1, 1):
                for sd in (-1, 1):
                    s0, s1 = [0] * 3, [0] * 3
                    s0[ax], s1[ax] = -1, 1
                    s0[a] = s1[a] = sa
                    s0[d] = s1[d] = sd
                    f = [cid(a, s0), cid(a, s1), cid(d, s1), cid(d, s0)]
                    faces.append(f if sa * sd < 0 else f[::-1])
                    uv.append([(0, 0), (1, 0), (1, .05), (0, .05)])
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    sg = [sx, sy, sz]
                    f = [cid(0, sg), cid(1, sg), cid(2, sg)]
                    faces.append(f if sx * sy * sz > 0 else f[::-1])
                    uv.append([(0, 0)] * 3)
    v = np.array(v)
    fixed = []
    for f in faces:
        n = np.cross(v[f[1]] - v[f[0]], v[f[2]] - v[f[0]])
        fixed.append(f if n @ v[list(f)].mean(0) >= 0 else f[::-1])
    uv = [u if f is g or list(f) == list(g) else u[::-1] for u, f, g in zip(uv, faces, fixed)]
    return creased(v, fixed, uv, 20 if b == 0 else 30).move(c)


def plate(outline, thick, holes=(), crease=30, uv_scale=None):
    """Extrude a closed 2D outline (counter-clockwise) with holes by `thick`, centred on Z."""
    rings = [np.asarray(outline, float)] + [np.asarray(h, float) for h in holes]
    pts = np.concatenate(rings)
    ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
    tri = earcut.triangulate_float64(pts, ends).reshape(-1, 3).astype(int)
    a, b, c = (pts[tri[:, i]] for i in range(3))
    if ((b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])).sum() < 0:
        tri = tri[:, ::-1]
    n = len(pts)
    v = np.vstack([np.c_[pts, np.full(n, thick / 2)], np.c_[pts, np.full(n, -thick / 2)]])
    lo = pts.min(0)
    size = uv_scale or (pts.max(0) - lo).max()
    puv = (pts - lo) / size
    faces = [tuple(t) for t in tri] + [tuple(t[::-1] + n) for t in tri]
    uv = [[puv[i] for i in t] for t in tri] + [[puv[i] for i in t[::-1]] for t in tri]
    s = 0
    for ri, r in enumerate(rings):
        k = len(r)
        area = np.sum(r[:, 0] * np.roll(r[:, 1], -1) - np.roll(r[:, 0], -1) * r[:, 1])
        out = (area > 0) == (ri == 0)
        for i in range(k):
            i0, i1 = s + i, s + (i + 1) % k
            f = (i0, i0 + n, i1 + n, i1) if out else (i0, i1, i1 + n, i0 + n)
            faces.append(f)
            uv.append([puv[j % n] for j in f])
        s += k
    return creased(v, faces, uv, crease)


def circle(r, n, c=(0, 0), phase=0.0):
    a = np.linspace(0, 2 * np.pi, n, endpoint=False) + phase
    return np.stack([c[0] + r * np.cos(a), c[1] + r * np.sin(a)], 1)
