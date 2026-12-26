#!/usr/bin/env python3
"""Generate 10 side-by-side comparison PNGs and a combined contact sheet from two 10-shot capture dirs.

Usage:
  python3 tools/check/compare_10shots.py <left_dir> <right_dir> <out_dir> \
      [--left-label v0.3] [--right-label v0.4]
"""
import argparse
import json
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

SHOTS = [
    ("01", "01_columbus_circle_tp_day.png", "Columbus Circle TP Day"),
    ("02", "02_columbus_circle_fp_day.png", "Columbus Circle FP Day"),
    ("03", "03_commercial_street_closeup.png", "Commercial Street Close-up"),
    ("04", "04_bike_rider_closeup.png", "Bike & Rider Close-up"),
    ("05", "05_central_park_morning.png", "Central Park Morning"),
    ("06", "06_city_street_dusk.png", "City Street Dusk"),
    ("07", "07_commercial_night.png", "Commercial Street Night"),
    ("08", "08_rain_road.png", "Rainy Road"),
    ("09", "09_traffic_pedestrians_dense.png", "Dense Traffic & Pedestrians"),
    ("10", "10_map_boundary.png", "Map Perimeter Boundary"),
]

FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
]


def load_font(size: int) -> ImageFont.ImageFont:
    for p in FONT_CANDIDATES:
        if Path(p).is_file():
            try:
                return ImageFont.truetype(p, size)
            except OSError:
                continue
    return ImageFont.load_default()


def load_metrics(directory: Path) -> dict:
    mpath = directory / "metrics.json"
    if not mpath.is_file():
        return {}
    try:
        data = json.loads(mpath.read_text(encoding="utf-8"))
        return {s["filename"]: s for s in data.get("shots", []) if "filename" in s}
    except (OSError, json.JSONDecodeError, KeyError):
        return {}


def fmt_metrics(rec: dict) -> str:
    if not rec:
        return "metrics: n/a"
    draws = rec.get("draw_calls", "?")
    prims = rec.get("primitives", "?")
    if isinstance(prims, (int, float)):
        prims_s = f"{prims / 1000.0:.0f}k" if prims >= 1000 else str(int(prims))
    else:
        prims_s = str(prims)
    vram = rec.get("video_mem_mb", "?")
    vram_s = f"{vram:.0f}MB" if isinstance(vram, (int, float)) else str(vram)
    state = rec.get("chunk_state", "")
    return f"draws={draws}  tris={prims_s}  vram={vram_s}  {state}".strip()


def make_pair(
    left_img: Image.Image,
    right_img: Image.Image,
    scene_id: str,
    title: str,
    left_label: str,
    right_label: str,
    left_meta: dict,
    right_meta: dict,
    font_title: ImageFont.ImageFont,
    font_sub: ImageFont.ImageFont,
) -> Image.Image:
    w, h = left_img.size
    if right_img.size != (w, h):
        right_img = right_img.resize((w, h), Image.Resampling.LANCZOS)

    header_h = 76
    gap = 6
    canvas = Image.new("RGB", (w * 2 + gap, h + header_h), (18, 20, 26))
    draw = ImageDraw.Draw(canvas)

    # Top title strip
    draw.rectangle([0, 0, canvas.width, header_h], fill=(22, 26, 34))
    draw.text((16, 8), f"[{scene_id}] {title}", fill=(240, 244, 250), font=font_title)

    left_text = f"{left_label}  |  {fmt_metrics(left_meta)}"
    right_text = f"{right_label}  |  {fmt_metrics(right_meta)}"
    draw.text((16, 44), left_text, fill=(180, 205, 235), font=font_sub)
    draw.text((w + gap + 16, 44), right_text, fill=(165, 235, 185), font=font_sub)

    # Paste images and center divider
    canvas.paste(left_img.convert("RGB"), (0, header_h))
    canvas.paste(right_img.convert("RGB"), (w + gap, header_h))
    draw.rectangle([w, header_h, w + gap - 1, header_h + h], fill=(70, 78, 92))
    return canvas


def main() -> int:
    ap = argparse.ArgumentParser(description="Create side-by-side comparison plates and contact sheet.")
    ap.add_argument("left_dir", type=Path, help="Baseline capture directory (left side)")
    ap.add_argument("right_dir", type=Path, help="New capture directory (right side)")
    ap.add_argument("out_dir", type=Path, help="Output directory for comparison PNGs")
    ap.add_argument("--left-label", default="v0.3", help="Label for left images")
    ap.add_argument("--right-label", default="v0.4", help="Label for right images")
    args = ap.parse_args()

    args.out_dir.mkdir(parents=True, exist_ok=True)
    left_metrics = load_metrics(args.left_dir)
    right_metrics = load_metrics(args.right_dir)

    font_title = load_font(24)
    font_sub = load_font(18)

    pairs: list[Image.Image] = []
    missing = []
    for sid, fn, title in SHOTS:
        lp = args.left_dir / fn
        rp = args.right_dir / fn
        if not lp.is_file() or not rp.is_file():
            missing.append((fn, lp.is_file(), rp.is_file()))
            continue
        with Image.open(lp) as li, Image.open(rp) as ri:
            pair = make_pair(
                li, ri, sid, title,
                args.left_label, args.right_label,
                left_metrics.get(fn, {}), right_metrics.get(fn, {}),
                font_title, font_sub,
            )
        out_path = args.out_dir / f"compare_{fn}"
        pair.save(out_path, optimize=True)
        pairs.append(pair)
        print(f"wrote {out_path.name} ({pair.width}x{pair.height})")

    if missing:
        for fn, has_l, has_r in missing:
            print(f"ERROR: missing shot {fn} (left={has_l}, right={has_r})", file=sys.stderr)
        return 1

    # Build combined 2x5 contact sheet (each pair scaled to 1280px wide)
    cols = 2
    rows = (len(pairs) + cols - 1) // cols
    cell_w = 1280
    cell_h = int(round(pairs[0].height * (cell_w / pairs[0].width)))
    pad = 12
    banner_h = 56
    sheet = Image.new(
        "RGB",
        (cols * cell_w + (cols + 1) * pad, banner_h + rows * cell_h + (rows + 1) * pad),
        (14, 16, 22),
    )
    sdraw = ImageDraw.Draw(sheet)
    sdraw.text(
        (pad, 14),
        f"NYC Ride 10-Scene Comparison: {args.left_label} (Left) vs {args.right_label} (Right)",
        fill=(242, 246, 252),
        font=load_font(26),
    )
    for idx, pair in enumerate(pairs):
        r = idx // cols
        c = idx % cols
        thumb = pair.resize((cell_w, cell_h), Image.Resampling.LANCZOS)
        x = pad + c * (cell_w + pad)
        y = banner_h + pad + r * (cell_h + pad)
        sheet.paste(thumb, (x, y))

    sheet_path = args.out_dir / "contact_sheet.png"
    sheet.save(sheet_path, optimize=True)
    print(f"wrote {sheet_path.name} ({sheet.width}x{sheet.height})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
