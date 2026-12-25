extends RefCounted
## Shared materials, one per baked surface name.

static func build() -> Dictionary:
	var g := _sh("ground")
	g.set_shader_parameter("tex_a", load("res://world/textures/ground_albedo.res"))
	g.set_shader_parameter("tex_n", load("res://world/textures/ground_normal.res"))
	var k := _sh("marks")
	k.render_priority = 1
	var f := _sh("facade")
	f.set_shader_parameter("tex_a", load("res://world/textures/facade_albedo.res"))
	f.set_shader_parameter("tex_n", load("res://world/textures/facade_normal.res"))
	f.set_shader_parameter("signs", load("res://world/textures/signs.png"))
	return {"ground": g, "marks": k, "water": _sh("water"), "shell": f, "shellfar": f, "skyline": _sh("skyline")}

static func _sh(n: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://world/shaders/%s.gdshader" % n)
	return m
