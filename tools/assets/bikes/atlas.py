"""Shared 1024 px texture atlas for all bicycle parts except the painted frame."""
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from scipy.ndimage import gaussian_filter

S = 1024
BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"


def px(x0, y0, x1, y1, pad=0):
    return ((x0 + pad) / S, 1 - (y1 - pad) / S, (x1 - pad) / S, 1 - (y0 + pad) / S)


TYRE, CHAIN, CHAIN_TOP, GRIP = px(0, 1, S, 223), px(0, 225, S, 287), px(0, 289, S, 319), px(0, 321, S, 383)
# name: (sRGB, roughness, metallic, height noise, brushed)
CELLS = {
    "black": ((26, 26, 28), .48, 0, .10, 0), "gloss": ((14, 14, 15), .16, 0, .0, 0), "silver": ((182, 184, 186), .34, 1, .02, 1),
    "steel": ((205, 206, 208), .20, 1, .0, 1), "graphite": ((58, 60, 63), .38, .9, .04, 0), "rubber": ((30, 30, 31), .86, 0, .35, 0),
    "white": ((226, 226, 222), .35, 0, .0, 0), "red": ((150, 12, 10), .12, 0, .0, 0),
    "lens": ((225, 228, 232), .08, 0, .0, 0), "pad": ((74, 66, 60), .85, .1, .5, 0), "brass": ((178, 142, 74), .28, 1, .02, 1),
    "leather": ((104, 60, 34), .55, 0, .45, 0), "wood": ((158, 118, 78), .6, 0, .3, 2), "canvas": ((62, 66, 62), .9, 0, .5, 3),
    "amber": ((214, 112, 14), .14, 0, 0, 0), "cream": ((214, 202, 176), .5, 0, .1, 0),
}
REGION = {n: px(128 * (i % 8), 384 + 128 * (i // 8), 128 * (i % 8) + 128, 512 + 128 * (i // 8), 6) for i, n in enumerate(CELLS)}
STRIPES, BADGE, SPEC = px(0, 644, 512, 740), px(520, 642, 640, 764), px(648, 644, 1020, 700)
ROTOR, SPOKES, SADDLE, WIRE = px(0, 768, 256, 1024), px(256, 768, 512, 1024), px(512, 768, 768, 1024, 4), px(768, 768, 1024, 1024)


def build():
    rng = np.random.default_rng(7)
    rgb = np.full((S, S, 3), 30.0)
    alpha = np.ones((S, S))
    rough = np.full((S, S), .6)
    metal = np.zeros((S, S))
    h = np.zeros((S, S))
    fine = gaussian_filter(rng.normal(size=(S, S)), .8, mode="wrap")
    fine /= fine.std()
    broad = gaussian_filter(rng.normal(size=(S, S)), 12, mode="wrap")
    broad /= broad.std()

    y, x = np.mgrid[0:224, 0:S]
    v = np.abs(y - 111.5) / 112
    tread = v < .46
    sx = (x + np.abs(y - 111.5) * .7) % 32
    knob = ((sx > 5) & (np.abs((y - 112) % 28 - 14) > 3)).astype(float)
    centre = v < .10
    knob = np.where(centre, 1, knob)
    h[:224] = np.where(tread, gaussian_filter(knob, .8) * 1.6, 0) + fine[:224] * .10
    base = np.where(tread, 44 - 10 * (1 - knob), 33)
    dust = np.clip(.5 + broad[:224] * .25, 0, 1) * np.where(tread, 1, .45)
    rgb[:224] = base[..., None] + dust[..., None] * [15, 14, 12]
    rough[:224] = np.where(tread, .92, .8)
    stripe = (v > .70) & (v < .735)
    rgb[:224][stripe] = [150, 152, 150]
    rough[:224][stripe] = .4
    im = Image.new("L", (S, 224))
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype(BOLD, 17)
    d.text((60, 27), "37-622   (700 x 35C)   INFLATE 3.5 - 5.5 BAR", 255, font=f)
    side = np.asarray(im) / 255.0
    side = np.maximum(side, side[::-1, ::-1])
    h[:224] += side * .5
    rgb[:224] = rgb[:224] * (1 - side[..., None] * .7) + side[..., None] * .7 * 105

    def strip(y0, y1, w=S, ss=4):
        im = Image.new("L", (w * ss, (y1 - y0) * ss))
        return im, ImageDraw.Draw(im), ss

    im, d, ss = strip(224, 288)
    p = S // 16
    for i in range(-1, 17):
        cx = i * p * ss
        r0, r1 = 25, 17
        for r, xx in ((r0, cx), (r0, cx + p * ss)):
            d.ellipse([xx - r * ss, (32 - r) * ss, xx + r * ss, (32 + r) * ss], fill=170 if i % 2 else 235)
        d.rectangle([cx, (32 - r1) * ss, cx + p * ss, (32 + r1) * ss], fill=170 if i % 2 else 235)
    for i in range(17):
        cx = i * p * ss
        d.ellipse([cx - 9 * ss, 23 * ss, cx + 9 * ss, 41 * ss], fill=255)
    c = np.asarray(im.resize((S, 64), Image.LANCZOS)) / 255.0
    sl = slice(224, 288)
    alpha[sl] = c > .3
    h[sl] = gaussian_filter(c, 1.0) * 3
    rgb[sl] = np.array([112, 108, 102]) * (.35 + .75 * c[..., None]) + broad[sl][..., None] * 5
    rough[sl], metal[sl] = .42, .9
    y, x = np.mgrid[0:32, 0:S]
    q = x % p
    roller = np.abs(q - 0) % p
    roller = np.minimum(roller, p - roller) < 15
    plates = (np.abs(y - 15.5) > 9) & (np.abs(y - 15.5) < 15.5)
    c = np.where(plates, .8, np.where(roller, 1.0, 0))
    sl = slice(288, 320)
    alpha[sl] = np.maximum(c > 0, 0)
    h[sl] = gaussian_filter(c, 1) * 2
    rgb[sl] = np.array([112, 108, 102]) * (.4 + .6 * c[..., None])
    rough[sl], metal[sl] = .42, .9

    y, x = np.mgrid[0:64, 0:S]
    k = 1 - ((np.abs((x + y) % 16 - 8) < 1.6) | (np.abs((x - y) % 16 - 8) < 1.6))
    sl = slice(320, 384)
    h[sl] = gaussian_filter(k.astype(float), .7, mode="wrap") * 1.5 + fine[sl] * .1
    rgb[sl] = 30 + 14 * k[..., None] + np.clip(broad[sl], -1, 2)[..., None] * 3
    rough[sl] = .82

    for i, (_, (col, ro, me, amp, kind)) in enumerate(CELLS.items()):
        x0, y0 = 128 * (i % 8), 384 + 128 * (i // 8)
        s = np.s_[y0:y0 + 128, x0:x0 + 128]
        n = fine[s] * amp
        if kind == 1:
            n = n + np.repeat(gaussian_filter(rng.normal(size=(128, 1)), (.7, 0)), 128, 1) * .12
        if kind == 2:
            yy, xx = np.mgrid[0:128, 0:128]
            grain = np.sin((yy + gaussian_filter(rng.normal(size=(128, 128)), (4, 20)) * 90) * .5) * .5 + rng.normal(size=(128, 1)) * .3
            plank = np.abs((yy % 43) - 0) < 2
            n = grain * .3 - plank * 2
            rgb[s] = np.array(col) * (1 + grain[..., None] * .10) * np.where(plank, .35, 1)[..., None]
        elif kind == 3:
            yy, xx = np.mgrid[0:128, 0:128]
            w = np.sin(xx * np.pi / 2) * np.where((yy // 2) % 2, 1, -1) * .5
            n = w * .8
            rgb[s] = np.array(col) * (1 + .10 * w[..., None])
        else:
            rgb[s] = np.array(col) + fine[s][..., None] * amp * 5 + broad[s][..., None] * 2 * (1 if amp else .3)
        h[s] = n
        rough[s] = np.clip(ro + broad[s] * .035, .04, 1)
        metal[s] = me

    def stamp(box, draw, fill, r, m, up=.0, bg=None):
        x0, y0, x1, y1 = box
        im = Image.new("L", ((x1 - x0) * 4, (y1 - y0) * 4))
        draw(ImageDraw.Draw(im), 4)
        a = np.asarray(im.resize((x1 - x0, y1 - y0), Image.LANCZOS)) / 255.0
        s = np.s_[y0:y1, x0:x1]
        rgb[s] = fill if bg is None else a[..., None] * fill + (1 - a[..., None]) * np.array(bg)
        alpha[s] = a if bg is None else 1
        rough[s], metal[s] = r, m
        h[s] = gaussian_filter(a, .7) * up

    def stripes(d, k):
        for i, (w, a) in enumerate(((150, 0), (70, 178), (34, 270), (16, 320), (7, 350))):
            d.polygon([((20 + a + 40) * k, 14 * k), ((20 + a + w + 40) * k, 14 * k), ((20 + a + w) * k, 82 * k), ((20 + a) * k, 82 * k)], fill=255)
    stamp((0, 644, 512, 740), stripes, np.array([40, 42, 45]), .3, 0)

    def badge(d, k):
        d.ellipse([3 * k, 3 * k, 117 * k, 117 * k], fill=255)
        d.ellipse([10 * k, 10 * k, 110 * k, 110 * k], fill=60)
        for i in range(4):
            d.arc([24 * k, (30 + i * 14) * k, 60 * k, (58 + i * 14) * k], 180, 360, fill=255, width=5 * k)
            d.arc([60 * k, (30 + i * 14) * k, 96 * k, (58 + i * 14) * k], 0, 180, fill=255, width=5 * k)
    stamp((520, 642, 640, 764), badge, np.array([214, 215, 216]), .25, 1, 1.0, bg=(34, 36, 40))
    yy, xx = np.mgrid[0:122, 0:120]
    alpha[642:764, 520:640] = np.hypot(yy - 60, xx - 60) < 58

    def spec(d, k):
        f = ImageFont.truetype(BOLD, 15 * k)
        d.text((4 * k, 6 * k), "6061-T6 DOUBLE BUTTED   700C", 255, font=f)
        d.text((4 * k, 30 * k), "DESIGNED FOR CITY STREETS", 255, font=f)
    stamp((648, 644, 1020, 700), spec, np.array([225, 225, 220]), .35, 0)

    yy, xx = (np.mgrid[0:1024, 0:1024] - 511.5) / 512
    r, a = np.hypot(yy, xx), np.arctan2(yy, xx)
    ring = (r > .76 + .015 * np.sin(a * 6)) & (r < .985 + .010 * np.sin(a * 12))
    holes = np.zeros_like(ring)
    for k in range(3):
        hr = .82 + .055 * k
        ha = (a + k * .09) % (np.pi / 12) - np.pi / 24
        holes |= np.hypot(r - hr, ha * hr) < .020
    arm = np.abs(((a + (r - .3) * .8) % (np.pi / 3)) - np.pi / 6) * r < .055
    hub = (r < .34) & (r > .16)
    m = (ring & ~holes) | (arm & (r > .3) & (r < .8)) | hub
    m = np.asarray(Image.fromarray((m * 255).astype("u1")).resize((256, 256), Image.LANCZOS)) / 255.0
    s = np.s_[768:1024, 0:256]
    alpha[s] = m
    rgb[s] = 176 + broad[s][..., None] * 4
    rough[s], metal[s] = .3, 1
    h[s] = gaussian_filter(m, .7)

    im = Image.new("L", (1024, 1024))
    d = ImageDraw.Draw(im)
    for i in range(28):
        t = 2 * np.pi * i / 28
        o = t + (.9 if i % 2 else -.9)
        d.line([512 + 40 * np.cos(o), 512 + 40 * np.sin(o), 512 + 506 * np.cos(t), 512 + 506 * np.sin(t)], fill=255, width=9)
    d.ellipse([452, 452, 572, 572], fill=255)
    m = np.asarray(im.resize((256, 256), Image.LANCZOS)) / 255.0
    s = np.s_[768:1024, 256:512]
    alpha[s] = np.clip(m * 2.2, 0, 1)
    rgb[s] = 150
    rough[s], metal[s] = .35, 1

    s = np.s_[768:1024, 512:768]
    yy, xx = np.mgrid[0:256, 0:256]
    seam = np.exp(-((np.abs(xx - 128) - 62 - 14 * np.sin(yy / 256 * np.pi)) / 2.2) ** 2)
    stitch = np.exp(-((np.abs(xx - 128) - 68 - 14 * np.sin(yy / 256 * np.pi)) / 1.5) ** 2) * ((yy % 8) < 5)
    chan = np.exp(-((xx - 128) / 11) ** 4) * (yy > 50) * (yy < 215)
    h[s] = fine[s] * .30 - seam * 1.5 + stitch * .8 - gaussian_filter(chan, 3) * 2
    rgb[s] = 34 + fine[s][..., None] * 1.8 + stitch[..., None] * 60 - chan[..., None] * 8
    rough[s] = .62 - .12 * np.exp(-((xx - 128) / 80) ** 2)

    s = np.s_[768:1024, 768:1024]
    w = (np.minimum(xx % 32, 32 - xx % 32) < 2.6) | (np.minimum(yy % 32, 32 - yy % 32) < 2.6)
    alpha[s] = w
    rgb[s], rough[s], metal[s] = 40, .4, .3
    h[s] = gaussian_filter(w.astype(float), .8) * 1.5

    gy, gx = np.gradient(h)
    n = np.stack([-gx, gy, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    bleed = Image.fromarray(np.clip(rgb, 0, 255).astype("u1"))
    out = np.dstack([np.asarray(bleed), (np.clip(alpha, 0, 1) * 255).astype("u1")])
    orm = np.dstack([np.full((S, S), 255), rough * 255, metal * 255]).clip(0, 255).astype("u1")
    return out, orm, ((n * .5 + .5) * 255 + .5).astype("u1")


if __name__ == "__main__":
    for n, a in zip(("albedo", "orm", "normal"), build()):
        Image.fromarray(a).save(f"/tmp/bike_{n}.png")
