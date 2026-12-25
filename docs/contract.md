# NYC Ride: shared technical contract

For everyone building the game. Full requirements: `docs/brief.md` (the owner's own words, Chinese). If this file and the brief disagree, the brief wins: fix this file. This file governs interfaces between areas, so change it in the same commit as the code that needs the change, and update every caller.

## Priorities
The brief's section 16 order: runs on double click, riding feel, stable performance, believable streets, both cameras, sound, living city, navigation, missions, bigger map. A smaller polished area beats a larger rough one.

## Target
Windows 10/11 x64, i5-1135G7, GeForce MX450 2 GB VRAM, 16 GB RAM. 720p 45 to 60 FPS, 1080p 30 FPS. The game is developed on machines without that hardware. Report counts (draw calls, triangles, texture memory) and say plainly what was not measured. Never present software-renderer FPS as target FPS.

Working budgets per frame at Medium: at most 1,500 draw calls, 1.2 M triangles, 1.2 GB total VRAM (textures at most 700 MB). Final ZIP goal: under 1 GB.

## Engine
- Godot 4.8 stable, standard (not .NET) build, GDScript. Same version everywhere.
- Renderer: Mobile on Vulkan (rules under Decisions). No SDFGI, VoxelGI, ray tracing or screen-space reflections as a requirement.
- Textures: VRAM compressed (BC/S3TC) with mipmaps, 2K maximum near the camera, 1K or less otherwise, atlases or texture arrays where they cut draw calls.

## Coordinates
- 1 unit = 1 metre. Y up. +X = true east, -Z = true north. Not rotated to the Manhattan grid.
- Projection: UTM zone 18N (EPSG:32618) minus the origin. Origin: Columbus Circle monument, lat 40.76807, lon -73.98193.
- Height: metres above sea level (NAVD88 or closest available), y = 0 at sea level.

## Map area
Version one: one continuous area from W/E 33rd St to about 75th St, and from the Hudson River Greenway to about Park Avenue. It includes the Empire State Building, Bryant Park, Times Square, Broadway, Fifth Avenue, Columbus Circle, the greenway and the southern part of Central Park with its 72nd St loop. Finish one hero route first: greenway, 59th St area, Columbus Circle, Central Park loop, Fifth Avenue, Bryant Park, Times Square. Extending to 110th St is a later step.

## Project layout
    game/                 Godot project (res://)
      core/               project, bike, rider, cameras, input, settings, save, audio engine
      ui/                 menus, HUD, map screen
      world/              streaming, terrain, roads, buildings, landmarks
      world/data/         generated chunks, road graph
      assets/             third-party and processed models, textures, audio
      city/               traffic, pedestrians, signals, time, weather
      gameplay/           navigation, missions, progress
    tools/map/            repeatable geodata pipeline
    tools/assets/         repeatable asset fetch and Blender processing
    tools/build/          export, package, smoke test
    docs/

Areas: `core` (game/core, ui, city, gameplay, tools/build), `world` (game/world, tools/map), `assets` (game/assets, tools/assets). When several people or AIs work in parallel, each takes one area and stays in its folders. A single AI may work in any area, one area per task.

## World interface
- Chunks are 256 m squares, index `cx = floor(x/256)`, `cz = floor(z/256)`. Loaded asynchronously, with no visible hitch.
- Autoload `World`: `set_focus(node: Node3D)`, `is_ready_at(pos: Vector3) -> bool`, `ground_height(pos: Vector3) -> float`, `surface_at(pos: Vector3) -> StringName`, `nearest_road_point(pos: Vector3) -> Dictionary` (position, heading, edge_id), `landmarks() -> Array`, signal `chunk_loaded(coord)`.
- Surfaces: `asphalt`, `bike_lane`, `concrete`, `sidewalk`, `cobble`, `park_path`, `grass`, `dirt`, `metal`, `water`.
- Collision layers: 1 ground, 2 buildings and solid props, 3 vehicles, 4 pedestrians, 5 player, 6 light props that must never stop the bike.
- Kerbs must be rideable: chamfered collision, no seams, no invisible walls. The map edge has a visible, plausible barrier.
- Road graph in `world/data/`, compact binary with a documented loader. Nodes: position, signal flag. Edges: nodes, polyline, width, lane count, one-way direction, bike facility type, surface, class, street name, length. Lane centrelines and crosswalks are included so traffic and pedestrians can use them.

- Global shader parameters: floats 0 to 1 `nyc_night`, `nyc_wetness`, `nyc_snow`; optional `sampler2D` `nyc_lightmap` (baked light/AO map, RGB night glow + A sky AO, with safe default fallback in `World`). `World` registers them if absent; time and weather code drives them.

## Asset interface
- Ids, sizes and triangle targets the map needs: `docs/world-asset-list.md`.
- `game/assets/manifest.json`: one entry per asset with id, path, type, size in metres, triangle count per LOD, source URL, author, licence.
- Models: glTF binary, metres, -Z forward, origin on the ground at the centre, LODs where useful.
- Licences: CC0 preferred; CC BY allowed with credit. No non-commercial, no-derivatives, editorial, ripped, or unclear-licence material. ODbL map data is fine with attribution. Every asset is in the manifest before use.
- No trademarked logos on shopfronts; invent the brands.

## Branches and pushing
- Repository: https://github.com/jiff42/nyc-ride (public). `main` always runs. Newer work may sit on `core`, `world` or `assets`; `AGENTS.md` explains how to find it.
- Work can stop without warning. Commit and push after every working step, about every 20 to 30 minutes at most. Unfinished work goes on a branch, labelled WIP, never on `main`.
- Each area keeps `docs/status/<area>.md` current in the same push as the work: what works, what is half done, the exact next step, commands, locked values, traps.
- Merge into `main` only when the checks in `docs/checks.md` pass.
- Never force-push or rewrite pushed history.
- Everything is public, including history: no secrets, machine paths or private notes. No file over 50 MB; no Git LFS. Keep raw downloads, caches and builds out of git. Commit generated data only if the game needs it at run time, and only at milestones.
- Game ZIPs go on the Releases page, not in git.

## Verification
- Run the game, take screenshots, and look at them. A clean compile is not proof.
- Keep honest lists of what is unfinished.

## Decisions
**Renderer: Mobile, on Vulkan** (falls back to Direct3D 12, then OpenGL). Chosen for the MX450's limited memory bandwidth and VRAM; speed on that GPU is unmeasured.
- Not available: screen-space reflections, SSAO, SSIL, volumetric fog, TAA, FSR2. Wet roads use low roughness, reflection probes and sky reflection. Depth and height fog and glow are fine.
- Plan for at most 8 omni and 8 spot lights per mesh. Split ground meshes to chunk size or smaller. Street lamps are baked or shader-made light pools plus emissive heads, with real lights only near the player.
- Keep bright and emissive values modest; the HDR range is smaller than in Forward+.
- Leaves and fences use alpha scissor or alpha hash, not blending.
- Shaders must also compile in the Compatibility renderer; losing effects there is acceptable.
- Texture streaming is off until it has been tested on this project.

**Occlusion culling** is on.

**Rider and bike rig:** names, sizes, budgets and sound list are in `docs/bike-rig.md`.

**Wine for tests:** use Wine 11; Ubuntu's Wine 9 crashes on the exe.
