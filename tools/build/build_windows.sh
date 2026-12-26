#!/usr/bin/env bash
# Export, package and smoke-test the Windows build.
#   GODOT=/path/to/godot tools/build/build_windows.sh [--no-smoke] [zip-name]
# Needs Godot 4.8 with export templates. The smoke test also needs wine, Xvfb and a Vulkan driver.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GODOT="${GODOT:-godot}"
SMOKE=1
[[ "${1:-}" == "--no-smoke" ]] && { SMOKE=0; shift; }
NAME="${1:-NYC-Ride-Windows-x64}"
STAGE="$ROOT/build/windows/NYC Ride"
ZIP="$ROOT/dist/$NAME.zip"

rm -rf "$ROOT/build/windows"; mkdir -p "$STAGE" "$ROOT/dist"
"$GODOT" --headless --path "$ROOT/game" --import >"$ROOT/build/import.log" 2>&1
# Baking shaders needs a real rendering device, so export under a virtual display.
xvfb-run -a -s "-screen 0 1280x720x24" "$GODOT" --path "$ROOT/game" --export-release Windows "$STAGE/NYC Ride.exe" >"$ROOT/build/export.log" 2>&1 \
  || { tail -30 "$ROOT/build/export.log"; exit 1; }
if grep -E "SCRIPT ERROR|Parse Error|Failed to load" "$ROOT/build/import.log" "$ROOT/build/export.log"; then echo "export reported errors"; exit 1; fi
[[ -f "$STAGE/NYC Ride.exe" && -f "$STAGE/NYC Ride.pck" ]] || { echo "export produced no exe/pck"; exit 1; }
cp "$ROOT/tools/build/dist_files/"* "$STAGE/" 2>/dev/null || true
rm -f "$ZIP"; (cd "$ROOT/build/windows" && zip -qr -X "$ZIP" "NYC Ride")
ls -lh "$ZIP"
if [[ $SMOKE == 1 ]]; then
  "$ROOT/tools/build/smoke_wine.sh" "$ZIP"
fi
