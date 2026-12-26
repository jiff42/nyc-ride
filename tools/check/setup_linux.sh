#!/usr/bin/env bash
# Install or verify everything needed to open, check, build assets/maps, and package NYC Ride on Ubuntu 24.04.
# Safe to run repeatedly. Uses $HOME / $NYC_VENV / $NYC_CACHE (never hardcodes machine usernames).
#
# Usage:
#   tools/check/setup_linux.sh [--check] [--no-wine] [--no-python] [--with-blender] [--full]
#
# Flags:
#   --check         Read-only check of installed tools, Python venv, and external caches (no downloads/installs).
#   --no-wine       Skip Wine 11 installation.
#   --no-python     Skip Python 3.12 virtualenv setup.
#   --with-blender  Also install Blender 4.5.18 LTS + MPFB 2.0.18 extension.
#   --full          Enable Wine + Python venv + Blender 4.5.18 + MPFB 2.0.18 + cache directory layout.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GODOT_VER="4.8"
GODOT_BASE="https://github.com/godotengine/godot-builds/releases/download/$GODOT_VER-stable"
TPL="$HOME/.local/share/godot/export_templates/$GODOT_VER.stable"

BLENDER_VER="4.5.18"
BLENDER_ARCHIVE="blender-${BLENDER_VER}-linux-x64.tar.xz"
BLENDER_URL="https://download.blender.org/release/Blender4.5/${BLENDER_ARCHIVE}"
BLENDER_DIR="$HOME/opt/blender-${BLENDER_VER}-linux-x64"
MPFB_VER="2.0.18"
MPFB_URL="https://github.com/makehumancommunity/mpfb2/releases/download/v${MPFB_VER}/add-on-mpfb-v${MPFB_VER}.zip"

VENV="${NYC_VENV:-$HOME/.venv-nyc-ride}"
CACHE_ROOT="${NYC_CACHE_ROOT:-$HOME/cache/nyc-ride}"

DO_CHECK=0
DO_WINE=1
DO_PYTHON=1
DO_BLENDER=0

for arg in "$@"; do
  case "$arg" in
    --check) DO_CHECK=1 ;;
    --no-wine) DO_WINE=0 ;;
    --no-python) DO_PYTHON=0 ;;
    --with-blender) DO_BLENDER=1 ;;
    --full) DO_WINE=1; DO_PYTHON=1; DO_BLENDER=1 ;;
    -h|--help)
      sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "Unknown flag: $arg" >&2; exit 2 ;;
  esac
done

say() { echo "== $*"; }

check_env() {
  local ok=0
  say "Environment check (read-only)"
  if command -v godot >/dev/null 2>&1 && [[ "$(godot --version 2>/dev/null)" == "$GODOT_VER.stable"* ]]; then
    echo "  [OK] godot: $(godot --version)"
  else
    echo "  [MISSING] godot $GODOT_VER.stable"; ok=1
  fi
  if [[ -f "$TPL/windows_release_x86_64.exe" ]]; then
    echo "  [OK] Windows export template: $TPL/windows_release_x86_64.exe"
  else
    echo "  [MISSING] Windows export template ($TPL)"; ok=1
  fi
  if command -v wine >/dev/null 2>&1 && [[ "$(wine --version 2>/dev/null)" =~ ^wine-(1[1-9]|[2-9][0-9]) ]]; then
    echo "  [OK] wine: $(wine --version)"
  else
    echo "  [WARN] wine >= 11 not found (needed only for Windows smoke test)"
  fi
  if command -v ffmpeg >/dev/null 2>&1; then
    echo "  [OK] ffmpeg: $(ffmpeg -version | head -n 1)"
  else
    echo "  [WARN] ffmpeg not found"
  fi
  if command -v blender >/dev/null 2>&1; then
    echo "  [OK] blender: $(blender --version 2>/dev/null | head -n 1)"
  else
    echo "  [WARN] blender not found (needed only to rebuild rider/prop GLBs)"
  fi
  if [[ -x "$VENV/bin/python" ]]; then
    echo "  [OK] python venv: $VENV ($("$VENV/bin/python" --version))"
    "$VENV/bin/python" -c "import numpy, scipy, shapely, pyproj, rasterio, PIL, requests, mapbox_earcut, skimage, fast_simplification; print('  [OK] map/asset Python deps import cleanly')" \
      || { echo "  [MISSING] one or more Python packages in $VENV"; ok=1; }
  else
    echo "  [WARN] python venv not found at $VENV"
  fi
  echo "  [--] External caches under $CACHE_ROOT:"
  for sub in map map_build mh ph installers previews; do
    if [[ -d "$CACHE_ROOT/$sub" ]]; then
      echo "       present: $sub ($(du -sh "$CACHE_ROOT/$sub" 2>/dev/null | awk '{print $1}'))"
    else
      echo "       missing: $sub (re-downloadable, not stored in git)"
    fi
  done
  return $ok
}

if [[ $DO_CHECK == 1 ]]; then
  check_env
  exit $?
fi

say "System packages"
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq curl unzip zip git xz-utils ffmpeg python3-venv python3-pil python3-numpy imagemagick xvfb xauth \
  mesa-vulkan-drivers libvulkan1 libgl1 libegl1 libxcursor1 libxinerama1 libxrandr2 libxi6 libxkbcommon0 \
  libfontconfig1 libasound2t64 pulseaudio pulseaudio-utils libsm6 libxrender1 libxxf86vm1 libxfixes3 >/dev/null

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fetch_godot() {
  curl -fL --retry 3 -sS -o "$TMP/$1" "$GODOT_BASE/$1"
  curl -fL --retry 3 -sS -o "$TMP/SHA512-SUMS.txt" "$GODOT_BASE/SHA512-SUMS.txt"
  (cd "$TMP" && grep " $1\$" SHA512-SUMS.txt | sha512sum -c --quiet)
}

if command -v godot >/dev/null 2>&1 && [[ "$(godot --version 2>/dev/null)" == "$GODOT_VER.stable"* ]]; then
  say "Godot $GODOT_VER already installed"
else
  say "Installing Godot $GODOT_VER"
  fetch_godot "Godot_v$GODOT_VER-stable_linux.x86_64.zip"
  unzip -qo "$TMP/Godot_v$GODOT_VER-stable_linux.x86_64.zip" -d "$TMP"
  sudo install -m 755 "$TMP/Godot_v$GODOT_VER-stable_linux.x86_64" /usr/local/bin/godot
fi

if [[ -f "$TPL/windows_release_x86_64.exe" ]]; then
  say "Windows export templates already installed"
else
  say "Installing Windows export templates (1.35 GB download)"
  fetch_godot "Godot_v$GODOT_VER-stable_export_templates.tpz"
  mkdir -p "$TPL"
  unzip -qoj "$TMP/Godot_v$GODOT_VER-stable_export_templates.tpz" 'templates/windows_*x86_64*' 'templates/version.txt' -d "$TPL"
fi

if [[ $DO_WINE == 1 ]]; then
  if command -v wine >/dev/null 2>&1 && [[ "$(wine --version 2>/dev/null)" =~ ^wine-(1[1-9]|[2-9][0-9]) ]]; then
    say "Wine already installed ($(wine --version))"
  else
    say "Installing Wine 11+ from winehq.org (Ubuntu's Wine 9 crashes on the exported exe)"
    . /etc/os-release
    sudo dpkg --add-architecture i386
    sudo mkdir -pm755 /etc/apt/keyrings
    sudo curl -fsSL -o /etc/apt/keyrings/winehq-archive.key https://dl.winehq.org/wine-builds/winehq.key
    sudo curl -fsSL -o "/etc/apt/sources.list.d/winehq-$VERSION_CODENAME.sources" \
      "https://dl.winehq.org/wine-builds/ubuntu/dists/$VERSION_CODENAME/winehq-$VERSION_CODENAME.sources"
    sudo apt-get update -qq
    sudo apt-get install -y -qq --install-recommends winehq-stable >/dev/null
  fi
fi

if [[ $DO_PYTHON == 1 ]]; then
  say "Setting up Python virtualenv at $VENV"
  if [[ ! -x "$VENV/bin/python" ]]; then
    python3 -m venv "$VENV"
  fi
  "$VENV/bin/pip" install -q --upgrade pip
  "$VENV/bin/pip" install -q -r "$ROOT/tools/map/requirements.txt" scikit-image==0.26.0 fast_simplification==0.2.0
fi

mkdir -p "$CACHE_ROOT"/{map,map_build,mh,ph,installers,previews}

if [[ $DO_BLENDER == 1 ]]; then
  if command -v blender >/dev/null 2>&1 && [[ "$(blender --version 2>/dev/null | head -n 1)" == "Blender ${BLENDER_VER}"* ]]; then
    say "Blender ${BLENDER_VER} already installed"
  else
    say "Installing Blender ${BLENDER_VER} LTS to $BLENDER_DIR"
    mkdir -p "$HOME/opt"
    curl -fL --retry 3 -sS -o "$TMP/$BLENDER_ARCHIVE" "$BLENDER_URL"
    tar -xf "$TMP/$BLENDER_ARCHIVE" -C "$HOME/opt"
    sudo ln -sf "$BLENDER_DIR/blender" /usr/local/bin/blender
  fi
  MPFB_ZIP="$CACHE_ROOT/installers/add-on-mpfb-v${MPFB_VER}.zip"
  if [[ ! -d "$HOME/.config/blender/4.5/extensions/user_default/mpfb" ]]; then
    if [[ ! -f "$MPFB_ZIP" ]]; then
      say "Downloading MPFB ${MPFB_VER}"
      curl -fL --retry 3 -sS -o "$MPFB_ZIP" "$MPFB_URL"
    fi
    say "Installing MPFB ${MPFB_VER} into Blender 4.5"
    blender --command extension install-file -r user_default -e "$MPFB_ZIP"
  else
    say "MPFB already installed"
  fi
fi

check_env

cat <<EOF

== Next steps to re-fetch large external raw caches (not stored in GitHub):
  # 1) Raw NYC Open Data / OSM / USGS DEM / CityGML (~1.7 GB):
  NYC_CACHE="$CACHE_ROOT/map" NYC_BUILD="$CACHE_ROOT/map_build" "$VENV/bin/python" "$ROOT/tools/map/fetch.py"

  # 2) MakeHuman CC0/CC-BY packs (for rebuilding rider_default*.glb with Blender + MPFB):
  mkdir -p "$CACHE_ROOT/mh"
  curl -fL -o "$CACHE_ROOT/mh/makehuman_system_assets_cc0.zip" \
    https://files.makehumancommunity.org/asset_packs/makehuman_system_assets/makehuman_system_assets_cc0.zip
  curl -fL -o "$CACHE_ROOT/mh/shoes02_ccby.zip" \
    https://files.makehumancommunity.org/asset_packs/shoes02/shoes02_ccby.zip

  # 3) Verify project & run tests:
  godot --headless --path "$ROOT/game" --import
  godot --headless --fixed-fps 60 --path "$ROOT/game" res://core/tests/ride_tests.tscn
  "$VENV/bin/python" "$ROOT/tools/assets/build_manifest.py"
EOF
