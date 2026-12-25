#!/usr/bin/env bash
# Unpack a release ZIP into a path with spaces and Chinese characters, run the exe under Wine
# with an empty profile and no network, and check the screenshot it writes.
#   tools/build/smoke_wine.sh dist/NYC-Ride-Windows-x64.zip [extra game args]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ZIP="$(realpath "$1")"; shift
export WINEPREFIX="${WINEPREFIX:-$ROOT/.cache/wine}" WINEDEBUG="${WINEDEBUG:--all}" WINEDLLOVERRIDES="mscoree,mshtml=" LC_ALL=C.UTF-8
# Mesa's llvmpipe crashes in AVX code when Wine hosts it; this affects only the software test driver.
export GALLIUM_OVERRIDE_CPU_CAPS="${GALLIUM_OVERRIDE_CPU_CAPS:-sse4.1}"
if command -v pulseaudio >/dev/null && ! pactl info >/dev/null 2>&1; then
  pulseaudio --start --exit-idle-time=-1 --load="module-null-sink sink_name=virtual" >/dev/null 2>&1 || true
fi
RUN="$ROOT/build/smoke"; GAME="$RUN/我的 游戏"; OUT="$RUN/out"
rm -rf "$RUN"; mkdir -p "$GAME" "$OUT"
unzip -q "$ZIP" -d "$GAME"
[[ -d "$WINEPREFIX" ]] || { mkdir -p "$WINEPREFIX"; xvfb-run -a wineboot -i >/dev/null 2>&1; }
cd "$GAME/NYC Ride"
NET=(); unshare -Un --map-current-user true 2>/dev/null && [[ "${SMOKE_ONLINE:-0}" == 0 ]] && NET=(unshare -Un --map-current-user)
"${NET[@]}" timeout "${SMOKE_TIMEOUT:-300}" xvfb-run -a -s "-screen 0 1280x720x24" \
  wine "./NYC Ride.exe" --resolution "${SMOKE_RES:-1280x720}" "$@" -- --smoke-out="Z:$OUT" --smoke-frames="${SMOKE_FRAMES:-40}" \
  >"$RUN/run.log" 2>&1 || { echo "exe failed"; tail -30 "$RUN/run.log"; exit 1; }
cat "$OUT/report.json"; echo
grep -E "SCRIPT ERROR|USER ERROR|Failed loading" "$RUN/run.log" && { echo "runtime errors"; exit 1; }
COLOURS=$(identify -format %k "$OUT/screenshot.png")
[[ "$COLOURS" -gt 50 ]] || { echo "screenshot looks blank ($COLOURS colours)"; exit 1; }
echo "SMOKE OK: $OUT/screenshot.png ($COLOURS colours)"
