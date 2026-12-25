"""contact_sheet.py out.jpg [--cols 4] [--cell 480x360] images..."""
import argparse
from pathlib import Path

from PIL import Image, ImageDraw

p = argparse.ArgumentParser()
p.add_argument("out")
p.add_argument("images", nargs="+")
p.add_argument("--cols", type=int, default=4)
p.add_argument("--cell", default="480x360")
a = p.parse_args()
w, h = map(int, a.cell.split("x"))
rows = -(-len(a.images) // a.cols)
sheet = Image.new("RGB", (w * a.cols, (h + 18) * rows), (24, 24, 24))
d = ImageDraw.Draw(sheet)
for i, f in enumerate(a.images):
    im = Image.open(f).convert("RGB")
    im.thumbnail((w, h), Image.LANCZOS)
    x, y = i % a.cols * w, i // a.cols * (h + 18)
    sheet.paste(im, (x + (w - im.width) // 2, y))
    d.text((x + 6, y + h + 3), Path(f).stem, fill=(230, 230, 230))
sheet.save(a.out, quality=88)
