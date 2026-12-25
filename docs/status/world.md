# World status

Everything under `tools/map` (pipeline) and `game/world` (runtime) belongs to this area. Branch: `world`.

## Done
- **T1-W1 (Pipeline & performance fix)**:
  - Updated `tools/map/fetch.py` Overpass mirrors (`overpass.kumi.systems`, `overpass.private.coffee`, `maps.mail.ru`) and fetched raw NYC Open Data, PLUTO, DEM, CityGML, and OSM datasets.
  - Fixed `tools/map/buildings.py` & `tools/map/chunks.py` bottlenecks and crashes (removed dead `road.buffer(14)`, fixed CityGML ring unpacking/hole grouping/`MultiPolygon` guards, unified `ring_group` format, CW Godot front faces, `is_gml` flag preserving inward courtyard/concave walls, tank normals, roof UVs, single-chunk bucketing, and `buildings.pkl` cache).
  - Profiling timings (2 workers, 4-core CPU): `buildings: built cache near=7087 (gml=6813) sky=492 in 17.88s`, worker cache load `1.42s`, 9 Columbus Circle chunks (`-1,-1`..`1,1`) built in `63.39s`.
  - Fixed `game/world/shaders/facade.gdshader` early `return;` compile error (Godot 4.8 Mobile) and switched to `cull_disabled` for watertight CityGML walls.
- **T1-W2 (Columbus Circle 3×3 baked & rendered)**:
  - Baked `game/world/data/chunks/c_{-1..1}_{-1..1}.res` (9 chunks, 6.3 MB total, largest 877 KB) and 4 S3TC texture arrays in `game/world/textures/` (`facade_albedo.res` 20 MB, `facade_normal.res` 8.2 MB, `ground_albedo.res` 22 MB, `ground_normal.res` 10 MB; all `< 50 MB`).
  - Added `game/world/road_graph.gd` (`roads.bin` loader) and completed `World` autoload interface (`set_focus`, `is_ready_at`, `is_settled`, `has_chunks`, `ground_height`, `surface_at`, `nearest_road_point`, `landmarks`, `chunk_loaded`). Fixed `.pck`-safe chunk scanning via `ResourceLoader.list_directory()` (removed `globalize_path` check) and removed editor-only `global_shader_parameter_get()` call.
  - Widened `shell` visibility range to `520 m` (`shellfar` `500–1800 m`) so the loaded 3×3 chunks do not clip early.
  - Rendered and visually inspected Columbus Circle day (`h=11`) and dusk (`h=18`) via `shot.gd` with **0 shader/runtime errors**:
    - Day: `cc_air` 38 draws / 643,435 prims / 179 MB VRAM; `cc_n` 25 / 515,278 / 179 MB; `cc_e` 40 / 625,177 / 179 MB; `cc_sw` 32 / 671,190 / 179 MB.
    - Dusk: `cc_air` 23 / 425,918 / 179 MB; `cc_n` 20 / 439,567 / 179 MB; `cc_e` 48 / 682,819 / 179 MB.
    - Software renderer (`llvmpipe`) only; real MX450 FPS unmeasured.

## Known visual polish items (deferred to Stage 2)
- Ground-floor retail sign strip on some glass towers appears thin/busy at close range.
- A grey rectangular surface patch appears on the east roundabout carriageway (`day2_cc_e.png`); inspect surface-layer priority when baking Hero Route.

## Exact next step
1. Integrate Columbus Circle 3×3 into `main` (`T1-INT`).
2. **T2-W1**: Bake Hero Route chunks (Greenway → 59th St → Columbus Circle → Central Park 72nd Loop → 5th Ave → Bryant Park → Times Square) and verify landmark screenshots.

## Commands
```bash
export NYC_CACHE=~/cache/nyc-ride/map NYC_BUILD=~/cache/nyc-ride/map_build
python tools/map/chunks.py --only="-1,-1 -1,0 -1,1 0,-1 0,0 0,1 1,-1 1,0 1,1" -j 2 --rebuild-buildings
sh tools/map/gd.sh build/preview "$PWD/tools/map/bake_chunks.gd" "$NYC_BUILD/raw" res://world/data/chunks
sh tools/map/gd.sh build/preview "$PWD/tools/map/preview/shot.gd" "$HOME/cache/nyc-ride/previews/world/day_" 11 cc_air:20,115,0,-24,65 cc_n:0,60,0,-4,1.65
```
