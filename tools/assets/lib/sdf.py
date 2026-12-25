"""Signed distance modelling: moulded and welded shapes with fillets, meshed and reduced with exact gradient normals.

Every shape is a function f(P) -> distance for an (N, 3) array, in metres.
"""
import fast_simplification
import numpy as np
from skimage.measure import marching_cubes

from .mesh import Mesh


def _v(a):
    return np.asarray(a, np.float64)


def cone(a, b, ra, rb=None, flat=None):
    """Round-ended tapered tube. flat=(axis, scale) squashes the section along an axis (scale < 1 is thinner)."""
    a, b = _v(a), _v(b)
    rb = ra if rb is None else rb
    ab = b - a
    ll = ab @ ab
    if flat:
        ax = _v(flat[0]) / np.linalg.norm(flat[0])
        k = 1 / flat[1] - 1

    def f(p):
        t = np.clip((p - a) @ ab / ll, 0, 1)
        q = p - a - t[:, None] * ab
        if flat:
            q = q + np.outer(q @ ax, ax) * k
        return np.linalg.norm(q, axis=1) - (ra + (rb - ra) * t)
    return f


def path(points, radii, flat=None):
    pts = [_v(p) for p in points]
    radii = np.broadcast_to(radii, len(pts))
    return union(*[cone(pts[i], pts[i + 1], radii[i], radii[i + 1], flat) for i in range(len(pts) - 1)])


def cyl(a, b, r, edge=0.0):
    """Flat-ended cylinder with rounded edges."""
    a, b = _v(a), _v(b)
    h = np.linalg.norm(b - a) / 2
    d = (b - a) / (2 * h)
    c = (a + b) / 2

    def f(p):
        q = p - c
        t = q @ d
        rad = np.linalg.norm(q - np.outer(t, d), axis=1)
        x, y = rad - r + edge, np.abs(t) - h + edge
        return np.minimum(np.maximum(x, y), 0) + np.hypot(np.maximum(x, 0), np.maximum(y, 0)) - edge
    return f


def box(c, half, edge=0.0, rot=None):
    c, half = _v(c), _v(half)

    def f(p):
        q = p - c
        if rot is not None:
            q = q @ np.asarray(rot)
        q = np.abs(q) - half + edge
        return np.minimum(q.max(1), 0) + np.linalg.norm(np.maximum(q, 0), axis=1) - edge
    return f


def ellipsoid(c, r):
    c, r = _v(c), _v(r)

    def f(p):
        q = (p - c) / r
        k0 = np.linalg.norm(q, axis=1)
        k1 = np.linalg.norm(q / r, axis=1)
        return k0 * (k0 - 1) / np.maximum(k1, 1e-9)
    return f


def torus(c, axis, R, r):
    c, axis = _v(c), _v(axis) / np.linalg.norm(axis)

    def f(p):
        q = p - c
        t = q @ axis
        return np.hypot(np.linalg.norm(q - np.outer(t, axis), axis=1) - R, t) - r
    return f


def union(*fs, k=0.0):
    def f(p):
        d = fs[0](p)
        for g in fs[1:]:
            e = g(p)
            if k:
                h = np.maximum(k - np.abs(d - e), 0) / k
                d = np.minimum(d, e) - h * h * k / 4
            else:
                d = np.minimum(d, e)
        return d
    return f


def cut(a, *bs, k=0.0):
    def f(p):
        d = a(p)
        for g in bs:
            e = -g(p)
            if k:
                h = np.maximum(k - np.abs(d - e), 0) / k
                d = np.maximum(d, e) + h * h * k / 4
            else:
                d = np.maximum(d, e)
        return d
    return f


def intersect(a, b, k=0.0):
    return cut(a, lambda p: -b(p), k=k)


def grow(f, r):
    return lambda p: f(p) - r


def mirror(f, axis=0):
    def g(p):
        q = p.copy()
        q[:, axis] = np.abs(q[:, axis])
        return f(q)
    return g


def gradient(f, p, e=2e-4):
    g = np.stack([f(p + d) - f(p - d) for d in np.eye(3) * e], 1)
    return g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-12)


def mesh(f, lo, hi, step, tris, uv=None, ao=0.0):
    """Mesh f inside lo..hi at the given cell size and reduce to about `tris` triangles."""
    lo, hi = _v(lo), _v(hi)
    B = 16
    nb = np.ceil((hi - lo) / step / B).astype(int)
    n = nb * B + 1
    vol = np.empty(n, np.float32)
    idx = np.stack(np.meshgrid(*[np.arange(k) for k in nb], indexing="ij"), -1).reshape(-1, 3)
    cd = f(lo + (idx + .5) * B * step)
    reach = B * step * 1.05
    o = np.stack(np.meshgrid(*[np.arange(B + 1)] * 3, indexing="ij"), -1).reshape(-1, 3)
    for i, d in zip(idx, cd):
        s = i * B
        sl = tuple(slice(a, a + B + 1) for a in s)
        vol[sl] = d if abs(d) > reach else f(lo + (o + s) * step).reshape(B + 1, B + 1, B + 1)
    v, t, _, _ = marching_cubes(vol, 0.0, spacing=(step,) * 3)
    v = v + lo
    t = t[:, ::-1]
    if len(t) > tris:
        v, t = fast_simplification.simplify(v.astype(np.float32), t.astype(np.int32), target_count=int(tris), agg=3 if tris >= 1500 else 9)
        v = v.astype(np.float64)
    for _ in range(3):
        v = v - gradient(f, v) * np.clip(f(v), -step, step)[:, None]
    nrm = gradient(f, v)
    fn = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
    if (fn * nrm[t[:, 0]]).sum() < 0:
        t = t[:, ::-1]
        fn = -fn
    t = t[np.linalg.norm(fn, axis=1) > 1e-12]
    m = Mesh(v, nrm, np.zeros((len(v), 2)) if uv is None else uv(v), None, t)
    if ao:
        occ = np.clip(f(v + nrm * ao) / ao, 0, 1) * .6 + np.clip(f(v + nrm * ao * 3) / (ao * 3), 0, 1) * .4
        m.shade(.45 + .55 * occ)
    return m
