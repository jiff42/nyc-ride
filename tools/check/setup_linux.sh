#!/usr/bin/env bash
# Install everything needed to open, check and package the game on Ubuntu 24.04. Safe to run again.
#   tools/check/setup_linux.sh [--no-wine]
# About 3 GB of disk. Needs sudo for system packages.
set -euo pipefail
VER=4.8
BASE="https://github.com/godotengine/godot-builds/releases/download/$VER-stable"
TPL="$HOME/.local/share/godot/export_templates/$VER.stable"
WINE=1; [[ "${1:-}" == "--no-wine" ]] && WINE=0
say() { echo "== $*"; }

say "System packages"
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y -qq curl unzip zip git python3-venv python3-pil python3-numpy imagemagick xvfb xauth \
  mesa-vulkan-drivers libvulkan1 libgl1 libegl1 libxcursor1 libxinerama1 libxrandr2 libxi6 libxkbcommon0 \
  libfontconfig1 libasound2t64 pulseaudio pulseaudio-utils >/dev/null

fetch() { # file: download into a temp dir and verify against the official checksums
  curl -fL --retry 3 -sS -o "$TMP/$1" "$BASE/$1"
  curl -fL --retry 3 -sS -o "$TMP/SHA512-SUMS.txt" "$BASE/SHA512-SUMS.txt"
  (cd "$TMP" && grep " $1\$" SHA512-SUMS.txt | sha512sum -c --quiet)
}
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

if [[ "$(godot --version 2>/dev/null)" == "$VER.stable"* ]]; then say "Godot $VER already installed"; else
  say "Godot $VER"
  fetch "Godot_v$VER-stable_linux.x86_64.zip"
  unzip -qo "$TMP/Godot_v$VER-stable_linux.x86_64.zip" -d "$TMP"
  sudo install -m 755 "$TMP/Godot_v$VER-stable_linux.x86_64" /usr/local/bin/godot
fi

if [[ -f "$TPL/windows_release_x86_64.exe" ]]; then say "Windows export templates already installed"; else
  say "Windows export templates (1.35 GB download)"
  fetch "Godot_v$VER-stable_export_templates.tpz"
  mkdir -p "$TPL"
  unzip -qoj "$TMP/Godot_v$VER-stable_export_templates.tpz" 'templates/windows_*x86_64*' 'templates/version.txt' -d "$TPL"
fi

if [[ $WINE == 1 ]]; then
  if [[ "$(wine --version 2>/dev/null)" =~ ^wine-(1[1-9]|[2-9][0-9]) ]]; then say "Wine already installed"; else
    say "Wine 11 or newer from winehq.org (Ubuntu's own Wine 9 crashes on the game)"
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
say "Installed: godot $(godot --version), $([[ $WINE == 1 ]] && wine --version || echo 'no wine')"
