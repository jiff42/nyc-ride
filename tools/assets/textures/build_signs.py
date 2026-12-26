"""Generate crisp, zero-noise 2048x2048 NYC fictional storefront sign atlas (CC0).

Layout: 4 columns x 32 rows = 128 unique storefront fascia signs (512 x 64 px each).
RGB holds rich Manhattan awning/fascia colors & crisp anti-aliased typography.
Alpha holds ONLY the night-illumination mask (bright on lettering/accents, 0 on dark background)
so signs glow like real backlit NYC fascia lettering instead of blowing out as flat rectangles.
Zero real brand names or logos.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

OUT_PATH = Path("game/world/textures/signs.png")

NAMES = [
    "HUDSON COFFEE CO.", "COLUMBUS BAKERY", "WESTSIDE BOOKS", "CENTRAL PHARMACY",
    "BROADWAY DELI", "EIGHTH AVE MARKET", "PARKVIEW FLORIST", "FIFTY-NINTH DINER",
    "MERIDIAN BISTRO", "NORTHSIDE OPTICS", "IRONWOOD BARBERS", "LINCOLN CLEANERS",
    "CIRCLE ESPRESSO", "CORNER BAGELS", "GREENLEAF GROCERS", "RIVERSIDE PASTA",
    "VELVET JAZZ ROOM", "MAPLE & RYE", "MIDTOWN TAILOR", "HARBOR SEAFOOD",
    "ALDER STATIONERY", "STONEWALL HARDWARE", "GOLDEN CRUMB", "ORCHARD JUICE BAR",
    "LINDEN GALLERY", "SUBWAY NEWSSTAND", "BLUEBELL PATISSERIE", "SUMMIT SHOES",
    "BEACON MUSIC SHOP", "GRAMERCY FLOWERS", "CORNERSTONE CAFE", "ASTER BOUTIQUE",
    "WESTEND PIZZA", "CHELSEA VINYL", "BRYANT PRINT CO.", "LAUREL WINE SHOP",
    "MERCER FRAMING", "SILVER SPOON DELI", "COPPER KETTLE TEA", "HIGHLINE CYCLES",
    "CARNEGIE JEWELERS", "CEDAR ROASTERS", "PIER 59 OYSTER", "OAKLEAF APOTHECARY",
    "ASTOR ANTIQUES", "UNION WATCH REPAIR", "BOWERY BREAD CO.", "LENOX LEATHER",
    "AVENUE TRATTORIA", "JUNIPER KITCHEN", "CLOVERFIELD BOOKS", "METRO PHOTO LAB",
    "FULTON HARDWARE", "REDWOOD TAPROOM", "SAFFRON SPICE", "PINECREST PASTRY",
    "WESTWAY PET SHOP", "VERANDA BISTRO", "CORAL NOODLE HOUSE", "SUTTON SUITS",
    "CANAL ART SUPPLY", "BRAMBLE FLORAL", "DAYBREAK DONUTS", "PALISADE OPTIMAL",
    "MARLOWE BAKERY", "CORTLANDT CAFE", "TERRACE SUSHI", "AMBER ROASTERY",
    "SPRING ST. TACOS", "HARVEST TABLE", "BEEKMAN CIGARS", "MONROE LOCKSMITH",
    "ST. CLAIR SHOES", "HEARTH & LOAF", "VANDERBILT PRESS", "LARKSPUR TEA",
    "WAVERLY CINEMA", "MOTT ST. DUMPLINGS", "KENSINGTON MENS", "SUNRISE BAGEL CO.",
    "CARTER & SONS", "ELM ST. GROCERY", "IVORY PIANO SHOP", "MIDDAY SANDWICHES",
    "CROSSTOWN DRY", "BELMONT PIZZERIA", "OLIVE & THYME", "FOUNDRY COFFEE",
    "GRAND ST. RAMEN", "CHATHAM BOOKS", "MARIGOLD SALON", "LIBERTY HARDWARE",
    "HUDSON YARD DELI", "BROOKSIDE FLORAL", "PEONY PATISSERIE", "WESTFIELD OPTIC",
    "SEVENTH AVE JAZZ", "CLAYTON TAILORS", "NORTHSTAR BIKES", "PENN STATION CAFE",
    "ESSEX MARKET", "GOTHAM NOODLES", "ROOSEVELT PRESS", "HEMLOCK & PINE",
    "BLEECKER MUSIC", "COLUMBIA COFFEE", "AMSTERDAM BISTRO", "MADISON FRAMERS",
    "VERMONT CREAMERY", "SYCAMORE WINE", "CENTRAL ROAST", "TIMES SQUARE BOOKS",
    "KILN CERAMICS", "UPPER WEST DELI", "PORTLANDIA TEA", "STELLAR ELECTRONICS",
    "MERCANTILE GOODS", "BRIARWOOD INN", "EASTSIDE BAKERY", "CRESTVIEW CLEANERS",
    "BAYVIEW SEAFOOD", "ORION WATCHES", "MEADOWLARK CAFE", "STARLIGHT DINER",
    "HAWTHORNE BOOKS", "FOUNTAIN PHARMACY", "EMERALD BARBER", "SKYLINE FLORIST",
]

PALETTES = [
    # (bg_rgb, text_rgb, border_rgb)
    ((22, 46, 36), (232, 206, 148), (184, 152, 92)),   # Hunter green & brass
    ((74, 22, 24), (242, 228, 204), (196, 168, 118)),  # Oxblood & cream
    ((20, 26, 38), (238, 236, 228), (156, 164, 178)),  # Midnight navy & ivory
    ((28, 28, 30), (238, 198, 116), (120, 116, 108)),  # Charcoal & warm gold
    ((228, 220, 202), (32, 28, 26), (112, 96, 74)),    # Classic cream & espresso
    ((48, 32, 24), (240, 218, 176), (168, 128, 82)),   # Espresso brown & cream
    ((118, 42, 30), (244, 234, 216), (210, 178, 136)), # Terracotta & cream
    ((24, 52, 68), (238, 232, 214), (176, 156, 118)),  # Slate blue & ivory
]

FONTS = [
    "/usr/share/fonts/truetype/liberation/LiberationSerif-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/freefont/FreeSansBold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-BoldItalic.ttf",
]


def load_font(path, size):
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.load_default()


def main():
    w, h = 2048, 2048
    cw, ch = w // 4, h // 32  # 512 x 64
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    for idx in range(128):
        col = idx % 4
        row = idx // 4
        x0, y0 = col * cw, row * ch
        bg, fg, bdr = PALETTES[(idx * 3 + row) % len(PALETTES)]
        name = NAMES[idx % len(NAMES)]
        # Solid fascia panel (alpha 0 so night glow comes ONLY from lettering mask)
        draw.rectangle([x0, y0, x0 + cw - 1, y0 + ch - 1], fill=(*bg, 0))
        # Subtle inner pinstripe frame
        draw.rectangle([x0 + 6, y0 + 6, x0 + cw - 7, y0 + ch - 7], outline=(*bdr, 55), width=2)
        font_path = FONTS[idx % len(FONTS)]
        fsize = 30
        font = load_font(font_path, fsize)
        bbox = draw.textbbox((0, 0), name, font=font)
        tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
        while tw > cw - 44 and fsize > 18:
            fsize -= 2
            font = load_font(font_path, fsize)
            bbox = draw.textbbox((0, 0), name, font=font)
            tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
        tx = x0 + (cw - tw) // 2 - bbox[0]
        ty = y0 + (ch - th) // 2 - bbox[1]
        # Crisp typography with backlit emission mask (220 on dark signs, 30 on light cream signs)
        lit_a = 40 if sum(bg) > 500 else 225
        # Soft drop shadow on dark signs for depth
        if lit_a > 100:
            draw.text((tx + 2, ty + 2), name, font=font, fill=(10, 10, 12, 0))
        draw.text((tx, ty), name, font=font, fill=(*fg, lit_a))

    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    img.save(OUT_PATH, optimize=True)
    print(f"Wrote {OUT_PATH} ({OUT_PATH.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
