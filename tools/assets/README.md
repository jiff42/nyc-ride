# Asset pipeline

Repeatable scripts that fetch, build and convert everything in `game/assets`.

- `manifest.d/<group>.json`: hand-kept licence and source records, one file per group.
- `build_manifest.py`: checks every record, measures the files, and writes `game/assets/manifest.json` and `game/assets/CREDITS.md`.
- Original downloads go in `$NYC_ASSET_CACHE` (default `~/cache/nyc-ride`) and are never committed.

## Record format

A group file is a JSON list. Required keys: `id`, `path` (relative to `game/assets`; a folder is allowed for a material set), `type` (`model`, `material`, `texture`, `audio`), `sources`.
`sources` is a list of `{title, author, url, licence, licence_url, changes}`. Work made for this project uses `{"title": "...", "author": "NYC Ride", "licence": "CC0-1.0", "url": "tools/assets/<script>"}`.
Optional keys: `size_m`, `tris` (per LOD), `loop`, `lufs`, `notes`, `tags`.

Allowed licences: `CC0-1.0`, `CC-BY-3.0`, `CC-BY-4.0`, `PD` (public domain, with the reason in `notes`). The files are redistributed publicly as single files, so "free for use in games" licences are not enough.
