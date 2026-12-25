# Assets: status

People, vehicles, street props, materials and sound. Folders: `tools/assets` (scripts) and `game/assets` (results). Branch: `assets`.
Rules: `docs/contract.md`, `docs/bike-rig.md`, `docs/world-asset-list.md`, `tools/assets/README.md`.

## Done
- Manifest tooling: `tools/assets/build_manifest.py` checks licences and files, writes `game/assets/manifest.json` and `CREDITS.md`.
- Preview and check scripts: `render_glb.py` (Blender renders), `contact_sheet.py`, `glb_info.py` (nodes, triangles, materials), `check_godot.sh` (imports `game/assets` into a throwaway Godot project and loads everything).

No finished model, material or sound is in `game/assets` yet.

## Half done
- **City bike** (`tools/assets/bikes/bicycle.py`, `atlas.py`, modelling library in `lib/`). WIP. Builds in about 30 s with the node names of `docs/bike-rig.md`, and frame, wheels, crank, chain and cables. Triangles are 30,694 / 8,510 / 2,980 against a budget of 25k / 8k / 2k. Its look has not been approved, and no GLB is committed.
  Generated on demand into `game/assets/models/bikes/`. Do not commit those files until they meet the budget and have been looked at.

## Order of work
1. Player rider. **This is the next step**: generate an adult with MPFB, fit clothes and helmet, rename the bones to the names in `docs/bike-rig.md`, split `Head` from `Body`, make three LODs, test knees at 120 degrees and hips at 100 degrees.
2. City bike: finish as above.
3. First map items: `asphalt_worn`, `concrete_walk`, `grass_lawn`, `brick_red`, `limestone_smooth`, `tree_plane`, `tree_elm`, `lamp_cobra`, `lamp_park`, `hydrant`, `bench_park`, parked cars (separate wheels and light materials at LOD0).
4. Bicycle sounds.
5. Remaining street and facade materials (1024 px).
6. City, park, river and weather sounds.
7. Remaining trees, street furniture and vehicles.
8. Pedestrians and other cyclists (walk, idle, wait, talk), two or more extra bike types.

## Set up
- Blender 4.5 LTS (4.5.18 used) from download.blender.org, Godot 4.8 stable, ffmpeg, Python 3.12.
- `pip install scikit-image fast-simplification shapely mapbox-earcut pillow scipy numpy`
- Original downloads go in `$NYC_ASSET_CACHE` (default `~/cache/nyc-ride`), never in git.
- Preview light: `https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/1k/wide_street_01_1k.hdr`, saved as `ph/street.hdr` in the cache.
- MPFB 2 (MakeHuman for Blender) 2.0.18 from extensions.blender.org: `blender -b --command extension install-file -r user_default -e mpfb.zip`.

## Commands
```
cd tools/assets
python3 -m bikes.atlas && python3 -m bikes.bicycle bike_city   # build the bike
python3 glb_info.py ../../game/assets/models/bikes/bike_city.glb
blender -b -P render_glb.py -- OUT_DIR --az 35 --el 12 FILE.glb # preview
python3 build_manifest.py                                       # licences, manifest, credits
GODOT=/path/to/godot sh check_godot.sh                          # import test
```
Still to write: one headless command that also checks sizes, triangle budgets, loop points and loudness.

## Sources
| Source | Use | Licence | State |
|---|---|---|---|
| MakeHuman asset packs, `https://files.makehumancommunity.org/asset_packs/<pack>/<pack>_cc0.zip` or `_ccby.zip` | people, skin, hair, clothes; `shoes02_ccby` has cycling shoes, `poses02_cc0` has a cyclist pose | CC0 or CC BY, named per pack and per item | usable; credit each CC BY item by its own author |
| Poly Haven (`api.polyhaven.com`), ambientCG (`ambientcg.com/api/v2`) | materials, some props | CC0 | reachable |
| Generic vehicles by Daniel Zhabotinsky (listed in the Objaverse index as CC BY) | cars, trucks | CC BY 4.0 | promising consistent set; confirm each model's licence before use |

## Rejected, and why
- MakeHuman's secondary mirror `files2.makehumancommunity.org`: about 10 KB/s. The primary site is fast.
- Reading Sketchfab's API from scripts: the site refuses automated requests from some clients. Do not switch client to get past it. Use another source, or have a person open the page.
- "Generic Town Bus" in the Objaverse index: old-fashioned shape and lettering, not a New York bus.
- Two vehicle entries in the index whose source pages no longer exist: licence cannot be confirmed.

## Traps
- glTF -Z forward becomes +Y forward inside Blender.
- The repository is public and permanent. Commit a binary only when it is good enough to use.
- `build_manifest.py` fails on any file in `game/assets` without a record, so keep experiments elsewhere.
- Nobody has heard any sound here. Check by measurement and say so.
