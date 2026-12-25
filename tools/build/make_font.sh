#!/usr/bin/env bash
# Rebuild the Simplified Chinese UI fonts from the fonts-noto-cjk package.
# Needs: apt install fonts-noto-cjk fonttools
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$ROOT/game/ui/fonts"
python3 - "$TMP" <<'PY'
import sys
from fontTools.ttLib import TTCollection
for w in ("Regular", "Bold"):
    for f in TTCollection(f"/usr/share/fonts/opentype/noto/NotoSansCJK-{w}.ttc").fonts:
        name = f["name"].getDebugName(4)
        if "SC" in name and "Mono" not in name:
            f.save(f"{sys.argv[1]}/{w}.otf")
            break
PY
for w in Regular Bold; do
  pyftsubset "$TMP/$w.otf" --output-file="$ROOT/game/ui/fonts/NotoSansSC-$w.otf" \
    --unicodes="U+0020-007E,U+00B0,U+00B7,U+00D7,U+2013-2014,U+2018-201A,U+201C-201E,U+2020-2022,U+2026,U+2030,U+2190-2199,U+25A0-25CF,U+3000-303F,U+4E00-9FFF,U+FF00-FFEF" \
    --layout-features=kern --no-hinting --desubroutinize
done
