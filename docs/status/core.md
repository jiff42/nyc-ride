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

- **T3-C1 / `v0.3-weather-time` (`game/city/sky_weather.gd`, `game/core/weather.gd`, `game/core/main.gd`, `game/core/bike/bike_visual.gd`, `game/ui/hud.gd`, `game/ui/pause_menu.gd`)**:
  - `SkyWeather`: offline `America/New_York` DST clock, 5 time presets + manual hour slider, 6 weather presets (晴/多云/小雨/雾天/小雪/纽约实时天气), async Open-Meteo `HTTPRequest` (4 s timeout, `user://weather_cache.json`, silent offline fallback), refined `GPUParticles3D` rain (`0.008×0.55`, alpha `0.30`) and snow particles, readable urban night sky/ambient (`0.62`)/moonlight (`0.34`), and automatic bike headlight ON at dusk/night (`night > 0.45`) and OFF in daytime (`night < 0.25`).
  - `BikeVisual`: softened `LightRear` `OmniLight3D` (`energy=0.32`, `omni_range=1.6`, `attenuation=2.2`) to prevent bright red ground wash.
  - `RideHUD` & `PauseMenu`: compact top-left `时间 · 天气` pill (refreshed every 0.5 s); 940×610 pause card with scrollable left column adding **地点传送** (8 landmarks via `Main.teleport_to_landmark()`), **时间**, **手动时刻**, and **天气** (instant preview).
  - Verified: `ride_tests.tscn` `0 failed` (63/63), `build_manifest.py` `20 assets, 5.9 MB, 0 errors`, `check_godot.sh` `bad 0`, 5 Vulkan 1.4 Mobile screenshots inspected (`draws=56–74` / `164` pause, `prims=408k–661k`, `vram_mb=217.5–226.1 MB`).

- **v0.3.1 (`develop/v0.4-visual-overhaul` critical fixes)**:
  - `bicycle.py` + `bike_visual.gd`: `Kickstand` exported as independent stowed node (`23,674 / 6,096 / 1,870` tris); retracted while riding, smoothly deploys when parked (`holding && speed < 0.08`).
  - `rider_ik.gd` + `bike_camera.gd`: grip wrist offset tightened (`+z 0.046, -y 0.008`), FP eye shifted forward/up (`-z 0.12, +y 0.08, pitch -0.38`) clearing jacket collar.
  - `world.gd` + `bike.gd` + `main.gd`: strict `ChunkState` (`LOADED`/`LOADING`/`MISSING`/`FAILED`), `World.is_active()` guarding standalone `TestCourse`, velocity look-ahead preloading, safe `nearest_playable_road_point()` recovery, 14 km horizon ground skirt + 190-tower MultiMesh skyline ring, and inset `5.5 m` collision walls + visible NYC DOT orange-white barricades & cones along every missing chunk edge with Chinese HUD toast.
  - Verified: `ride_tests.tscn` 63/63 (`0 failed`), `build_manifest.py` 0 errors, `check_godot.sh` `bad 0`, `BOUNDARY_TEST PASS`, Shots `01/02/04/10` visually inspected.

- **v0.4-alpha2 (`develop/v0.4-visual-overhaul` living NYC traffic, parked cars, cyclists, pedestrians & signals)**:
  - `build_vehicles.py` & `build_pedestrians.py`: generated 5 CC0 vehicle GLBs (`veh_taxi`, `veh_sedan`, `veh_suv`, `veh_van`, `veh_bus`, `688–1,016` tris, windshield angles fixed) + articulated `ped_adult.glb` (`804` tris). `build_manifest.py` `42 assets, 7.2 MB, 0 errors`, `check_godot.sh models/traffic` `6 glb, bad 0`.
  - `RoadGraph` now loads full `lanes`, `crosswalks`, and `walk_graph` arrays from `roads.bin`.
  - Added `TrafficSignals` (42 s staggered NS/EW cycles), `TrafficManager` (shared emissive mats, 18 m spawn clear, taxis/sedans/SUVs/vans/buses, parked cars, cyclists, signal stop & player yielding), and `PedestrianManager` (up to 64 varied walkers/joggers, crosswalk red-light pause, limb gait, player sidestep).
  - Visually inspected Shots `01/03/05/07/09` (`0` script errors): Shot `01` `823` draws / `788k` prims / `747 MB`, Shot `09` `1,103` draws / `668k` prims / `756 MB` (`llvmpipe` Forward+).

- **v0.4-alpha3 (`develop/v0.4-visual-overhaul` 5-bus mixer, original BGM & spatial urban audio)**:
  - `tools/assets/audio/build_audio.py`: generated 10 CC0-1.0 audio files (`724 KB` total) in `game/assets/audio/city/` (`bgm_day_lofi`, `bgm_park_ambient`, `bgm_night_jazz`, `amb_city_bed`, `amb_park_birds`, `amb_rain_loop`, `sfx_crowd_murmur`, `sfx_car_pass`, `sfx_horn_1`, `sfx_horn_2`).
  - `settings.gd` creates & persists 5 `AudioServer` buses (`Master`, `BGM` + `bgm_enabled`, `Ambient`, `Bike`, `Traffic`); `pause_menu.gd` exposes live controls; `bike_audio.gd` routes cleanly without double attenuation; `city_audio.gd` crossfades BGM/ambient by zone/time/weather and plays 3D spatial car-pass/horn SFX.
  - Verified: `test_audio_m4.gd` `AUDIO_TEST PASS buses=5 loaded=10/10 day=day_lofi park=park_ambient night=night_jazz rain=night_jazz`; `ride_tests.tscn` `0 failed` (63/63). Real listening requires owner hardware.

- **v0.4 Final Vertical Slice Polish (`develop/v0.4-visual-overhaul`)**：
  - M5 收尾优化：`traffic_manager.gd` / `pedestrian_manager.gd` 按 `World.has_chunk_at(mid)` 过滤车道与步行边（杜绝车辆/行人穿过施工路障）；停放车辆、AI 骑行者与行人肢体关闭阴影投射大幅降低 Draw Calls；AI 骑行者改为完整 `bike_city_lod1.glb` 场景实例化；`sky_weather.gd` `ReflectionProbe.intensity` 下调至 `0.45` 消除树冠绿光反光染色；`facade.gdshader` 招牌带跳过污渍；`signs.png.import` 设置 `detect_3d/compress_to=0`。
  - **资产与测试全通**：`build_manifest.py` `52 assets, 8.0 MB, 0 errors`；`check_godot.sh` `loaded { "glb": 42, "jpg": 9, "png": 23, "ogg": 7, "wav": 3 } bad 0`；`ride_tests.tscn --fixed-fps 60` `RIDE TESTS: 0 failed`（63/63）。
  - **10 机位全量对比（软件 Vulkan `llvmpipe`，1280×720）**：`298–1,220` draws（预算 ≤1,500），`456k–851k` prims（预算 ≤1.2M），`747–768 MB` VRAM（预算 ≤1.2GB）；`04/08/09/10` 从最高 `1,805` draws 压降至 `340 / 557 / 740 / 298` draws。`v04_pause_menu.png` 验证 5 路音频滑块与音乐开关无裁切。
  - **Windows 测试包与 Wine 冒烟**：导出 `dist/NYC-Ride-v0.4-Test-Windows-x64.zip`（`151 MB`，`unzip -t` 通过，SHA-256 `f6bb7018f2aafc0d108b131ec5ab326485eba481a5a89ed2465ab6f67cd63865`；未覆盖 `dist/NYC-Ride-Windows-x64.zip` 或 `v0.3` Release）。Wine 11 中文路径离线 OpenGL3 冒烟 `SMOKE OK`（`audio_driver: WASAPI`, `964` draws, `794,331` prims, `435.9 MB` VRAM, `111,939` colours, 0 错误；但 OpenGL3 兼容模式路面偏白过曝，建议实机默认 Vulkan）。

## Half done
- Real-hardware checks unverified: i5-1135G7 + MX450 2GB FPS (720p/900p/1080p), native Windows Vulkan launch, real audio listening, 5-min manual ride test.
- Known honest polish items: far-left AI cyclist simplified capsule torso floats slightly above saddle (Shot 04 / Wine smoke); light speckle on bright cream storefront signs (Shot 03); `project.godot` version still `0.1.0`; procedural CC0 audio not yet replaced with studio recordings.

## Exact next step
Await owner's visual review of `v0.4` comparison report and Windows test build before merging `develop/v0.4-visual-overhaul` into `main` or updating the published GitHub Release.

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
