# Assets: status

People, vehicles, street props, materials and sound. Folders: `tools/assets` (scripts) and `game/assets` (results). Branch: `assets`.
Rules: `docs/contract.md`, `docs/bike-rig.md`, `docs/world-asset-list.md`, `tools/assets/README.md`.

## Done
- Manifest & check tooling (`tools/assets/build_manifest.py`, `render_glb.py`, `contact_sheet.py`, `glb_info.py`, `check_godot.sh`).
- **T1-A1 — Player rider (`rider_default.glb`, `_lod1.glb`, `_lod2.glb`)**:
  - Built repeatably via `tools/assets/riders/build_rider.py` (Blender 4.5.18 + MPFB 2.0.18).
  - Verified assets: MakeHuman System Assets (`CC0`: base, `young_caucasian_male` skin, `eyebrow001`, `high-poly` eyes, `short02` hair, `male_casualsuit05`), `shoes02_ccby` (`CC BY 3.0` by `punkduck`: `punkduck_cycling_shoes`), procedural matte-slate urban helmet (`CC0`, NYC Ride).
  - 52 bones matching `docs/bike-rig.md` Godot Humanoid + fingers; `Head` and `Body` split; 4 materials (`Skin`, `Clothes`, `Shoes`, `Headgear`).
  - Triangles: **23,500 / 7,199 / 2,132** (budget ≤ 25k / 8k / 2.5k). Size: 1.1 MB / 408 KB / 161 KB. Height: `1.814 m` (with helmet).
  - Visually inspected Cycles renders (rest pose + 100° hip / 120° knee crouch) and Godot in-game close-ups (`01b_side_closeup.png`, `03b_ride_closeup.png`).
  - Trap fixed: `HumanService.create_human(..., feet_on_ground=False)` is required so MPFB base mesh and `game_engine` rig share the hip origin; **AND** `RigService.refit_existing_armature(armature, basemesh)` must be called **after** `shape_key_remove(all=True, apply_mix=True)` because MPFB initially fits the rig to the un-deformed Basis (~1.695 m) before height macro shape keys are baked (fixing a +18% / ~13.5 cm mesh-to-bone offset).
- **T1-A2 — City bike (`bike_city.glb`, `_lod1.glb`, `_lod2.glb`)**:
  - Optimized `tools/assets/bikes/bicycle.py` (wheel tessellation, SDF targets, LOD2 box pedal, half-res atlas on LOD1/LOD2).
  - Triangles: **23,674 / 6,036 / 1,870** (budget ≤ 25k / 8k / 2k). 5 materials (`Paint`, `Parts`, `PartsCut`, `Chain`, `ComputerScreen`). Size: 2.2 MB / 727 KB / 575 KB.
  - Visually inspected Cycles renders (3/4, side, cockpit) and Godot in-game close-ups.
- Verification:
  - `build_manifest.py`: **6 assets, 5.3 MB, 0 errors** (updated to strictly recognize Godot-extracted sibling textures `<covered_glb_stem>_*.{png,jpg,jpeg,webp}` when `<covered_glb_stem>.glb.import` exists).
  - `check_godot.sh`: **`loaded { "glb": 6, "jpg": 9, "png": 9 } bad 0`**.

## Order of next work (Stage 2+)
1. First map items: `asphalt_worn`, `concrete_walk`, `grass_lawn`, `brick_red`, `limestone_smooth`, `tree_plane`, `tree_elm`, `lamp_cobra`, `lamp_park`, `hydrant`, `bench_park`, parked cars (separate wheels and light materials at LOD0).
2. Bicycle sounds (`game/assets/audio/bike/`).
3. Remaining street and facade materials (1024 px).
4. City, park, river and weather sounds.
5. Remaining trees, street furniture, vehicles, pedestrians, cyclists, extra bikes (`bike_comfort`, `bike_cargo`, `bike_road`).

## Note on MakeHuman packs
- Check individual `.obj` headers before adding any MakeHuman item: e.g. `cortu_cargo_pants` carries an older `AGPL3` header in its `.obj` and was excluded. Use verified `CC0` (`makehuman_system_assets`) or explicit `CC-BY` items only.
- Note: limb lengths measured on `rider_default` are leg `0.802 m`, arm `0.481 m`; if IK testing in `T1-INT` shows any reach tension at max pedal/grip extension, adjust `height`/`proportions` in `build_rider.py` and re-export.
