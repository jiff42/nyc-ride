# World status

WIP. Everything under `tools/map` (pipeline) and `game/world` (runtime) belongs to this part.

- Works: raw data fetch, terrain and surface layers, watertight ground mesher, road graph and road paint, texture arrays, ground/marks/water shaders, sign and billboard atlases.
- Half done: `tools/map/buildings.py` and `game/world/shaders/facade.gdshader`. They have never rendered, and `chunks.py` hangs or is far too slow once buildings are included.
- Next step: profile `Buildings.__init__` and `Buildings.add`, then render Columbus Circle.
