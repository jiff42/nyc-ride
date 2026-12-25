shader_type spatial;
render_mode cull_back, specular_schlick_ggx;
#include "common.gdshaderinc"
varying vec3 wp;
varying float river;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	river = COLOR.r;
}
vec2 wave(vec2 p, float t) {
	float e = 0.12;
	float a = vnoise(p + t), b = vnoise(p + vec2(e, 0.0) + t), c = vnoise(p + vec2(0.0, e) + t);
	return vec2(b - a, c - a) / e;
}
void fragment() {
	vec2 g = wp.xz;
	float t = TIME;
	float d = length(wp - CAMERA_POSITION_WORLD);
	float s = mix(0.45, 1.0, river);
	vec2 n = wave(g * 0.22, t * 0.20) * 0.35 + wave(g * vec2(0.9, 0.7) + 31.0, -t * 0.55) * 0.22 * smoothstep(400.0, 40.0, d)
		+ wave(g * 2.7 + 7.0, t * 1.1) * 0.10 * smoothstep(90.0, 10.0, d);
	n *= s * 0.33;
	vec3 wn = normalize(vec3(-n.x, 1.0, -n.y));
	vec3 V = normalize(CAMERA_POSITION_WORLD - wp);
	float f = pow(1.0 - max(dot(wn, V), 0.0), 4.0);
	vec3 deep = mix(vec3(0.030, 0.045, 0.030), vec3(0.030, 0.045, 0.050), river);
	ALBEDO = mix(deep, deep * 1.8, f);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	ROUGHNESS = mix(0.06, 0.24, smoothstep(30.0, 600.0, d));
	SPECULAR = 0.55;
	METALLIC = 0.0;
}
