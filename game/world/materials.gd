extends RefCounted
## Shared materials, one per baked surface name.

static func build() -> Dictionary:
	var g := _sh("ground")
	g.set_shader_parameter("tex_a", load("res://world/textures/ground_albedo.res"))
	g.set_shader_parameter("tex_n", load("res://world/textures/ground_normal.res"))
	var k := _sh("marks")
	k.render_priority = 1
	return {"ground": g, "marks": k, "water": _sh("water")}

static func _sh(n: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://world/shaders/%s.gdshader" % n)
	return m
