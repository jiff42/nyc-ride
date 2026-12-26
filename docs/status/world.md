# World status

Everything under `tools/map` (pipeline) and `game/world` (runtime) belongs to this area. Branch: `world`.

## Done
- **T1-W1 & T1-W2**: Fixed `tools/map/buildings.py` & `chunks.py` bottlenecks/crashes (`buildings.pkl` cache built in `17.88s`, worker load `1.42s`), baked Columbus Circle 3×3 + 4 S3TC texture arrays (`facade_albedo.res` 20 MB, `facade_normal.res` 8.2 MB, `ground_albedo.res` 22 MB, `ground_normal.res` 10 MB), completed `.pck`-safe `World` autoload & `RoadGraph`.
- **T2-W1 (Hero Route 56 chunks baked & verified)**:
  - Baked **56 continuous chunks** (`36 MB` total, largest single chunk `1,018 KB` `< 50 MB`) covering the full Hero Route: Hudson River Greenway 59th → 59th St → Columbus Circle → Central Park South & 72nd Loop (with Central Park lake water meshes) → Fifth Ave / Rockefeller → Bryant Park → Times Square.
  - Expanded `World.LANDMARKS` in `game/world/world.gd` with 8 Hero Route landmarks.
  - Rendered and visually inspected landmark shots via `shot.gd` (0 shader/runtime errors, software renderer `llvmpipe`):
    - `times_sq`: `26` draws, `355,118` prims, `174 MB` VRAM
    - `bryant`: `30` draws, `408,103` prims, `175 MB` VRAM
    - `fifth_59`: `39` draws, `509,658` prims, `182 MB` VRAM
    - `cp_72`: `25` draws, `421,901` prims, `170 MB` VRAM
    - `greenway`: `9` draws, `119,041` prims, `170 MB` VRAM
    - `rockefeller` (`fifth_50`): `22–23` draws, `342k–392k` prims, `177–182 MB` VRAM

## Known visual polish items
- Ground-floor retail sign strip on some towers appears thin/busy at close range.
- East Columbus Circle carriageway has one small grey rectangular surface patch.
- Asphalt longitudinal wear contrast is slightly strong in bright sun.
- `rockefeller_plaza` landmark coordinate sits near a building block edge; snap to exact Fifth Ave `RoadGraph` carriageway point during `T2-W2` integration.

- **T2-W2 (`game/world/chunk_props.gd`, `MultiMeshInstance3D` instancing)**:
  - Samples `ChunkData.meshes["ground"]` triangle centroids + vertex material IDs (`0/1/12` road, `3/4/7` sidewalk, `5` park path, `6` grass) and validates exact ground snap & building clearance via Jolt raycasts (no chunk re-bake required).
  - Live loaded-zone counts verified at Columbus Circle: **703 instances** (`lamp_cobra` 157, `lamp_park` 103, `hydrant` 61, `bench_park` 71, `tree_plane` 134, `tree_elm` 177) adding only ~16 draw calls.
  - Landmark verification shots inspected via `view_file` (0 errors, alpha-scissor foliage casting crisp dappled shadows): Columbus Circle `64` draws / `650k` prims / `216.3 MB`; Central Park `44` / `311k` / `212.7 MB`; Times Square `29` / `212k` / `214.5 MB`; Bryant Park `43` / `241k` / `215.5 MB`; Greenway `24` / `122k` / `210.6 MB`.

- **v0.4-alpha1 Visual Overhaul (`develop/v0.4-visual-overhaul`)**:
  - Overhauled `marks.gdshader` (removed bright grey lane strips, softened repair patches), `ground.gdshader` (neutral warm charcoal asphalt, cracks, crisp wet puddles), and `facade.gdshader` (3D interior-mapped windows, projecting sills/lintels, blinds, Fresnel sky reflection, recessed retail glass without daytime blow-out, crisp sign band).
  - Regenerated clean 2048×2048 fictional NYC sign atlas via `tools/assets/textures/build_signs.py` (`signs.png.import`: `fix_alpha_border=false`, `mipmaps/generate=true`).
  - Upgraded `build_props.py` (512×512 serrated backlit leaf cards + 8 new NYC props LOD0/LOD1: `signal_mast`, `trash_basket`, `bus_shelter`, `subway_entrance`, `awning_store`, `bike_rack`, `muni_meter`, `cafe_table`).
  - Upgraded `chunk_props.gd` with `+Z` front orientation fix (`atan2(dir.x, dir.z)`), `RoadGraph` signalized intersection masts, layer-2 wall-anchored awnings & cafe tables, and backlit tree foliage.
  - Switched `sky_weather.gd` to `TONE_MAPPER_ACES` with subtle contrast/saturation, tuned shadows, and added player-following `ReflectionProbe` (`UPDATE_ONCE`).
  - Software Vulkan (`llvmpipe`) 7-shot verification: `223–385` draws, `434k–767k` prims, `725–767 MB` VRAM. Note: `capture_10shots.gd` printed `Forward+` even with `renderer/rendering_method="mobile"`.

- **v0.4 Final Vertical Slice Polish (`develop/v0.4-visual-overhaul`)**:
  - `facade.gdshader` skips grime/streak weathering on `is_sign_band`; `signs.png.import` sets `detect_3d/compress_to=0`.
  - `traffic_manager.gd` & `pedestrian_manager.gd` filter lanes/walk edges via `World.has_chunk_at(mid)` so zero vehicles or pedestrians cross map-boundary barricades (`10_map_boundary.png` verified).
  - `sky_weather.gd` lowered `ReflectionProbe.intensity` from `0.85` to `0.45`, eliminating green canopy tint on shadowed buses/asphalt (`09_traffic_pedestrians_dense.png` verified).
  - Final 10-shot suite (`v0.4_final`, software Vulkan `llvmpipe`): `298–1,220` draws, `456k–851k` prims, `747–768 MB` VRAM; `0` script/import errors.

## Exact next step
- Await owner visual approval on `develop/v0.4-visual-overhaul`. Future polish: reduce cream sign filtering grain (`03`), replace simplified AI cyclist torso with low-poly seated rider (`04`).
