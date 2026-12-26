"""Parametric bicycles. python3 -m bikes.bicycle   (run from tools/assets)

Author space: bottom bracket at (0, 0, bb), +Y forward, +X right. Each file is shifted so the origin is on the ground
midway between the wheel contacts. Crank angle 0 has the right arm pointing forward.
"""
import json
import sys
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
from PIL import Image

from lib import sdf
from lib.glb import Scene
from lib.mesh import Mesh, align, bezier, box, circle, join, lathe, plate, rot, spline, sweep

from . import atlas
from .atlas import REGION as M

OUT = Path(__file__).resolve().parents[3] / "game/assets/models/bikes"
X = np.array([1.0, 0, 0])
TO_X = np.array([[0, 0, 1.0], [1, 0, 0], [0, 1, 0]])


@dataclass
class Spec:
    name: str
    paint: tuple = (.05, .16, .22)
    wheel: float = .345
    tyre: float = .0185
    bb: float = .278
    stay: float = .432
    front: float = .622
    head_angle: float = 71
    rake: float = .050
    head_tube: float = .135
    axle_crown: float = .390
    seat_angle: float = 73.5
    seat_tube: float = .47
    saddle: float = .715
    stem: float = .08
    stem_rise: float = 8
    spacer: float = .022
    bar: str = "flat"
    step: bool = False
    gears: bool = True
    ring: int = 42
    cog: int = 18
    extras: tuple = ()
    detail: float = 1.0
    colours: dict = field(default_factory=dict)


def polar(o, deg, d):
    return np.asarray(o, float) + d * np.array([0, np.cos(np.radians(deg)), np.sin(np.radians(deg))])


def tooth_ring(teeth, thick, inner, holes=0, seg=4):
    pr = .0127 / (2 * np.sin(np.pi / teeth))
    n = 4 if seg >= 4 else 3
    a = np.linspace(0, 2 * np.pi, teeth * n, endpoint=False)
    r = pr + np.tile([-.0035, .0025, .0042, .0025][:n] if n == 4 else [-.0035, .0018, .0042], teeth)
    out = np.stack([r * np.cos(a), r * np.sin(a)], 1)
    hs = [circle(inner, 12)]
    if holes:
        for k in range(holes):
            t0, t1 = 2 * np.pi * (k + .16) / holes, 2 * np.pi * (k + .84) / holes
            t = np.linspace(t0, t1, seg)
            hs.append(np.vstack([np.stack([np.cos(t), np.sin(t)], 1) * (inner + .014), np.stack([np.cos(t[::-1]), np.sin(t[::-1])], 1) * (pr - .013)]))
    return plate(out, thick, hs), pr


class Bike:
    def __init__(self, s: Spec):
        self.s = s
        self.BB = np.array([0, 0, s.bb])
        self.rear = np.array([0, -np.sqrt(s.stay ** 2 - (s.wheel - s.bb) ** 2), s.wheel])
        self.hub = np.array([0, np.sqrt(s.front ** 2 - (s.wheel - s.bb) ** 2), s.wheel])
        t = np.radians(s.head_angle)
        self.u = np.array([0, -np.cos(t), np.sin(t)])
        self.n = np.array([0, np.sin(t), np.cos(t)])
        foot = self.hub - self.n * s.rake
        self.crown = foot + self.u * np.sqrt(s.axle_crown ** 2 - s.rake ** 2)
        self.ht0 = self.crown + self.u * .012
        self.ht1 = self.ht0 + self.u * s.head_tube
        self.pivot = (self.ht0 + self.ht1) / 2
        self.R = rot(X, 90 - s.head_angle)
        self.sd = np.array([0, -np.cos(np.radians(s.seat_angle)), np.sin(np.radians(s.seat_angle))])
        self.st1 = self.BB + self.sd * s.seat_tube
        self.seat = self.BB + self.sd * s.saddle
        self.shift = np.array([0, -(self.hub[1] + self.rear[1]) / 2, 0])
        self.solid, self.steer, self.forkp, self.cut, self.paintm, self.paintf = [], [], [], [], [], []
        self.chain_info = {}

    def q(self, n):
        return max(5, int(round(n * self.s.detail)))

    def seg(self, a, b, r, mat, n=12, to=None):
        """Plain cylinder between two points in an atlas material."""
        a, b = np.asarray(a, float), np.asarray(b, float)
        L = np.linalg.norm(b - a)
        e = min(.0012, r * .25)
        m = lathe([(0, 0), (r - e, 0), (r, e), (r, L - e), (r - e, L), (0, L)], self.q(n)).turn(align(b - a)).move(a)
        m.region(M[mat])
        (self.solid if to is None else to).append(m)
        return m

    def frame(self):
        s = self.s
        c = sdf.cone
        p, k = [], .016
        ht = sdf.cyl(self.ht0, self.ht1, .0215, .002)
        bb = sdf.cyl(self.BB - X * .036, self.BB + X * .036, .0225, .002)
        st = c(self.BB, self.st1, .0165)
        low = self.ht0 + self.u * .034
        p.append(c(low, self.BB + [0, .010, .012], .0215, .0205, flat=((1, 0, 0), 1.12)))
        if s.step:
            top = self.ht1 - self.u * .055
            mid = self.BB + self.sd * .17
            curve = bezier([top, top + [0, -.18, -.20], mid + [0, .15, .02], mid], 10)
            p.append(sdf.path(curve, np.linspace(.0165, .0145, 10)))
        else:
            top = self.ht1 - self.u * .028
            p.append(c(top, self.BB + self.sd * (s.seat_tube - .045), .0175, .0145, flat=((1, 0, 0), 1.12)))
        gap = s.tyre + .009
        dy = self.rear[1]
        dx = .064
        end = self.rear + [dx, 0, 0]
        sweepback = self.BB + (self.rear - self.BB) * .42
        cs = spline([self.BB + [.018, -.020, 0], self.BB + (self.rear - self.BB) * .17 + [gap + .004, 0, -.004],
                     sweepback + [gap + .012, 0, -.004], end + [-.002, .035, -.006]], 5)
        p.append(sdf.mirror(sdf.path(cs, np.linspace(.0115, .0078, len(cs)), flat=((1, 0, 0), .85))))
        joint = self.BB + self.sd * (s.seat_tube * (.80 if s.step else .88))
        ss = spline([joint + [.012, -.006, 0], joint + (self.rear - joint) * .22 + [gap + .003, 0, 0], end + [-.004, .012, .036]], 7)
        p.append(sdf.mirror(sdf.path(ss, np.linspace(.0085, .0065, len(ss)))))
        bridge = joint + (self.rear - joint) * .20
        p.append(c(bridge - X * (gap + .002), bridge + X * (gap + .002), .0055))
        drop = sdf.union(sdf.cyl(self.rear + X * (dx - .0045), self.rear + X * (dx + .0035), .017, .0015),
                         sdf.box(self.rear + [dx, .024, -.003], (.0035, .022, .009), .002),
                         sdf.box(self.rear + [dx - .001, .008, .024], (.0035, .009, .018), .002), k=.012)
        p.append(sdf.mirror(drop))
        if "long" in s.extras:
            deck = self.deck_z() - .012
            rail = spline([joint + [.020, .0, .03], [.075, joint[1] - .10, deck], [.082, self.rear[1] - .1, deck], [.082, self.rear[1] - .36, deck]], 7)
            p.append(sdf.mirror(sdf.path(rail, .0110)))
            p.append(sdf.mirror(c(end + [.004, -.005, .02], [.080, self.rear[1] - .24, deck], .0085)))
            p.append(sdf.mirror(c(end + [.004, .01, .02], [.080, self.rear[1] + .17, deck], .0085)))
            for y in (self.rear[1] + .20, self.rear[1] - .10, self.rear[1] - .355):
                p.append(c([-.082, y, deck], [.082, y, deck], .008))
        body = sdf.union(ht, bb, st, *p, k=k)
        body = sdf.cut(body, sdf.cyl(self.BB - X * .06, self.BB + X * .06, .017), sdf.cyl(self.st1 - self.sd * .02, self.st1 + self.sd * .05, .0136), k=.001)
        self.body = body
        lo = np.array([-.10, self.rear[1] - (.40 if "long" in s.extras else .05), self.BB[2] - .05])
        hi = np.array([.10, self.ht0[1] + .06, max(self.ht1[2], self.st1[2]) + .03])
        m = sdf.mesh(body, lo, hi, .0046 if s.detail < .6 else (.0035 if s.detail < 1 else .0028), 3300 * min(1, s.detail ** 1.6), ao=.012)
        self.paintm.append(m)
        for a in (self.ht0, self.ht1):
            o = self.u if a is self.ht1 else -self.u
            self.seg(a, a + o * .011, .0225, "black", 20)
        self.seg(self.st1 - self.sd * .012, self.st1 + self.sd * .006, .0195, "black", 20)
        self.seg(self.st1 - self.sd * .02, self.seat - self.sd * .045, .0136, "black", 16)
        self.seg(self.BB - X * .044, self.BB + X * .044, .0205, "graphite", 20)

    def deck_z(self):
        return self.s.wheel * 2 + .075

    def decal(self, f, c, normal, along, size, region, nx=14, ny=5, lift=.0004):
        c, normal, along = np.asarray(c, float), np.asarray(normal, float), np.asarray(along, float)
        along = along / np.linalg.norm(along)
        up = np.cross(normal, along)
        gu, gv = np.meshgrid(np.linspace(-.5, .5, nx), np.linspace(-.5, .5, ny))
        p0 = c + np.outer(gu.ravel() * size[0], along) + np.outer(gv.ravel() * size[1], up) + normal * .05
        p = p0.copy()
        inside = f(p) < 0
        hit = np.zeros(len(p), bool)
        for _ in range(120):
            d = f(p)
            done = hit | (np.abs(d) < .0004)
            step = np.where(inside & ~hit, 1, -1) * np.clip(np.abs(d), .0005, .004)
            p = np.where(done[:, None], p, p + normal * step[:, None])
            crossed = inside != (f(p) < 0)
            hit |= crossed
            inside ^= crossed
            if done.all():
                break
        p = np.where(hit[:, None], p, p0 - normal * .05)
        n = sdf.gradient(f, p)
        i = np.arange((nx - 1) * (ny - 1))
        a = i // (nx - 1) * nx + i % (nx - 1)
        idx = np.concatenate([np.stack([a, a + 1, a + nx + 1], 1), np.stack([a, a + nx + 1, a + nx], 1)])
        m = Mesh(p + n * lift, n, np.stack([gu.ravel() + .5, gv.ravel() + .5], 1), None, idx).region(region)
        fn = np.cross(m.pos[idx[:, 1]] - m.pos[idx[:, 0]], m.pos[idx[:, 2]] - m.pos[idx[:, 0]])
        if (fn * normal).sum() < 0:
            m.idx = m.idx[:, ::-1]
        self.cut.append(m)

    def decals(self):
        low = self.ht0 + self.u * .034
        d = (self.BB - low) / np.linalg.norm(self.BB - low)
        c = low + d * .30
        L = .30
        self.decal(self.body, c, X, -d, (L, L * 96 / 512), atlas.STRIPES)
        self.decal(self.body, c, -X, d, (L, L * 96 / 512), atlas.STRIPES)
        self.decal(self.body, self.ht0 + self.u * self.s.head_tube * .56, self.n, np.array([1.0, 0, 0]), (.030, .0305), atlas.BADGE, 6, 6)
        self.decal(self.body, self.BB + self.sd * .15, X, self.sd, (.10, .015), atlas.SPEC, 8, 3)

    def fork(self):
        s = self.s
        gap = s.tyre + .011
        c = self.crown
        leg = spline([c + [gap + .009, 0, -.004], c + (self.hub - c) * .35 - self.n * .006 + [gap + .012, 0, 0],
                      self.hub + [.0515, -.010, .045], self.hub + [.052, 0, .004]], 6)
        f = sdf.union(sdf.mirror(sdf.path(leg, np.linspace(.0145, .0078, len(leg)), flat=((1, 0, 0), .72))),
                      sdf.cone(c - X * (gap + .006), c + X * (gap + .006), .0145), sdf.cone(c - self.u * .002, c + self.u * .012, .0205),
                      sdf.mirror(sdf.cyl(self.hub + X * .0485, self.hub + X * .0555, .0145, .0015)), k=.014)
        f = sdf.cut(f, lambda q: -(q @ self.u - self.ht0 @ self.u + .0008))
        g = min(c[2] - .02, self.hub[2])
        m = sdf.mesh(f, [-.085, c[1] - .04, g - .03], [.085, self.hub[1] + .035, self.ht0[2] + .01], .0042 if s.detail < .6 else .0028, 1200 * min(1, s.detail ** 1.6), ao=.01)
        self.paintf.append(m)

    def tyre_prof(self):
        s = self.s
        rc = s.wheel - s.tyre
        a = np.radians(np.linspace(-62, 242, self.q(10)))
        pr = [(rc + s.tyre * np.sin(t), -s.tyre * np.cos(t)) for t in a]
        vs = np.clip(np.linspace(-.02, 1.02, len(pr)), 0, 1)
        return pr, vs

    def wheel(self, front):
        s = self.s
        parts, cut = [], []
        n = self.q(48)
        pr, vs = self.tyre_prof()
        parts.append(lathe(pr, n, vs=vs, turns=8, crease=60).turn(TO_X).region(atlas.TYRE))
        ri = s.wheel - 2 * s.tyre - .001
        w = .0115
        dp = .024
        if s.detail >= .3:
            rim = [(ri - dp, 0), (ri - dp + .003, -w * .55), (ri - .012, -w), (ri + .001, -w), (ri + .001, w), (ri - .012, w), (ri - dp + .003, w * .55), (ri - dp, 0)]
            parts.append(lathe(rim, n, crease=30).turn(TO_X).region(M[s.colours.get("rim", "black")]))
        if s.detail < .5:
            for x in (-.004, .004):
                q = Mesh([[x, -ri, -ri], [x, ri, -ri], [x, ri, ri], [x, -ri, ri]], [[np.sign(x), 0, 0]] * 4, [[0, 0], [1, 0], [1, 1], [0, 1]], None,
                         [[0, 1, 2], [0, 2, 3]] if x > 0 else [[0, 2, 1], [0, 3, 2]]).region(atlas.SPOKES)
                cut.append(q)
            return join(parts), join(cut)
        hw = .034 if front else .030
        hr = .013 if front else .016
        prof = [(0, -hw - .012), (.009, -hw - .012), (.010, -hw - .003), (.021, -hw - .002), (.0215, hw - .002), (.021, hw + .002), (.010, hw + .003), (.009, hw + .012), (0, hw + .012)]
        parts.append(lathe(prof, self.q(14)).turn(TO_X).region(M["silver" if s.colours.get("hub") else "black"]))
        ax = .056 if front else .069
        self_ax = lathe([(0, -ax), (.0085, -ax), (.0085, ax), (0, ax)], 8).turn(TO_X).region(M["graphite"])
        parts.append(self_ax)
        N = 20
        for i in range(N):
            t = 2 * np.pi * (i + .5) / N
            side = 1 if i % 2 else -1
            off = (1 if i % 4 < 2 else -1) * 1.15
            a = np.array([side * hw, .0195 * np.cos(t + off), .0195 * np.sin(t + off)])
            b = np.array([side * .001, (ri - dp + .002) * np.cos(t), (ri - dp + .002) * np.sin(t)])
            parts.append(sweep([a, b], .0010, 3, cap=False).region(M["steel" if s.colours.get("hub") else "graphite"]))
            e = (b - a) / np.linalg.norm(b - a)
            parts.append(sweep([b - e * .014, b], .0018, 4, cap=False).region(M["silver"]))
        t = 1.3
        v = np.array([0, np.cos(t), np.sin(t)])
        parts.append(sweep([v * (ri - dp), v * (ri - dp - .038)], .0032, 6).region(M["black"]))
        rr = .080
        x = -hw - .008
        for sg in (1, -1):
            xx = x + sg * .0008
            q = Mesh([[xx, -rr, -rr], [xx, rr, -rr], [xx, rr, rr], [xx, -rr, rr]], [[sg, 0, 0]] * 4, [[0, 0], [1, 0], [1, 1], [0, 1]], None,
                     [[0, 1, 2], [0, 2, 3]] if sg > 0 else [[0, 2, 1], [0, 3, 2]]).region(atlas.ROTOR)
            cut.append(q)
        if "reflectors" in s.extras and s.detail >= .3:
            for t in (.6, .6 + np.pi):
                v = np.array([0, np.cos(t), np.sin(t)])
                parts.append(box((.008, .058, .018), .002).turn(rot(X, np.degrees(t) + 90)).move(v * .23).region(M["amber"]))
        if not front:
            if s.gears:
                rr = sorted(.0127 / (2 * np.sin(np.pi / t)) for t in (s.cog - 5, s.cog - 2, s.cog + 1, s.cog + 5, s.cog + 9, s.cog + 14))
                prof = [(0, -.002)]
                for k, q in enumerate(rr):
                    prof += [(q - .003, -.002), (q - .003, .0015), (q + .0015, .0015), (q + .0015, .0022)]
                prof += [(rr[-1] + .0015, .0025), (.014, .0025), (.014, -.002), (0, -.002)]
                parts.append(lathe(prof, self.q(16), crease=25).turn(TO_X).move((.0495, 0, 0)).region(M["silver"]))
            if not s.gears:
                g, _ = tooth_ring(s.cog, .0025, .012, 0, seg=3)
                parts.append(g.turn(TO_X).move((.046, 0, 0)).region(M["silver"]))
            else:
                g, _ = tooth_ring(s.cog, .0025, .012, seg=3)
                parts.append(g.turn(TO_X).move((.045, 0, 0)).region(M["silver"]))
                parts.append(lathe([(0, -.036), (.036, -.036), (.041, -.030), (.041, .030), (.036, .036), (0, .036)], 18).turn(TO_X).region(M["silver"]))
        return join(parts), join(cut)

    def pads(self):
        """Disc calipers on the left."""
        if self.s.detail < .5:
            return
        for hub, x, to, d in ((self.rear, -.040, self.solid, np.array([0, .045, .070])), (self.hub, -.042, self.forkp, np.array([0, -.062, .062]))):
            c = hub + [x, 0, 0] + d
            f = sdf.union(sdf.box(c, (.012, .017, .026), .006), sdf.cyl(c + [-.016, 0, .004], c + [.014, 0, .004], .013, .003), k=.008)
            f = sdf.cut(f, sdf.box(c + [.002, 0, -.012], (.0025, .03, .03)))
            to.append(sdf.mesh(f, c - .045, c + .045, .002, 300).region(M["black"]))
            self.seg(c + [-.012, .012, .018], c + [-.017, .012, .018], .004, "steel", 8, to)

    def saddle_mesh(self):
        s = self.s
        c = self.seat - np.array([0, .012, 0])
        wide = .082 if s.bar == "swept" or "long" in s.extras else .068
        z = np.array([0, 0, 1.0])
        spine = [((0, .150, -.022), .017), ((0, .10, -.016), .021), ((0, .03, -.017), .030), ((0, -.04, -.013), .050), ((0, -.090, -.008), wide), ((0, -.115, -.008), wide * .92)]
        f = sdf.path([c + p for p, _ in spine], [r for _, r in spine], flat=(z, .30))
        f = sdf.cut(f, lambda q: q[:, 2] - (c[2] - .032), k=.008)
        f = sdf.cut(f, sdf.path([c + (0, .06, .018), c + (0, -.08, .022)], [.007, .012]), k=.012)
        m = sdf.mesh(f, c + [-.10, -.21, -.05], c + [.10, .19, .04], .0024, 760 * min(1, s.detail ** 1.3), ao=.01)
        q = m.pos - c
        m.uv = np.stack([.5 + q[:, 0] / .19, np.clip((q[:, 1] + .20) / .38, 0, 1)], 1)
        m.region(atlas.SADDLE if s.colours.get("saddle") != "leather" else M["leather"])
        self.solid.append(m)
        for x in (-1, 1):
            r = spline([c + (x * .014, .105, -.030), c + (x * .021, .05, -.046), c + (x * .021, -.05, -.046), c + (x * .030, -.105, -.028)], 6)
            self.solid.append(sweep(r, .0035, self.q(8)).region(M["steel"]))
        top = self.seat - self.sd * .045
        self.solid.append(box((.056, .034, .018), .004, top + [0, -.004, -.004]).region(M["black"]))
        self.marks = {"SaddleTop": c + [0, -.045, .010]}
        self.saddle_c = c

    def crank(self):
        s = self.s
        L = .170
        parts = []
        if s.detail >= .5:
            g, pr = tooth_ring(s.ring, .0028, .040, 3, 3)
        else:
            pr = .0127 / (2 * np.sin(np.pi / s.ring))
            g = plate(circle(pr + .002, 28), .0028, [circle(.040, 16)])
        if s.detail >= .5:
            pass
        self.ring_r = pr
        parts.append(g.turn(TO_X).move((.045, 0, 0)).region(M["graphite" if s.bar != "swept" else "silver"]))
        mat = "black" if s.bar != "swept" else "silver"
        for x, d in ((1, 1), (-1, -1)):
            a = np.array([x * .056, 0, 0])
            b = np.array([x * .070, d * L, 0])
            f = sdf.union(sdf.cone(a, b, .0150, .0118, flat=((1, 0, 0), .62)), sdf.cyl(a - X * .012, a + X * .012, .0175, .003),
                          sdf.cyl(b - X * .0085, b + X * .0085, .0135, .003), k=.010)
            if x > 0:
                for k in range(5):
                    t = 2 * np.pi * k / 5
                    f = sdf.union(f, sdf.cone((.049, .012 * np.cos(t), .012 * np.sin(t)), (.049, .055 * np.cos(t), .055 * np.sin(t)), .0085, .0065, flat=((1, 0, 0), .5)), k=.010)
            f = sdf.cut(f, sdf.cyl(a + X * x * .006, a + X * x * .03, .010))
            r = .075 if x > 0 else .03
            lo = [min(a[0], b[0]) - .025, min(0, b[1]) - r, -r]
            hi = [max(a[0], b[0]) + .025, max(0, b[1]) + r, r]
            parts.append(sdf.mesh(f, lo, hi, .0024, 420 * min(1, s.detail ** 1.5), ao=.006).region(M[mat]))
        return join(parts)

    def pedal(self, x):
        s = self.s
        parts = [lathe([(0, 0), (.007, 0), (.007, .11), (0, .11)], self.q(8)).turn(TO_X).region(M["steel"])]
        o = np.array([.070, 0, 0])
        if s.detail < .25:
            parts.append(box((.092, .094, .017), .002, o).region(M["black"]))
        else:
            f = sdf.cut(sdf.box(o, (.046, .047, .0085), .004), sdf.box(o + [0, .026, 0], (.034, .013, .02), .006), sdf.box(o + [0, -.026, 0], (.034, .013, .02), .006), k=.002)
            f = sdf.union(f, sdf.cyl(o - X * .046, o + X * .046, .0115), k=.006)
            parts.append(sdf.mesh(f, [0, -.055, -.02], [.125, .055, .02], .0024, 300 * min(1, s.detail ** 1.4), ao=.006).region(M["black"]))
        if s.detail >= .5:
            for i in range(3):
                for y in (-.043, .043):
                    parts.append(sweep([[.034 + i * .024, y, -.0115], [.034 + i * .024, y, .0115]], .0016, 4).region(M["steel"]))
            if s.detail >= .3:
                for y in (-1, 1):
                    parts.append(box((.05, .003, .010), .001, (.070, y * .0475, 0)).region(M["amber"]))
        m = join(parts)
        return m if x > 0 else m.scale((-1, 1, 1))

    def chain(self):
        s = self.s
        x = .045
        cog = .0127 / (2 * np.sin(np.pi / s.cog))
        C = [(self.BB[1:], self.ring_r, 1)]
        r0 = self.rear[1:]
        if s.gears:
            self.pul = [r0 + [.030, -.150], r0 + [.012, -.075]]
            C += [(self.pul[0], .0222, 1), (self.pul[1], .0222, -1)]
        C.append((r0, cog, 1))
        seg = []
        for i, (ca, ra, sa) in enumerate(C):
            cb, rb, sb = C[(i + 1) % len(C)]
            D = cb - ca
            th = np.arctan2(D[1], D[0]) - np.arcsin((sa * ra - sb * rb) / np.linalg.norm(D))
            d = np.array([np.cos(th), np.sin(th)])
            left = np.array([-d[1], d[0]])
            seg.append((ca + sa * ra * left, cb + sb * rb * left))
        pts = []
        for i, (c, r, sg) in enumerate(C):
            a = seg[i - 1][1] - c
            b = seg[i][0] - c
            t0, t1 = np.arctan2(a[1], a[0]), np.arctan2(b[1], b[0])
            dt = (t0 - t1) % (2 * np.pi) if sg > 0 else (t1 - t0) % (2 * np.pi)
            n = max(3, int(dt / .22))
            for k in range(n + 1):
                t = t0 - sg * dt * k / n
                pts.append(c + r * np.array([np.cos(t), np.sin(t)]))
        pts = np.array(pts)
        keep = np.linalg.norm(pts - np.roll(pts, 1, 0), axis=1) > 1e-5
        pts = pts[keep]
        P = np.c_[np.full(len(pts), x), pts]
        k = len(P)
        tan = np.roll(P, -1, 0) - np.roll(P, 1, 0)
        tan /= np.linalg.norm(tan, axis=1, keepdims=True)
        up = np.cross(tan, X)
        L = np.linalg.norm(np.roll(P, -1, 0) - P, axis=1)
        total = round(L.sum() / .0127) / 16
        u = np.concatenate([[0], np.cumsum(L)]) / L.sum() * total
        self.chain_info = {"length_m": round(float(L.sum()), 4), "u_repeats": total}
        out = []
        w, hh = .0036, .0045
        for off, side, nrm, reg in ((X * w, up * hh, X, atlas.CHAIN), (-X * w, up * hh, -X, atlas.CHAIN), (up * hh * .55, np.tile(X * w, (k, 1)), None, atlas.CHAIN_TOP), (-up * hh * .55, np.tile(X * w, (k, 1)), None, atlas.CHAIN_TOP)):
            a, b = P + off - side, P + off + side
            nn = np.tile(nrm, (k, 1)) if nrm is not None else off / np.linalg.norm(off, axis=1, keepdims=True)
            i0 = np.arange(k)
            i1 = (i0 + 1) % k
            v = np.concatenate([a, b, a[:1], b[:1]])
            nv = np.concatenate([nn, nn, nn[:1], nn[:1]])
            uv = np.concatenate([np.c_[u[:k], np.zeros(k)], np.c_[u[:k], np.ones(k)], [[u[k], 0]], [[u[k], 1]]])
            j1 = np.where(i1 == 0, 2 * k, i1)
            j2 = np.where(i1 == 0, 2 * k + 1, i1 + k)
            t = np.concatenate([np.stack([i0, j1, j2], 1), np.stack([i0, j2, i0 + k], 1)])
            fn = np.cross(v[t[:, 1]] - v[t[:, 0]], v[t[:, 2]] - v[t[:, 0]])
            t = np.where(((fn * nv[t[:, 0]]).sum(1) < 0)[:, None], t[:, ::-1], t)
            out.append(Mesh(v, nv, uv, None, t).region(reg))
        return join(out)

    def derailleur(self):
        if not self.s.gears or self.s.detail < .5:
            return
        x = .045
        a, b = self.pul[1], self.pul[0]
        A, B = np.array([x, *a]), np.array([x, *b])
        for sx in (-.0075, .0085):
            f = sdf.union(sdf.cone(A + X * sx, B + X * sx, .0095, .0095, flat=((1, 0, 0), .22)), sdf.cyl(A + X * (sx - .0015), A + X * (sx + .0015), .014), sdf.cyl(B + X * (sx - .0015), B + X * (sx + .0015), .014), k=.006)
            lo, hi = np.minimum(A, B) - .02, np.maximum(A, B) + .02
            self.solid.append(sdf.mesh(f, lo + X * sx, hi + X * sx, .0020, 110).region(M["graphite"]))
        for c in (A, B):
            g, _ = tooth_ring(11, .0028, .004, seg=3)
            self.solid.append(g.turn(TO_X).move(c).region(M["black"]))
        top = self.rear + [.066, -.006, -.026]
        f = sdf.union(sdf.cone(top, A + [.018, .002, .006], .012, .012, flat=((1, 0, 0), .7)), sdf.cyl(A + X * .008, A + X * .030, .014, .004),
                      sdf.cyl(top - X * .006, top + X * .010, .012, .003), sdf.box((top + A) / 2 + [.014, 0, 0], (.010, .013, .018), .005), k=.010)
        self.solid.append(sdf.mesh(f, np.minimum(top, A) - .03, np.maximum(top, A) + .05, .0022, 320, ao=.006).region(M["graphite"]))

    def cable(self, pts, r=.0024, to=None, n=5):
        if self.s.detail < .5:
            return
        (self.solid if to is None else to).append(sweep(spline(pts, 5), r, n).region(M["gloss"]))

    def cockpit(self):
        s = self.s
        top = self.ht1 + self.u * (.011 + s.spacer)
        self.seg(self.ht1 + self.u * .010, top, .0165, "black", 18, self.steer)
        stem_c = top + self.u * .021
        fwd = rot(X, s.stem_rise) @ self.n
        clamp = stem_c + fwd * s.stem
        f = sdf.union(sdf.cyl(top + self.u * .001, top + self.u * .041, .0185, .003), sdf.cone(stem_c, clamp, .0165, .0155), sdf.cyl(clamp - X * .023, clamp + X * .023, .0195, .003), k=.012)
        lo, hi = np.minimum(stem_c, clamp) - .035, np.maximum(stem_c, clamp) + .035
        self.steer.append(sdf.mesh(f, lo, hi, .0022, 600 * min(1, s.detail ** 1.4), ao=.008).region(M["black"]))
        self.seg(top + self.u * .041, top + self.u * .0445, .0175, "graphite", 18, self.steer)
        if s.detail >= .5:
            for x in (-.013, .013):
                for dz in (-.012, .012):
                    b = clamp + [x, 0, 0] + self.u * dz + self.n * .012
                    self.seg(b, b + self.n * .0085, .0032, "steel", 7, self.steer)
        self.clamp = clamp
        self.levers, self.gripd = {}, {}
        n = self.q(10)
        back, up = -self.n, self.u
        if s.bar == "drop":
            half = [(0, 0, 0), (.09, 0, 0), (.175, .004, .0), (.207, .035, -.002), (.212, .072, -.012), (.213, .100, -.040), (.214, .098, -.082), (.216, .062, -.118), (.218, .010, -.128), (.219, -.045, -.130)]
        elif s.bar == "swept":
            half = [(0, 0, 0), (.035, 0, .0), (.085, .018, .030), (.150, .020, .062), (.225, -.030, .072), (.272, -.110, .066), (.292, -.215, .058)]
        else:
            half = [(0, 0, 0), (.035, 0, 0), (.090, -.001, .010), (.140, -.004, .030), (.240, -.016, .038), (.352, -.032, .042)]
        self.bar_pts = {}
        F = np.array([0, 1.0, 0])
        Z = np.array([0, 0, 1.0])
        for sx in (1, -1):
            pts = [clamp + X * sx * p[0] + F * p[1] + Z * p[2] for p in half]
            c = spline(pts, 3)
            r = np.interp(np.linspace(0, 1, len(c)), [0, .10, .16, 1], [.0158, .0158, .0118, .0112])
            self.steer.append(sweep(c, r, n, crease=60).region(M["black" if s.bar != "swept" else "silver"]))
            self.bar_pts[sx] = c
            if s.bar == "drop":
                tape = c[len(c) // 5:]
                self.steer.append(sweep(tape, .0158, max(8, n - 4), turns=5, crease=60).region(atlas.GRIP))
                hood = clamp + X * sx * .213 + F * .098 + Z * -.018
                f = sdf.union(sdf.cone(hood + [0, -.022, .002], hood + [0, .040, .012], .0175, .0165, flat=((1, 0, 0), .82)), sdf.cone(hood + [0, .038, .010], hood + [0, .056, .034], .0155, .0125, flat=((1, 0, 0), .85)), k=.020)
                self.steer.append(sdf.mesh(f, hood - .05, hood + [.05, .09, .07], .0022, 600, ao=.008).region(M["rubber"]))
                pv = hood + [0, .050, .008]
                blade = spline([pv, pv + [0, .020, -.025], pv + [sx * .004, .018, -.065], pv + [sx * .010, .002, -.105]], 5)
                f = sdf.path(blade, np.linspace(.0085, .0062, len(blade)), flat=((1, 0, 0), .8))
                self.levers[sx] = (pv, sdf.mesh(f, blade.min(0) - .015, blade.max(0) + .015, .002, 600 * min(1, s.detail ** 1.4)).region(M["black"]), np.array([-1.0, 0, 0]))
                self.gripd[sx] = X * sx
                self.marks["GripR" if sx > 0 else "GripL"] = hood + [0, -.005, .012]
                continue
            d = c[-1] - c[-2]
            d /= np.linalg.norm(d)
            L = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(c[::-1], axis=0), axis=1))])
            at = lambda t: np.array([np.interp(t, L, c[::-1][:, k]) for k in range(3)])
            g = [at(t) for t in np.linspace(.0, .128, 7)]
            rr = .0163 + .0012 * np.sin(np.linspace(0, np.pi, len(g)))
            if s.detail >= .3:
                gm = sweep(g, rr, self.q(14), crease=60)
                gm.uv = gm.uv * [1, 1]
                self.steer.append(gm.region(atlas.GRIP if s.colours.get("grip") != "leather" else M["leather"]))
            if s.detail >= .5:
                self.seg(g[0] - (g[1] - g[0]) * .25, g[0] + (g[1] - g[0]) * .1, .0178, "black", 16, self.steer)
            ga = (g[-1] - g[0]) / np.linalg.norm(g[-1] - g[0])
            if s.detail >= .5:
                self.seg(g[-1] - ga * .001, g[-1] + ga * .007, .0178, "graphite", 16, self.steer)
            self.marks["GripR" if sx > 0 else "GripL"] = at(.062)
            inb = at(.158)
            out = -ga
            fw = np.cross(out, Z) * sx
            fw = fw / np.linalg.norm(fw)
            if fw[1] < 0 and s.bar == "flat":
                fw = -fw
            if s.bar == "swept":
                fw = np.array([sx * abs(out[1]), abs(out[0]), 0]) * [1, 1, 1]
                fw -= (fw @ out) * out
                fw /= np.linalg.norm(fw)
            dn = np.array([0, 0, -1.0])
            tilt = fw * .86 + dn * .5
            tilt /= np.linalg.norm(tilt)
            pv = inb + tilt * .032 + out * .004
            body = sdf.union(sdf.cyl(inb - ga * .009, inb + ga * .009, .0165, .002), sdf.cone(inb + tilt * .015, pv + ga * .008, .0100, .0100), sdf.cone(pv, pv + ga * .042 - tilt * .004, .0092, .0080), k=.010)
            if s.detail >= .25:
                self.steer.append(sdf.mesh(body, np.minimum(inb, pv) - .065, np.maximum(inb, pv) + .065, .0026, 220 * min(1, s.detail ** 1.4), ao=.006).region(M["black"]))
            bl = spline([pv, pv + out * .022 + tilt * .012, pv + out * .062 + tilt * .013, pv + out * .098 + tilt * .017], 5)
            f = sdf.union(sdf.path(bl, np.linspace(.0066, .0050, len(bl)), flat=(tuple(np.cross(out, tilt)), 1.35)), sdf.cone(bl[-1], bl[-1] + out * .001, .0072))
            self.levers[sx] = (pv, sdf.mesh(f, bl.min(0) - .015, bl.max(0) + .015, .0022, 220 * min(1, s.detail ** 1.4)).region(M["graphite" if s.bar == "flat" else "silver"]), np.cross(out, -tilt))
            self.gripd[sx] = out
            if (s.gears or sx > 0) and s.detail >= .5:
                sh = at(.182)
                f = sdf.union(sdf.box(sh + tilt * .010 + dn * .022, (.017, .017, .011), .006), sdf.cyl(sh - ga * .005, sh + ga * .005, .0160, .002), k=.008)
                self.steer.append(sdf.mesh(f, sh - .06, sh + .06, .0026, 140).region(M["black"]))
                p0 = sh + dn * .030 - tilt * .002
                self.steer.append(sweep([p0, p0 - tilt * .018 + out * .012, p0 - tilt * .024 + out * .030], [.004, .0045, .0038], 5).region(M["graphite"]))
            h = pv + ga * .042
            head = self.ht0 + self.u * s.head_tube * .72
            side = -sx
            self.cable([h, h + ga * .055 + F * .030, clamp + X * sx * .055 + self.n * .060 + Z * -.030, head + X * side * .020 + self.n * .045 + Z * -.015, self.ht0 + self.u * .035 + X * side * .024 - self.n * .012], to=self.steer)
        cp = clamp + self.n * .052 + self.u * .010
        self.comp = cp + self.u * .006
        if s.detail >= .25:
            self.seg(clamp + X * .032 - X * .006, clamp + X * .032 + X * .006, .0180, "black", 10, self.steer)
            arm = sdf.path([clamp + X * .032 + self.u * .014, clamp + X * .030 + self.n * .030 + self.u * .014, cp - self.u * .003], [.006, .006, .010], flat=(tuple(self.u), .55))
            self.steer.append(sdf.mesh(arm, np.minimum(clamp, cp) - .04, np.maximum(clamp, cp) + [.06, .04, .04], .0026, 140 * min(1, s.detail ** 1.4)).region(M["black"]))
        if s.detail >= .5:
            bx = clamp - X * .062 + self.bar_z(-.062)
            self.seg(bx - X * .005, bx + X * .005, .0150, "black", 10, self.steer)
            bc = bx + Z * .017 + F * .004
            dome = [(.0205, 0), (.0215, .0015), (.0212, .006), (.0190, .013), (.0135, .0185), (.006, .0212), (0, .0218)]
            self.steer.append(lathe(dome, self.q(12), crease=50).move(bc).region(M["brass"]))
            self.steer.append(lathe([(0, 0), (.0205, 0)], self.q(10)).move(bc).region(M["black"]))
            self.steer.append(lathe([(0, 0), (.0035, 0), (.0035, .003), (0, .004)], 6).move(bc + Z * .021).region(M["steel"]))
            self.steer.append(sweep([bc + [.018, -.012, .002], bc + [.030, -.018, .006], bc + [.036, -.024, .010]], [.003, .0035, .0045], 5).region(M["black"]))
            self.bell = bc

    def bar_z(self, x):
        c = self.bar_pts[-1 if x < 0 else 1]
        i = np.argmin(abs(c[:, 0] - x))
        return np.array([0, c[i, 1] - self.clamp[1], c[i, 2] - self.clamp[2]])

    def lights(self):
        s = self.s
        c = self.crown + self.n * .062 + self.u * .020 if s.bar != "flat" else self.clamp + X * .075 + self.bar_z(.075) + np.array([0, .032, .002])
        if s.detail >= .25:
            if s.bar == "flat":
                b = self.clamp + X * .075 + self.bar_z(.075)
                self.seg(b - X * .007, b + X * .007, .0150, "black", 10, self.steer)
            else:
                self.seg(self.crown + self.n * .012 + self.u * .015, c - self.n * .02, .0045, "black", 6, self.forkp)
            f = sdf.cone(c - [0, .026, 0], c + [0, .024, 0], .0135, .0165)
            f = sdf.cut(f, lambda q: (c[1] + .026) - q[:, 1])
            self.steer.append(sdf.mesh(f, c - .05, c + .05, .0025, 160 * min(1, s.detail ** 1.4)).region(M["black"]))
        self.head = c + [0, .0262, 0]
        t = self.BB + self.sd * (s.saddle - .13) + [0, -.0195, 0]
        if "rack" in s.extras:
            t = np.array([0, self.rear[1] - .235, self.rack_z() - .03])
        if "long" in s.extras:
            t = np.array([0, self.rear[1] - .385, self.deck_z() - .02])
        self.solid.append(box((.034, .018, .046), .005, t - [0, .006, 0]).region(M["black"]))
        self.tail = t - [0, .0155, 0]

    def rack_z(self):
        return self.s.wheel * 2 + .055

    def fenders(self):
        s = self.s
        w = s.tyre + .008
        r = s.wheel + .014
        sec = [(r - .010, -w), (r + .004, -w * .55), (r + .005, 0), (r + .004, w * .55), (r - .010, w)]
        black = s.colours.get("fender") == "black"
        for c, a0, a1, front in ((self.rear, 12, 205, 0), (self.hub, 62, 195, 1)):
            both = []
            for inner in (0, 1):
                pr = [(a - .0012 * inner, b) for a, b in (sec[::-1] if inner else sec)]
                m = lathe(pr, self.q(18), arc=a1 - a0, crease=60)
                both.append(m.turn(TO_X).turn(rot(X, a0)).move(c))
            guard = join(both)
            if black:
                (self.forkp if front else self.solid).append(guard.region(M["black"]))
            else:
                (self.paintf if front else self.paintm).append(guard)
            for a in ((178,) if front else (196, 160)):
                p = c + (r - .004) * np.array([0, np.cos(np.radians(a)), np.sin(np.radians(a))])
                hx = .052 if front else .062
                for sx in (-1, 1):
                    self.seg(c + [sx * hx, -.004, .010], p + X * sx * w, .0022, "steel", 5, self.forkp if front else self.solid)

    def rack(self):
        z, y = self.rack_z(), self.rear[1]
        y0, y1 = y + .17, y - .23
        r = .0052
        loop = spline([[-.055, y0, z], [-.062, y0 - .1, z], [-.062, y1 + .03, z], [-.045, y1, z], [.045, y1, z], [.062, y1 + .03, z], [.062, y0 - .1, z], [.055, y0, z]], 4)
        k = self.solid
        k.append(sweep(loop, r, self.q(5)).region(M["black"]))
        for x in (-.02, .02):
            k.append(sweep([[x, y0, z], [x, y1, z]], r * .8, self.q(5)).region(M["black"]))
        for yy in (y0, y - .02, y1 + .06):
            k.append(sweep([[-.06, yy, z - .002], [.06, yy, z - .002]], r * .8, self.q(5)).region(M["black"]))
        for sx in (-1, 1):
            for yy in (y + .05, y - .13):
                k.append(sweep([self.rear + [sx * .070, -.004, .018], [sx * .062, yy, z]], r * .85, self.q(5)).region(M["black"]))
        for x in (-.05, .05):
            k.append(sweep([[x, y0, z], self.BB + self.sd * (z - self.BB[2]) / self.sd[2] + [x * .3, -.015, 0]], r * .8, 5).region(M["black"]))

    def basket(self):
        """Wire basket on the steering assembly."""
        c = self.clamp + np.array([0, .175, -.055])
        w, d, h = .185, .125, .115
        reg = atlas.WIRE
        wall = []
        lo, hi = np.array([w * .84, d * .84, -h]), np.array([w, d, h])
        cor = lambda sx, sy, t: c + [sx * (lo[0] if t == 0 else hi[0]), sy * (lo[1] if t == 0 else hi[1]), lo[2] if t == 0 else hi[2]]
        quads = [[cor(-1, 1, 0), cor(1, 1, 0), cor(1, 1, 1), cor(-1, 1, 1)], [cor(1, -1, 0), cor(-1, -1, 0), cor(-1, -1, 1), cor(1, -1, 1)],
                 [cor(1, 1, 0), cor(1, -1, 0), cor(1, -1, 1), cor(1, 1, 1)], [cor(-1, -1, 0), cor(-1, 1, 0), cor(-1, 1, 1), cor(-1, -1, 1)],
                 [cor(-1, -1, 0), cor(1, -1, 0), cor(1, 1, 0), cor(-1, 1, 0)]]
        for q in quads:
            q = np.array(q)
            n = np.cross(q[1] - q[0], q[3] - q[0])
            n /= np.linalg.norm(n)
            for sg in (1, -1):
                wall.append(Mesh(q + n * sg * .0006, [n * sg] * 4, [[0, 0], [1, 0], [1, 1], [0, 1]], None, [[0, 1, 2], [0, 2, 3]] if sg > 0 else [[0, 2, 1], [0, 3, 2]]).region(reg))
        self.steer_cut = wall
        for t, r in ((1, .0042), (0, .003)):
            ring = np.array([cor(-1, -1, t), cor(1, -1, t), cor(1, 1, t), cor(-1, 1, t)])
            ring = np.concatenate([np.linspace(ring[i], ring[(i + 1) % 4], 6, endpoint=False) for i in range(4)])
            self.steer.append(sweep(ring, r, 7, closed=True).region(M["black"]))
        for sx in (-1, 1):
            self.steer.append(sweep(spline([self.hub + [sx * .056, 0, .012], self.hub + [sx * .075, .02, .20], cor(sx * .5, .2, 0)], 5), .0038, 6).region(M["steel"]))
            self.steer.append(sweep([self.clamp + X * sx * .05 + self.bar_z(sx * .05), cor(sx * .3, -1, 1) - [0, 0, .03]], .0045, 6).region(M["black"]))

    def chainguard(self):
        a, b = self.BB + X * .056, self.rear + X * .056
        ra, rb = self.ring_r + .016, .052
        d = (b - a) / np.linalg.norm(b - a)
        f = sdf.intersect(sdf.cone(a, b, ra, rb, flat=((1, 0, 0), .5)), lambda q: np.abs(q[:, 0] - .0565) - .0022, k=.003)
        f = sdf.intersect(f, lambda q: -(q[:, 2] - (self.BB[2] - .015 + (q[:, 1]) * d[2] / d[1])), k=.004)
        f = sdf.cut(f, sdf.cyl(self.BB + X * .04, self.BB + X * .08, .030), k=.002)
        self.paintm.append(sdf.mesh(f, [.045, self.rear[1] - .09, self.BB[2] - .15], [.068, .13, self.rear[2] + .10], .002, 1100, ao=.004))

    def bottle(self):
        d = (self.BB - self.ht0) / np.linalg.norm(self.BB - self.ht0)
        o = self.BB - d * .30
        nn = np.cross(d, X)
        nn = nn if nn[2] > 0 else -nn
        o = o + nn * .064
        a = -d
        prof = [(0, 0), (.033, 0), (.0365, .004), (.0365, .115), (.033, .121), (.033, .127), (.0365, .132), (.0365, .155), (.030, .172), (.030, .176), (.0245, .178), (.0245, .186), (.011, .192), (.011, .206), (0, .208)]
        base = self.BB - d * .105 + nn * .064
        self.solid.append(lathe(prof, 24, crease=35).turn(align(a)).move(base).region(M["cream" if self.s.colours.get("hub") else "graphite"]))
        for t in (.02, .085):
            c = base + a * t
            y = np.cross(a, X)
            ang = np.linspace(-1.05 * np.pi, .05 * np.pi, 16) + (0 if (y @ nn) < 0 else np.pi)
            self.solid.append(sweep([c + .0395 * (np.cos(q) * X + np.sin(q) * y) for q in ang], .0032, 6).region(M["black"]))
        self.solid.append(box((.016, .008, .16), .002).turn(np.stack([X, -nn * 1.0, a], 1)).move(base + a * .06 - nn * .040).region(M["black"]))

    def kickstand(self):
        pivot = self.rear + np.array([-.062, .012, -.02])
        a = np.zeros(3)
        # Stowed forward (+y internal = -z Godot) tucked cleanly alongside the left chainstay.
        b = np.array([-.015, .295, -.022])
        parts = [
            sweep([a, b], .0080, self.q(6)).region(M["black"]),
            box((.032, .014, .012), .003, b + [-.006, .004, -.004]).region(M["black"]),
        ]
        return pivot, join(parts)

    def longtail(self):
        """Cargo deck, running boards and stand; returns optional load kits."""
        z, y = self.deck_z(), self.rear[1]
        k = self.solid
        for x in (-.062, 0, .062):
            k.append(box((.056, .60, .014), .003, (x, y - .075, z + .006)).region(M["wood"]))
        for sx in (-1, 1):
            rail = spline([[sx * .21, y + .24, .26], [sx * .215, y - .05, .255], [sx * .21, y - .30, .27]], 6)
            k.append(sweep(rail, .0105, 9).region(M["black"]))
            k.append(box((.085, .50, .010), .003, (sx * .165, y - .03, .262)).region(M["wood"]))
            for yy in (y + .18, y - .22):
                k.append(sweep([[sx * .20, yy, .257], [sx * .02 if yy > y else sx * .07, yy + (.03 if yy > y else .12), .257 if yy > y else .335]], .009, 8).region(M["black"]))
            side = spline([[sx * .095, y + .20, z - .01], [sx * .135, y + .19, z - .08], [sx * .140, y + .02, z - .16], [sx * .135, y - .28, z - .10], [sx * .095, y - .33, z - .01]], 6)
            k.append(sweep(side, .0070, 8).region(M["black"]))
            leg = [[sx * .05, .10 - .16, self.BB[2] - .02], [sx * .11, -.10, self.BB[2] - .03], [sx * .14, -.20, self.BB[2] - .01]]
            k.append(sweep(spline(leg, 5), .008, 8).region(M["graphite"]))
        cushion = sdf.box((0, y - .10, z + .042), (.085, .25, .024), .020)
        pas = [sdf.mesh(cushion, [-.1, y - .38, z], [.1, y + .18, z + .08], .004, 700, ao=.02).region(M["canvas"])]
        hoop = spline([[-.10, y + .13, z + .0], [-.115, y + .10, z + .20], [-.09, y + .06, z + .27], [.09, y + .06, z + .27], [.115, y + .10, z + .20], [.10, y + .13, z]], 7)
        pas.append(sweep(hoop, .0105, 10).region(M["black"]))
        self.marks["PassengerSeat"] = np.array([0, y - .12, z + .067])
        car = [box((.33, .44, .30), .008, (0, y - .10, z + .165)).region(M["cream"]).tint((.80, .66, .47)), box((.055, .445, .302), .0085, (0, y - .10, z + .1655)).region(M["cream"]).tint((.93, .88, .74))]
        for yy in (y + .02, y - .22):
            w, h = .168, .318
            loop = [[-w, yy, z + .01], [-w, yy, z + h], [w, yy, z + h], [w, yy, z + .01]]
            car.append(sweep(loop, .009, section=[(-.35, -1.4), (.35, -1.4), (.35, 1.4), (-.35, 1.4)], up=(0, 1, 0), crease=20).region(M["canvas"]))
        for sx in (-1, 1):
            b = sdf.box((sx * .205, y - .06, z - .17), (.055, .19, .165), .025)
            car.append(sdf.mesh(b, [sx * .205 - .08, y - .28, z - .36], [sx * .205 + .08, y + .16, z + .02], .006, 500, ao=.02).region(M["canvas"]))
            car.append(box((.012, .34, .10), .004, (sx * .262, y - .06, z - .075)).region(M["canvas"]).tint(.7))
        self.kits = {"PassengerKit": join(pas), "CargoKit": join(car)}

    def build(self):
        s = self.s
        self.kits, self.steer_cut, self.stand = {}, [], None
        self.saddle_mesh()
        self.frame()
        if s.detail >= .5:
            self.decals()
        self.fork()
        self.cockpit()
        self.lights()
        crank = self.crank()
        chain = self.chain() if s.detail >= .5 else None
        self.derailleur()
        self.pads()
        if "fenders" in s.extras and s.detail >= .3:
            self.fenders()
        if "rack" in s.extras and s.detail >= .3:
            self.rack()
        if "stand" in s.extras and s.detail >= .35:
            self.stand = self.kickstand()
        if "basket" in s.extras and s.detail >= .3:
            self.basket()
        if "guard" in s.extras and s.detail >= .3:
            self.chainguard()
        if "bottle" in s.extras and s.detail >= .5:
            self.bottle()
        if "long" in s.extras and s.detail >= .3:
            self.longtail()
        self.cable([self.ht0 + self.u * .035 + X * .022 - self.n * .012, self.BB + [.028, .16, .10], self.BB + [.026, -.02, -.018], self.BB + (self.rear - self.BB) * .5 + [.040, 0, -.022], self.rear + [.070, .03, -.012], self.rear + [.066, -.028, -.045]])
        self.cable([self.ht0 + self.u * .035 - X * .022 - self.n * .012, self.BB + [-.028, .16, .10], self.BB + [-.028, -.02, -.018], self.BB + (self.rear - self.BB) * .6 + [-.050, 0, .010], self.rear + [-.045, .045, .080]])
        return crank, chain

    def write(self, path, tex):
        s = self.s
        crank, chain = self.build()
        sc = Scene()
        a, o, n = (sc.texture(t) for t in tex)
        sc.material("Paint", (.80, .80, .80), .10, .30)
        sc.material("Parts", albedo=a, orm=o, normal=n, metal=1, rough=1)
        sc.material("PartsCut", albedo=a, orm=o, normal=n, metal=1, rough=1, alpha="MASK", cutoff=.45)
        sc.material("Chain", albedo=a, orm=o, normal=n, metal=1, rough=1, alpha="MASK", cutoff=.45)
        sc.material("ComputerScreen", (.55, .60, .55), 0, .12)
        sh = self.shift
        mv = lambda ms: join(ms).move(sh) if ms else None
        loc = lambda ms: join(ms).move(-self.pivot).turn(self.R.T) if ms else None
        pt = lambda p: self.R.T @ (np.asarray(p) - self.pivot)
        root = s.name
        cp = self.comp + self.u * .004
        tilt = rot(X, 34 if s.bar == "flat" else 24)
        if s.detail >= .25:
            case = sdf.mesh(sdf.box((0, 0, 0), (.0315, .0265, .0080), .006), [-.04, -.035, -.015], [.04, .035, .015], .0020, 120 * min(1, s.detail ** 1.4))
            self.steer.append(case.region(M["black"]).turn(tilt).move(cp))
        if s.detail >= .25:
            self.solid.append(self.lens(self.tail, .015, .021).region(M["red"]))
        if s.detail >= .3:
            lamp = self.steer if s.bar == "flat" else self.forkp
            lamp.append(self.lens(self.head, .0145, .0145).region(M["lens"]))
        sc.node(root)
        sc.node("Frame", {"Paint": mv(self.paintm), "Parts": mv(self.solid), "PartsCut": mv(self.cut)}, root)
        if self.stand is not None:
            stand_pivot, stand_mesh = self.stand
            sc.node("Kickstand", {"Parts": stand_mesh}, root, stand_pivot + sh)
        if chain is not None:
            sc.node("Chain", {"Chain": chain.move(sh)}, root)
        sc.node("Steer", None, root, self.pivot + sh, self.R)
        sc.node("Fork", {"Paint": loc(self.paintf), "Parts": loc(self.forkp)}, "Steer")
        sc.node("Handlebar", {"Parts": loc(self.steer), "PartsCut": loc(self.steer_cut)}, "Steer")
        for sx, nm in ((-1, "L"), (1, "R")):
            pv, m, hinge = self.levers[sx]
            W = align(hinge, (0, 1, 0))
            sc.node(f"BrakeLever{nm}", {"Parts": m.move(-pv).turn(W.T)}, "Steer", pt(pv), self.R.T @ W)
            ex = self.gripd[sx] / np.linalg.norm(self.gripd[sx])
            ez = np.array([0, 0, 1.0]) - ex[2] * ex
            ez /= np.linalg.norm(ez)
            sc.node(f"Grip{nm}", None, "Steer", pt(self.marks[f"Grip{nm}"]), self.R.T @ np.stack([ex, np.cross(ez, ex), ez], 1))
        w, h = .025, .020
        scr = Mesh([[-w, -h, 0], [w, -h, 0], [w, h, 0], [-w, h, 0]], [[0, 0, 1]] * 4, [[0, 0], [1, 0], [1, 1], [0, 1]], None, [[0, 1, 2], [0, 2, 3]])
        sc.node("ComputerScreen", {"ComputerScreen": scr}, "Steer", pt(cp + tilt @ np.array([0, 0, .0084])), self.R.T @ tilt)
        for nm, c, par in (("WheelFront", self.hub, "Steer"), ("WheelRear", self.rear, root)):
            m, cut = self.wheel(nm == "WheelFront")
            sc.node(nm, {"Parts": m, "PartsCut": cut}, par, pt(c) if par == "Steer" else c + sh, self.R.T if par == "Steer" else None)
        sc.node("Crank", {"Parts": crank}, root, self.BB + sh)
        for sx, nm in ((1, "R"), (-1, "L")):
            sc.node(f"Pedal{nm}", {"Parts": self.pedal(sx)}, "Crank", (sx * .0725, sx * .170, 0))
            sc.node(f"PedalTop{nm}", None, f"Pedal{nm}", (sx * .070, 0, .0125))
        for k, m in self.kits.items():
            sc.node(k, {"Parts": m.move(sh)}, root)
        for k, p in self.marks.items():
            if not k.startswith("Grip"):
                sc.node(k, None, root, p + sh)
        sc.node("LightFront", None, "Steer", pt(self.head + [0, .005, 0]), self.R.T)
        sc.node("LightRear", None, root, self.tail - [0, .005, 0] + sh)
        for m in sc.doc["meshes"]:
            for q in m["primitives"]:
                mn, mx = q and (None, None) or (None, None)
        for acc in sc.doc["accessors"]:
            if "max" in acc and max(map(abs, acc["min"] + acc["max"])) > 3:
                raise ValueError(f"vertex out of range in {path}: {acc['min']} {acc['max']}")
        size = sc.save(path)
        g = {k: (self.marks[k] + sh).round(3).tolist() for k in self.marks}
        tris = sum(sc.doc["accessors"][q["indices"]]["count"] // 3 for m in sc.doc["meshes"] for q in m["primitives"])
        return {"wheel_radius_m": s.wheel, "crank_length_m": .170, "ring_teeth": s.ring, "cog_teeth": s.cog, "head_angle_deg": s.head_angle,
                "wheelbase_m": round(float(self.hub[1] - self.rear[1]), 4), "bb_height_m": s.bb, "chain": self.chain_info, "markers_x_forward_up": g,
                "suggested_paint_srgb": s.paint, "tris": tris, "bytes": size}

    def lens(self, c, w, h):
        e = sdf.ellipsoid(c, (w, .005, h))
        return sdf.mesh(e, c - np.array([w, .006, h]) * 1.2, c + np.array([w, .006, h]) * 1.2, .0016, 72)


SPECS = [
    Spec("bike_city", (.20, .33, .40), wheel=.340, bb=.280, head_tube=.165, spacer=.052, stem_rise=16, saddle=.700, extras=("reflectors", "fenders", "rack", "stand"), colours={"fender": "black"}),
    Spec("bike_comfort", (.58, .22, .19), step=True, gears=False, bar="swept", head_angle=69.5, rake=.055, stay=.455, front=.640, bb=.285, saddle=.690, seat_tube=.44, seat_angle=70,
         tyre=.0205, stem=.060, stem_rise=20, spacer=.030, head_tube=.170, ring=40, cog=19, extras=("fenders", "rack", "basket", "guard"), colours={"rim": "silver", "hub": 1, "saddle": "leather", "grip": "leather"}),
    Spec("bike_cargo", (.80, .50, .16), wheel=.300, tyre=.0265, bb=.285, stay=.640, front=.640, head_angle=69, rake=.045, axle_crown=.350, head_tube=.200, seat_angle=71, seat_tube=.42, saddle=.690,
         stem=.060, stem_rise=14, spacer=.040, step=True, ring=44, cog=18, extras=("long", "fenders"), colours={"fender": "black"}),
    Spec("bike_road", (.75, .75, .73), bar="drop", head_angle=73, rake=.045, axle_crown=.372, stay=.410, front=.585, bb=.270, tyre=.0140, wheel=.339, head_tube=.140, saddle=.725, seat_tube=.49,
         stem=.10, stem_rise=-8, spacer=.012, ring=50, cog=17, extras=("bottle",)),
]


def main(only):
    tex = atlas.build()
    half = [np.asarray(Image.fromarray(t).resize((512, 512), Image.LANCZOS)) for t in tex]
    p = OUT / "bikes.json"
    info = json.loads(p.read_text()) if p.exists() else {}
    for s in SPECS:
        if only and s.name not in only:
            continue
        for suf, d in (("", 1.0), ("_lod1", .42), ("_lod2", .13)):
            import dataclasses
            t_use = tex if suf == "" else half
            info[s.name + suf] = Bike(dataclasses.replace(s, detail=d)).write(OUT / f"{s.name}{suf}.glb", t_use)
        print(s.name, {k: info[k]["tris"] for k in info if k.startswith(s.name)})

    OUT.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(info, indent=1))


if __name__ == "__main__":
    main(sys.argv[1:])
