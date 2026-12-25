"""Prepare material layers for the ground and facade texture arrays.

For each id, the asset agent's processed set is used when present
(game/assets/textures/<id>/{albedo,normal,roughness}.*); otherwise a CC0 ambientCG
stand-in is fetched. Writes build/tex/<array>/<nn>_{a,n}.png for bake_textures.gd:
  a = albedo rgb + roughness alpha,  n = normal xy + height/ao in blue
"""
import io
import sys
import zipfile

import numpy as np
import requests
from PIL import Image

from common import BUILD, CACHE, ROOT

# id, ambientCG stand-in, target mean sRGB colour, contrast
GROUND = [
    ("asphalt_worn", "Road012C", (92, 92, 94), 1.0),
    ("asphalt_fine", "Road013A", (84, 85, 88), 1.0),
    ("granite_kerb", "Granite005B", (150, 148, 145), 1.0),
    ("concrete_walk", "Concrete034", (158, 155, 148), 1.1),
    ("hex_paver", "PavingStones130", (118, 116, 113), 1.0),
    ("park_path", "Asphalt025C", (104, 101, 97), 1.0),
    ("grass_lawn", "Grass004", (74, 88, 42), 0.9),
    ("granite_paver", "PavingStones128", (146, 143, 138), 0.9),
    ("lot_concrete", "Concrete047A", (134, 131, 124), 1.0),
    ("dirt", "Ground103", (124, 106, 84), 1.0),
    ("wood_deck", "Planks037A", (128, 112, 94), 0.8),
    ("schist_rock", "Rock030", (110, 107, 102), 1.0),
    ("belgian_block", "PavingStones070", (118, 114, 110), 0.9),
    ("grass_leaves", "Ground037", (92, 92, 56), 0.9),
    ("asphalt_cracked", "Road012B", (98, 98, 99), 1.0),
    ("stone_wall", "Bricks108A", (126, 121, 112), 0.9),
    ("gravel", "Gravel043", (128, 124, 117), 1.0),
]
FACADE = [
    ("brick_red", "Bricks101", (128, 70, 54), 0.9),
    ("brick_brown", "Bricks085", (104, 72, 58), 0.9),
    ("brick_buff", "Bricks093", (176, 154, 122), 1.0),
    ("brick_white", "Bricks060", (196, 192, 182), 1.0),
    ("brownstone", "Plaster001", (104, 74, 58), 1.6),
    ("limestone_smooth", "Concrete048", (188, 178, 158), 1.0),
    ("limestone_ashlar", "Bricks066", (182, 172, 154), 0.9),
    ("granite_polished", "Granite005A", (108, 103, 101), 1.0),
    ("concrete_wall", "Concrete042A", (142, 138, 131), 1.0),
    ("terracotta_glazed", "Bricks103", (196, 184, 162), 0.8),
    ("metal_panel", "Concrete030", (120, 124, 128), 0.5),
    ("copper_verdigris", "Concrete036", (104, 142, 124), 0.9),
    ("shutter_rolldown", "Concrete045", (128, 128, 126), 1.0),
    ("roof_tar", "Asphalt025C", (62, 62, 64), 1.0),
    ("roof_gravel", "Gravel043", (128, 124, 116), 1.0),
    ("slate_roof", "RoofingTiles013A", (86, 88, 92), 0.9),
]


def fetch(aid):
    p = CACHE / "acg" / f"{aid}.zip"
    p.parent.mkdir(exist_ok=True)
    if not p.exists():
        r = requests.get(f"https://ambientcg.com/get?file={aid}_1K-JPG.zip", headers={"User-Agent": "nyc-ride-map-pipeline/1.0"}, timeout=300)
        r.raise_for_status()
        p.write_bytes(r.content)
    z = zipfile.ZipFile(p)

    def im(k, mode):
        n = next((n for n in z.namelist() if n.endswith(k + ".jpg")), None)
        return Image.open(io.BytesIO(z.read(n))).convert(mode) if n else None
    return im("_Color", "RGB"), im("_NormalGL", "RGB"), im("_Roughness", "L"), im("_AmbientOcclusion", "L")


def own(tid):
    d = ROOT / "game" / "assets" / "textures" / tid
    if not d.is_dir():
        return None

    def im(k, mode):
        f = next(iter(sorted(d.glob(f"*{k}*.png")) + sorted(d.glob(f"*{k}*.jpg")) + sorted(d.glob(f"*{k}*.webp"))), None)
        return Image.open(f).convert(mode) if f else None
    a = im("albedo", "RGB")
    return (a, im("normal", "RGB"), im("roughness", "L"), im("ao", "L")) if a else None


def lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def srgb(c):
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.clip(c, 0, None) ** (1 / 2.4) - 0.055)


def prep(name, layers, size):
    d = BUILD / "tex" / name
    d.mkdir(parents=True, exist_ok=True)
    for i, (tid, aid, target, con) in enumerate(layers):
        src = own(tid)
        real = src is not None
        a, n, r, ao = src or fetch(aid)
        a = lin(np.asarray(a.resize((size, size), Image.LANCZOS), np.float32) / 255)
        t = lin(np.array(target, np.float32) / 255)
        mean = a.reshape(-1, 3).mean(0)
        # keep some of the source chroma variation, but land on the art-directed mean
        a = (mean + (a - mean) * con) * (t / np.maximum(mean, 1e-3))
        a = np.clip(srgb(np.clip(a, 0, 1)), 0, 1)
        r = np.asarray((r or Image.new("L", (size, size), 200)).resize((size, size)), np.float32) / 255
        n = np.asarray((n or Image.new("RGB", (size, size), (128, 128, 255))).resize((size, size)), np.float32) / 255
        ao = np.asarray((ao or Image.new("L", (size, size), 255)).resize((size, size)), np.float32) / 255
        Image.fromarray((np.dstack([a, r]) * 255 + .5).astype(np.uint8), "RGBA").save(d / f"{i:02d}_a.png")
        Image.fromarray((np.dstack([n[..., 0], n[..., 1], ao]) * 255 + .5).astype(np.uint8), "RGB").save(d / f"{i:02d}_n.png")
        print(name, i, tid, "own" if real else aid)


if __name__ == "__main__":
    w = sys.argv[1:] or ["ground", "facade"]
    if "ground" in w:
        prep("ground", GROUND, 1024)
    if "facade" in w:
        prep("facade", FACADE, 1024)
