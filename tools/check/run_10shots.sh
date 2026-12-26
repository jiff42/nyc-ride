#!/bin/sh
# Run the 10 fixed-camera visual verification harness against any NYC Ride game/ directory.
# Usage: sh tools/check/run_10shots.sh <game_dir> <out_dir> [extra_capture_args...]
set -eu

if [ $# -lt 2 ]; then
	echo "Usage: $0 <game_dir> <out_dir> [extra_capture_args...]" >&2
	exit 2
fi

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GAME_DIR=$(cd "$1" && pwd)
mkdir -p "$2"
OUT_DIR=$(cd "$2" && pwd)
shift 2

GODOT=${GODOT:-$(command -v godot || true)}
if [ -z "$GODOT" ] || [ ! -x "$GODOT" ]; then
	echo "ERROR: godot binary not found on PATH (set GODOT=/path/to/godot)" >&2
	exit 1
fi

if ! command -v xvfb-run >/dev/null 2>&1; then
	echo "ERROR: xvfb-run not found on PATH" >&2
	exit 1
fi

if [ ! -f "$GAME_DIR/project.godot" ]; then
	echo "ERROR: $GAME_DIR/project.godot not found" >&2
	exit 1
fi

if [ ! -d "$GAME_DIR/.godot" ]; then
	echo "run_10shots: running initial Godot --import in $GAME_DIR"
	"$GODOT" --headless --path "$GAME_DIR" --import
fi

echo "run_10shots: capturing 1280x720 Mobile Vulkan shots -> $OUT_DIR"
xvfb-run -a -s "-screen 0 1280x720x24" \
	"$GODOT" --rendering-driver vulkan --rendering-method mobile --audio-driver Dummy --resolution 1280x720 \
	--path "$GAME_DIR" --script "$SCRIPT_DIR/capture_10shots.gd" \
	-- --out="$OUT_DIR" "$@"

if [ ! -s "$OUT_DIR/metrics.json" ]; then
	echo "ERROR: missing or empty $OUT_DIR/metrics.json" >&2
	exit 1
fi

# Verify all 10 PNGs unless a subset was requested via --only=...
SUBSET=0
for arg in "$@"; do
	case "$arg" in
		--only=*) SUBSET=1 ;;
	esac
done

if [ "$SUBSET" -eq 0 ]; then
	EXPECTED="
		01_columbus_circle_tp_day.png
		02_columbus_circle_fp_day.png
		03_commercial_street_closeup.png
		04_bike_rider_closeup.png
		05_central_park_morning.png
		06_city_street_dusk.png
		07_commercial_night.png
		08_rain_road.png
		09_traffic_pedestrians_dense.png
		10_map_boundary.png
	"
	MISSING=0
	for fn in $EXPECTED; do
		if [ ! -s "$OUT_DIR/$fn" ]; then
			echo "ERROR: missing or empty shot $OUT_DIR/$fn" >&2
			MISSING=$((MISSING + 1))
		fi
	done
	if [ "$MISSING" -gt 0 ]; then
		echo "ERROR: $MISSING expected shot(s) missing" >&2
		exit 1
	fi
	echo "run_10shots: OK — all 10 PNGs + metrics.json verified in $OUT_DIR"
else
	echo "run_10shots: OK — subset capture + metrics.json verified in $OUT_DIR"
fi
