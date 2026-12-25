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

## Exact next step
- **T2-W2**: Implement `game/world/chunk_props.gd` (`MultiMeshInstance3D` per-chunk street furniture & tree instancer) once `T2-A1` props land on `assets`.
