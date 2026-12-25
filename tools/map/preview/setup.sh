#!/bin/sh
# Create a small Godot project next to the repository that shows only the world, for screenshots.
# usage: tools/map/preview/setup.sh [target dir, default <repo>/build/preview]
set -e
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$HERE/../../.." && pwd)
T=${1:-$ROOT/build/preview}; mkdir -p "$T"; T=$(cd "$T" && pwd)
cp "$HERE/project.godot" "$T/"; ln -sfn "$ROOT/game/world" "$T/world"; ln -sfn "$ROOT/game/assets" "$T/assets"; ln -sfn "$HERE/shot.gd" "$T/shot.gd"
godot --headless --path "$T" --import >/dev/null 2>&1 || true
echo "$T"
