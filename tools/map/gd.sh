#!/bin/sh
# Run a Godot script with a real (software) renderer: resources baked in --headless lose GPU data.
# usage: gd.sh <project dir> <script> [args...]
P="$1"; S="$2"; shift 2
exec xvfb-run -a -s "-screen 0 1280x720x24" godot --path "$P" --audio-driver Dummy -s "$S" -- "$@"
