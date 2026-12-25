#!/bin/sh
# Import game/assets in a throwaway Godot project and load every GLB, image and sound. Usage: check_godot.sh [subfolder ...]
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
godot=${GODOT:-$HOME/opt/godot}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/assets"
printf 'config_version=5\n[application]\nconfig/name="assetcheck"\nconfig/features=PackedStringArray("4.8")\n' > "$work/project.godot"
if [ $# -eq 0 ]; then cp -r "$root/game/assets/." "$work/assets/"; else
  for d in "$@"; do mkdir -p "$work/assets/$(dirname "$d")"; cp -r "$root/game/assets/$d" "$work/assets/$d"; done; fi
cp "$root/tools/assets/check_load.gd" "$work/"
"$godot" --headless --path "$work" --import > "$work/log" 2>&1 || { tail -40 "$work/log"; exit 1; }
grep -E "ERROR|WARNING|SCRIPT" "$work/log" | sort | uniq -c | head -40 || true
"$godot" --headless --path "$work" -s check_load.gd
