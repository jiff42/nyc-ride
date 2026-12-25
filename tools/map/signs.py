"""Shop sign and billboard atlases with invented brands.

build/tex2/signs.png      4 x 32 cells of 512 x 64; alpha = how strongly the pixel is lit at night
build/tex2/billboards.png 4 x 4 cells of 512 x 512 for Times Square screens
Fonts are SIL OFL / Apache faces from the Google Fonts repository; only rendered pixels ship.
"""
import colorsys
import math
import random

import numpy as np
import requests
from PIL import Image, ImageDraw, ImageFilter, ImageFont

from common import BUILD, CACHE

OUT = BUILD / "tex2"
OUT.mkdir(parents=True, exist_ok=True)
FONTS = {
    "bebas": "ofl/bebasneue/BebasNeue-Regular.ttf", "anton": "ofl/anton/Anton-Regular.ttf", "abril": "ofl/abrilfatface/AbrilFatface-Regular.ttf",
    "lobster": "ofl/lobster/Lobster-Regular.ttf", "pacifico": "ofl/pacifico/Pacifico-Regular.ttf", "alfa": "ofl/alfaslabone/AlfaSlabOne-Regular.ttf",
    "archivo": "ofl/archivoblack/ArchivoBlack-Regular.ttf", "righteous": "ofl/righteous/Righteous-Regular.ttf", "dmserif": "ofl/dmserifdisplay/DMSerifDisplay-Regular.ttf",
    "poiret": "ofl/poiretone/PoiretOne-Regular.ttf", "playball": "ofl/playball/Playball-Regular.ttf", "limelight": "ofl/limelight/Limelight-Regular.ttf",
    "staatliches": "ofl/staatliches/Staatliches-Regular.ttf", "yeseva": "ofl/yesevaone/YesevaOne-Regular.ttf", "russo": "ofl/russoone/RussoOne-Regular.ttf",
    "secular": "ofl/secularone/SecularOne-Regular.ttf", "krona": "ofl/kronaone/KronaOne-Regular.ttf",
}

SHOPS = """Marlowe Deli|deli
Ninth & Vine|wine
Corner Bagel Works|food
Sal's Slice House|pizza
Golden Ladle Noodles|noodle
Hudson Bean Co.|coffee
Paper Lantern Tea|tea
Brightwell Pharmacy|pharm
Orchard Lane Grocers|deli
Lucky Penny Diner|diner
Copper Kettle Cafe|coffee
Westside Hardware|hard
Ferris & Lowe|fashion
NORDEN|fashion
Atelier Moreau|fashion
Calloway Shoes|fashion
The Daily Loaf|food
Tidewater Oyster Bar|bar
Finnegan's Rest|bar
Blue Heron Books|book
Knickerbocker Camera|elec
Volt & Vector|elec
Stitch & Thimble|craft
Petal Street Florist|flower
Halcyon Optics|optic
Uptown Dry Cleaners|clean
Sunrise Laundromat|clean
Kips Barber Shop|barber
Luna Nail Studio|beauty
Velvet Salon|beauty
Empire Pizza Oven|pizza
Taqueria El Faro|taco
Bao Alley|noodle
Saffron Court|curry
Osteria Bellini|ital
Trattoria Nonna Pia|ital
Le Petit Quai|french
Kiso Sushi|sushi
Seoul Ember BBQ|korea
Athena Gyro|food
Halal Star Grill|food
Juniper Juice Bar|juice
Scoops on Broadway|ice
Crumb Theory Bakery|food
Manhattan Fruit Stand|deli
24 Hour Convenience|deli
Riverline Bank|bank
First Meridian Bank|bank
Beacon Credit Union|bank
Parcel Post & Print|print
Copy Cat Printing|print
Gotham Vinyl|music
Tremolo Guitars|music
Bell & Barrow Jewelers|jewel
Astor Watch Repair|jewel
Diamond Row Exchange|jewel
Fifth & Fable|fashion
MODA NOVE|fashion
Harlow Denim|fashion
Stride Athletic|sport
Spoke & Chain Cycles|bike
Pedal Republic|bike
Peak Fitness Club|sport
Cobalt Yoga|sport
Toy Harbor|toy
Comet Comics|book
Souvenir Junction|gift
I Ride NY Gifts|gift
Skyline Gifts & Luggage|gift
Theatre Row Tickets|theatre
Marquee Bar & Grill|bar
Stagehand Tavern|bar
Orpheum Rehearsal|theatre
Green Ledger Kitchen|salad
Leaf & Grain|salad
Smokestack Burgers|burger
Patty Union|burger
Hot Griddle|diner
Cedar Mezze|food
Pelham Tobacco|deli
Mercer Paint Supply|hard
Lamplight Interiors|home
Quill Stationers|book
Garment District Fabrics|craft
Button & Bow Trim|craft
Zipper King|craft
Hatmaker's Row|fashion
Regent Tailors|fashion
Parkview Realty|bank
Grand Hotel Essex|hotel
Hotel Marguerite|hotel
The Lindqvist|hotel
Columbus Wine Cellar|wine
Prospect Pet Supply|pet
Tails & Co.|pet
Mint Mobile Repair|elec
Quick Key Locksmith|hard
Sterling Dental|optic
Midtown Eye Care|optic
Harbor Fish Market|fish
Butcher & Bone|fish
Dumpling Depot|noodle
Ramen Hachi|noodle
Pho Lantern|noodle
Curry Leaf|curry
Café Volta|coffee
Third Rail Roasters|coffee
Morning Ledger|coffee
Doughnut Theory|ice
Gelato Vero|ice
Art & Easel|craft
Gallery Nine Forty|book
Museum Cafe|coffee
Lens & Light|elec
Radio Row Audio|elec
Carnegie Sheet Music|music
Lyric Costume Hire|theatre
Broadway Shine|barber
Tri-State Travel|bank
Bellhop Lounge|bar
The Cooper's Barrel|bar
Rosewater Spa|beauty
Mirror Mirror|beauty
Kite & Key|toy
Nightjar|bar
Ivory Tower Pianos|music
Oak & Ember|french
Plaza Newsstand|deli""".splitlines()

STY = {   # category: (backgrounds, text colours, fonts)
    "deli": (["#0b5d3b", "#b3221c", "#e8b81b", "#143d7a"], ["#fff6d8", "#ffffff", "#ffe14d"], ["alfa", "archivo", "bebas"]),
    "food": (["#7c2d12", "#f3ead7", "#1f2937", "#a01c1c"], ["#fbe7c1", "#ffffff"], ["lobster", "abril", "archivo"]),
    "coffee": (["#2b211c", "#efe6d8", "#1d3b36", "#101010"], ["#efe2cb", "#ffffff"], ["yeseva", "poiret", "dmserif", "secular"]),
    "fashion": (["#0d0d0f", "#f4f2ee", "#1b1b22", "#d8d2c6"], ["#f4f2ee", "#e6d7b8"], ["krona", "dmserif", "abril", "poiret"]),
    "bank": (["#12305c", "#0f4c4a", "#5b1220", "#e9edf2"], ["#ffffff"], ["krona", "secular", "archivo"]),
    "bar": (["#101410", "#3b0f14", "#1a2a1f"], ["#ffcf6b", "#ff6b4a", "#8affc1"], ["limelight", "playball", "righteous"]),
}
MAP = dict(wine="bar", pizza="food", noodle="deli", tea="coffee", pharm="bank", diner="food", hard="deli", book="coffee", elec="bank", craft="food",
           flower="coffee", optic="bank", clean="bank", barber="food", beauty="fashion", taco="food", curry="food", ital="coffee", french="coffee", sushi="fashion",
           korea="bar", juice="deli", ice="food", print="bank", music="bar", jewel="fashion", sport="bank", bike="deli", toy="deli", gift="deli",
           theatre="bar", salad="deli", burger="food", home="coffee", hotel="fashion", pet="deli", fish="deli")


def font(k, sz):
    p = CACHE / "fonts" / f"{k}.ttf"
    p.parent.mkdir(exist_ok=True)
    if not p.exists():
        r = requests.get("https://raw.githubusercontent.com/google/fonts/main/" + FONTS[k], timeout=60)
        r.raise_for_status()
        p.write_bytes(r.content)
    return ImageFont.truetype(str(p), sz)


def fit(d, text, fk, w, h):
    s = h
    while s > 8:
        f = font(fk, s)
        b = d.textbbox((0, 0), text, font=f)
        if b[2] - b[0] <= w and b[3] - b[1] <= h:
            return f, b
        s -= 2
    return f, b


def rgb(h):
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def shops():
    R = random.Random(11)
    im = Image.new("RGBA", (2048, 2048))
    assert len(SHOPS) == 128, len(SHOPS)
    for i, s in enumerate(SHOPS):
        name, cat = s.split("|")
        bgs, fgs, fs = STY[cat if cat in STY else MAP[cat]]
        bg, fg, fk = rgb(R.choice(bgs)), rgb(R.choice(fgs)), R.choice(fs)
        if sum(bg) > 560:
            fg = R.choice([(20, 20, 24), (110, 20, 24), (18, 52, 88), (16, 70, 48)])
        W, H = 512 * 2, 64 * 2
        c = Image.new("RGB", (W, H), bg)
        m = Image.new("L", (W, H), 60 if R.random() < .6 else 20)
        d, dm = ImageDraw.Draw(c), ImageDraw.Draw(m)
        for y in range(H):    # soft vertical shading
            k = 1.08 - .2 * y / H
            d.line([(0, y), (W, y)], fill=tuple(min(255, int(v * k)) for v in bg))
        if R.random() < .5:
            bc = fg if R.random() < .5 else tuple(int(v * .6) for v in bg)
            d.rectangle([5, 5, W - 6, H - 6], outline=bc, width=3)
        t = name.upper() if fk in ("bebas", "anton", "krona", "archivo") and R.random() < .8 else name
        f, b = fit(d, t, fk, W * R.uniform(.62, .84), H * .62)
        x, y = (W - (b[2] - b[0])) / 2 - b[0], (H - (b[3] - b[1])) / 2 - b[1]
        d.text((x + 3, y + 3), t, font=f, fill=tuple(int(v * .45) for v in bg))
        d.text((x, y), t, font=f, fill=fg)
        dm.text((x, y), t, font=f, fill=255)
        c.putalpha(m)
        im.paste(c.resize((512, 64), Image.LANCZOS), (i % 4 * 512, i // 4 * 64))
    im.save(OUT / "signs.png")


ADS = [("AURELIA", "a new musical", "limelight"), ("VOLTA", "the electric season", "krona"), ("KITE COLA", "lift off", "lobster"), ("NORDEN", "autumn / winter", "poiret"),
       ("MOONSHOT", "only in cinemas", "anton"), ("STRIDE", "run the city", "russo"), ("PAPER TIGERS", "now on broadway", "abril"), ("HALO", "phone. reimagined.", "krona"),
       ("LUMEN", "skincare by night", "dmserif"), ("THE LAST FERRY", "a play in two acts", "yeseva"), ("BRIO", "sparkling espresso", "pacifico"), ("ORBITAL", "world tour", "righteous"),
       ("CITRINE", "eau de parfum", "playball"), ("GHOST LIGHT", "tonight 8pm", "limelight"), ("PEDAL REPUBLIC", "ride more", "staatliches"), ("SOLSTICE", "the album", "abril")]


def boards():
    R = random.Random(5)
    im = Image.new("RGB", (2048, 2048))
    for i, (t, sub, fk) in enumerate(ADS):
        S = 512
        h = R.random()
        h2 = (h + R.choice([.08, .5, .33, -.12])) % 1
        a = np.array(colorsys.hsv_to_rgb(h, R.uniform(.65, .95), R.uniform(.55, 1)))
        b = np.array(colorsys.hsv_to_rgb(h2, R.uniform(.5, .95), R.uniform(.15, .7)))
        Y, X = np.mgrid[0:S, 0:S] / S
        an = R.uniform(0, 2 * math.pi)
        k = np.clip((X - .5) * math.cos(an) + (Y - .5) * math.sin(an) + .5, 0, 1)[..., None]
        g = a * k + b * (1 - k)
        typ = i % 4
        for _ in range({0: 1, 1: 7, 2: 16, 3: 5}[typ]):
            cx, cy, r = R.random(), R.random() * .8, R.uniform(.08, .42)
            q = np.hypot(X - cx, Y - cy)
            c = np.array(colorsys.hsv_to_rgb((h + R.uniform(-.1, .1) + R.choice([0, .5])) % 1, R.uniform(.2, .8), 1))
            if typ in (0, 1):
                w = np.exp(-(q / r) ** 2)[..., None]
                g = g * (1 - .8 * w) + c * .8 * w
            elif typ == 2:
                w = (np.abs(((X * math.cos(cx * 6) + Y * math.sin(cx * 6)) * 9 + cy * 7) % 1 - .5) < .06)[..., None]
                g = g * (1 - .25 * w) + c * .25 * w
            else:
                w = ((q < r) & (q > r * .82))[..., None]
                g = g * (1 - .7 * w) + c * .7 * w
        c = Image.fromarray((np.clip(g, 0, 1) * 255).astype(np.uint8))
        # an abstract product or figure silhouette
        d = ImageDraw.Draw(c, "RGBA")
        if typ == 0:
            d.ellipse([150, 60, 362, 272], fill=(255, 255, 255, 50))
            d.rounded_rectangle([206, 90, 306, 300], 40, fill=(250, 250, 255, 220))
            d.rounded_rectangle([232, 50, 280, 100], 10, fill=(30, 30, 36, 230))
        elif typ == 1:
            d.polygon([(256, 40), (430, 330), (82, 330)], fill=(255, 255, 255, 60))
            d.ellipse([196, 110, 316, 230], fill=(255, 240, 220, 210))
        elif typ == 3:
            for q in range(5):
                d.rectangle([60 + q * 82, 330 - 40 * ((q * 3) % 5) - 60, 118 + q * 82, 330], fill=(255, 255, 255, 120))
        f, b2 = fit(d, t, fk, S * .86, 92)
        x, y = (S - b2[2] + b2[0]) / 2 - b2[0], 348 - b2[1]
        d.text((x + 3, y + 4), t, font=f, fill=(0, 0, 0, 140))
        d.text((x, y), t, font=f, fill=(255, 255, 255, 255))
        f, b2 = fit(d, sub, "secular", S * .6, 32)
        d.text(((S - b2[2] + b2[0]) / 2 - b2[0], 458 - b2[1]), sub, font=f, fill=(255, 255, 255, 235))
        im.paste(c, (i % 4 * S, i // 4 * S))
    im.save(OUT / "billboards.png")


if __name__ == "__main__":
    shops()
    boards()
