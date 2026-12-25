# Core status

Owns `game/core`, `game/ui`, `tools/build`, project settings, merging into **main**.

## Works
- Project opens in Godot 4.8. Bicycle physics, wheel contact, test course: 63 of 63 ride checks pass.
- Windows export, ZIP and a Wine smoke test (`tools/build/`).
- Simplified Chinese fonts in `game/ui/fonts` (Noto Sans SC, OFL; rebuild with `tools/build/make_font.sh`).

## Half done
- `game/core/main.tscn` is still a blank test scene. There is no bike model, rider, camera, sound, HUD or menu yet.

## Exact next step
Bike and rider visuals with IK (names in `docs/bike-rig.md`), then cameras, audio, settings and menus.

## Commands
```
godot --headless --path game --import
godot --headless --fixed-fps 60 --path game res://core/tests/ride_tests.tscn    # exits 1 on failure
tools/build/build_windows.sh                                                     # ZIP in dist/, then Wine smoke test
```

## Must not change
- The ranges in `game/core/tests/ride_tests.gd`. They define how the riding feels.

## Traps
- Use Wine 11. Ubuntu's Wine 9 crashes on the exe.
- Under Wine the software Vulkan driver crashes with the Mobile renderer unless limited to SSE4.1. `smoke_wine.sh` sets `GALLIUM_OVERRIDE_CPU_CAPS` for that. It is a test-machine workaround, not part of the game.
- `move_and_collide` needs `recovery_as_collision=true` for the small motion per step, or the bike creeps into walls.
- Sound output under Wine has not worked yet.
- Exporting needs a virtual display, because baking shaders needs a rendering device.
