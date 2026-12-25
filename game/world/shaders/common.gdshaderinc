// Shared helpers. World is lit at night by a map-wide light texture (rgb = street light, a = sky visibility).
global uniform float nyc_night;
global uniform float nyc_wetness;
global uniform float nyc_snow;
global uniform sampler2D nyc_lightmap : source_color, repeat_disable, filter_linear_mipmap, hint_default_white;
const vec2 LM_ORIGIN = vec2(-2600.0, -2500.0);
const vec2 LM_SIZE = vec2(5000.0, 5500.0);
const mat2 GRID = mat2(vec2(0.8746, 0.4848), vec2(-0.4848, 0.8746)); // Manhattan grid, 29 degrees

float hash12(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}
vec2 hash22(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yzx + 33.33);
	return fract((q.xx + q.yz) * q.zy);
}
float vnoise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), f.x), mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), f.x), f.y);
}
vec4 lightmap(vec3 w) {
	return textureLod(nyc_lightmap, (w.xz - LM_ORIGIN) / LM_SIZE, 0.0);
}
// anti-aliased line: 1 inside |d| < hw
float aaline(float d, float hw) {
	float fw = max(fwidth(d), 1e-4);
	float cov = min(1.0, 2.0 * hw / fw);
	return clamp((hw - abs(d)) / fw + 0.5, 0.0, 1.0) * mix(1.0, cov, step(hw * 2.0, fw));
}
