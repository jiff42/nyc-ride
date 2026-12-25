class_name Surfaces
## Riding properties of the surface names used across the game.
## rolling: rolling resistance coefficient. grip: dry friction coefficient.
## rough: height noise in metres. grain: noise length in metres.

const TABLE := {
	&"asphalt": {rolling = 0.006, grip = 0.85, rough = 0.0010, grain = 0.35, sound = &"asphalt"},
	&"bike_lane": {rolling = 0.0055, grip = 0.85, rough = 0.0006, grain = 0.45, sound = &"asphalt"},
	&"concrete": {rolling = 0.007, grip = 0.82, rough = 0.0013, grain = 0.5, sound = &"concrete"},
	&"sidewalk": {rolling = 0.008, grip = 0.80, rough = 0.0015, grain = 0.6, sound = &"concrete"},
	&"cobble": {rolling = 0.017, grip = 0.70, rough = 0.0060, grain = 0.13, sound = &"cobble"},
	&"park_path": {rolling = 0.010, grip = 0.72, rough = 0.0018, grain = 0.3, sound = &"gravel"},
	&"grass": {rolling = 0.040, grip = 0.52, rough = 0.0060, grain = 0.45, sound = &"grass"},
	&"dirt": {rolling = 0.024, grip = 0.58, rough = 0.0045, grain = 0.4, sound = &"gravel"},
	&"metal": {rolling = 0.006, grip = 0.62, rough = 0.0022, grain = 0.09, sound = &"concrete"},
	&"water": {rolling = 0.090, grip = 0.45, rough = 0.0020, grain = 0.8, sound = &"wet"},
}


static func props(surface: StringName) -> Dictionary:
	return TABLE.get(surface, TABLE[&"asphalt"])
