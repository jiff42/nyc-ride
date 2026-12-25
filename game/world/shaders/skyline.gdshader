shader_type spatial;
// Distant towers outside the play area: simple mass, lit windows at night, haze by day.
render_mode cull_back, fog_disabled, shadows_disabled;
#include "common.gdshaderinc"
varying vec3 wp;
varying vec3 wn;
varying vec4 cust;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = NORMAL;
	cust = CUSTOM0;
}
void fragment() {
	vec3 n = normalize(wn);
	vec3 c = vec3(0.30, 0.31, 0.34) * (0.75 + 0.5 * cust.z);
	float lit = 0.0;
	vec3 wc = vec3(1.0, 0.8, 0.5);
	if (abs(n.y) < 0.5) {
		vec2 cell = vec2(floor(UV.x / 3.0), floor(UV.y / 3.6));
		vec2 q = vec2(fract(UV.x / 3.0), fract(UV.y / 3.6));
		float win = step(0.25, q.x) * step(q.x, 0.75) * step(0.3, q.y) * step(q.y, 0.8);
		c *= 1.0 - 0.35 * win;
		lit = win * step(hash12(cell + cust.z * 91.0), 0.30);
		wc = mix(wc, vec3(0.8, 0.9, 1.0), step(0.8, hash12(cell + 3.0)));
	}
	ALBEDO = c;
	ROUGHNESS = 0.7;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	EMISSION = wc * lit * nyc_night * 0.8 + c * nyc_night * 0.02;
}
