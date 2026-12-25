# Core status

Owns `game/core`, `game/ui`, `tools/build`, project settings, merging into **main**.

## Works
- Project opens in Godot 4.8. Bicycle physics, wheel contact, test course: 63 of 63 ride checks pass (`RIDE TESTS: 0 failed`).
- Windows export, ZIP and a Wine smoke test (`tools/build/`).
- Simplified Chinese fonts in `game/ui/fonts` (Noto Sans SC, OFL; rebuild with `tools/build/make_font.sh`).
- **T1-C1 (`game/core/bike/bike_visual.gd`, `game/core/bike/rider_ik.gd`)**:
  - `BikeVisual`: interpolates `Bike.render_transform()` and rolls by `render_lean()`, loads `res://assets/models/bikes/bike_city.glb` (+ optional `_lod1`/`_lod2`) gracefully when present (no grey-box fallback), drives `Steer`, `WheelFront`/`WheelRear`, `Crank`, level `PedalL`/`PedalR`, `BrakeLeverL`/`BrakeLeverR`, `BellLever`, `Chain` UV scroll, `ComputerScreen` SubViewport (256x204 Chinese UI), `LightFront` SpotLight3D + `LightRear` OmniLight3D & emissive toggle, and `Paint` recolouring.
  - `RiderIK`: loads `res://assets/models/riders/rider_default.glb` (+ optional `_lod1`/`_lod2`) gracefully when present, hides `Head` meshes to shadows-only in first person, solves analytical 2-bone IK in pure GDScript for legs (left foot plants on ground when stopped), arms (locked to `GripL`/`GripR` with finger curl), pelvis sag/sprint stand/sway, spine lean, and head turn look-in. Exposes `head_eye_transform()`.
- **T1-C2 (`game/core/camera/bike_camera.gd`)**:
  - Seamless `V` switch between first-person (eye anchor, bob, braking pitch, lean roll scaling, speed FOV boost) and third-person (critically damped follow, layer `1|2` occlusion raycast avoidance, mouse orbit with auto-recenter, wheel distance 2.2–6.5 m, `X` look-back) without altering bike state.
- **T1-C3 (`game/core/settings.gd`, `game/core/audio/bike_audio.gd`, `game/ui/hud.*`, `game/ui/pause_menu.*`)**:
  - `Settings`: persists FOV, camera shake/lean, quality preset (低/中/高), volumes, auto-shift, key hints, camera mode, and `Bindings` keybinds to `user://settings.cfg`.
  - `BikeAudio`: loads WAV/OGG from `res://assets/audio/bike/` when present and falls back to procedural `AudioStreamWAV` synthesis (freewheel ratchet at real wheel rate, chain hum, surface-mapped tyre loops + wet hiss, shift, dry rub/wet squeal brakes, bell, bump/impact, wind).
  - `RideHUD` (`hud.tscn`): translucent Chinese dark pills (speed, gear/auto, distance, camera mode, light badge, toggleable key hints, `H` hide, `F3` diagnostics).
  - `PauseMenu` (`pause_menu.tscn`): `Esc` menu with working resume, recover, camera toggle, auto-shift, key hints, quality preset, FOV/shake/lean sliders, audio sliders, live key rebinding + reset, and quit.
- Standalone test scene `game/core/tests/course_visual_demo.tscn` wires all Core systems on `TestCourse`.

- **T1-INT (Playable Columbus Circle `v0.1`)**:
  - `game/core/main.{tscn,gd}` replaces the placeholder box scene with real Columbus Circle (`World` autoload, east-side north-facing spawn, daylight `ProceduralSkyMaterial` + Filmic tonemap + 4-split shadows).
  - `game/core/dev/smoke.gd` waits for `World.is_settled()` (60 s safety timeout) before taking the smoke screenshot.
  - Visual polish completed from real gameplay screenshots: bottom-left horizontal key hints bar (`hud.gd`), toast raised above hints, instant camera snap on view toggle (`bike_camera.gd`), tuned riding lean & palm orientation + `Neck` FP eye fallback (`rider_ik.gd`). Measured `IK_CHECK sh_to_grip=0.482 hand_err=0.002 foot_r_err=0.09`.
  - Native Linux Vulkan 1.4 Mobile gameplay shots (7 PNGs inspected): `draws=39–63` (`157` with pause menu), `prims=426k–597k`, `vram_mb=213.4 MB`.
  - Windows export: `dist/NYC-Ride-Windows-x64.zip` (**120 MB**). Wine 11 offline Chinese-path smoke test passed under `--rendering-driver opengl3` (`GL_EXIT=0`, `draw_calls=130`, `primitives=589,447`, `video_mem_mb=164.8`, `screenshot.png` inspected). Wine 11 Vulkan (`llvmpipe` + `sse4.1`) exited `1` silently after loading chunks/shaders (no SEH crash, no shader error); needs real Windows Vulkan verification.

## Half done
- Optional Stage 2 polish: pull FP cockpit view slightly back/down so handlebar, hands, and computer screen frame cleanly at the bottom edge.
- Real-hardware checks unverified: i5-1135G7 + MX450 2GB FPS, Windows Vulkan launch, real Windows audio listening, 5-min manual ride test.

## Exact next step
Support Stage 2 (`T2-W1` Hero Route chunks, `T2-A1` street props + MultiMesh instancing, then Stage 3 day/night + Open-Meteo weather).

## Commands
```
godot --headless --path game --import
godot --headless --fixed-fps 60 --path game res://core/tests/ride_tests.tscn    # exits 1 on failure
godot --path game res://core/tests/course_visual_demo.tscn                       # play standalone demo
tools/build/build_windows.sh                                                     # ZIP in dist/, then Wine smoke test
```

## Must not change
- The ranges in `game/core/tests/ride_tests.gd`. They define how the riding feels.

## Traps
- Use Wine 11. Ubuntu's Wine 9 crashes on the exe.
- Under Wine the software Vulkan driver crashes with the Mobile renderer unless limited to SSE4.1. `smoke_wine.sh` sets `GALLIUM_OVERRIDE_CPU_CAPS` for that. It is a test-machine workaround, not part of the game.
- `move_and_collide` needs `recovery_as_collision=true` for the small motion per step, or the bike creeps into walls.
- Sound output under Wine has not worked yet; real MX450/Windows frame rate is unmeasured.
- Exporting needs a virtual display, because baking shaders needs a rendering device.
- Headless checks verified script compilation, 63/63 ride tests, demo 32+ ticks, settings persistence, conflict detection, and mock-rig IK math; real GLB deformation, HUD/menu visuals, and audio output remain to be visually/aurally verified once assets are integrated.
