shader_type spatial;
// Road paint and surface detail draped exactly on the road triangles.
render_mode blend_mix, depth_draw_never, cull_back, shadows_disabled;
#include "common.gdshaderinc"

varying vec3 wp;
varying flat vec4 par; // half width, half length, seed, kind
varying flat int kind;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	kind = int(COLOR.a * 255.0 + 0.5);
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	POSITION.z += 0.0006 * POSITION.w * 0.05 + 0.00002; // reversed z: nudge towards the camera
}

void fragment() {
	vec2 q = UV;
	float hw = UV2.x, hl = UV2.y;
	vec2 g = GRID * wp.xz;
	vec3 c = COLOR.rgb;
	float a = 1.0, rough = 0.6;
	float grit = vnoise(g * 9.0) * 0.6 + vnoise(g * 27.0) * 0.4;
	float big = vnoise(g * 0.35);
	if (kind == 0 || kind == 1) {
		if (kind == 0) {
			float fw = max(fwidth(q.x), 1e-4);
			a = clamp((hw - abs(q.x)) / fw + 0.5, 0.0, 1.0) * min(1.0, 2.0 * hw / fw + 0.15);
		}
		float wear = smoothstep(0.20, 0.52, grit + 0.42 - 0.34 * big);
		a *= mix(0.45, 0.96, wear);
		c *= 0.80 + 0.2 * grit;
	} else if (kind == 2) {
		// tyre tracks polished lighter, oil line darker in the lane centre
		float x = abs(q.x);
		float tr = exp(-pow((x - 0.82) / 0.30, 2.0));
		float oil = exp(-pow(x / 0.42, 2.0));
		c = mix(vec3(0.03), vec3(0.30), step(oil * 0.8, tr));
		a = max(tr * 0.10, oil * 0.16) * (0.5 + big);
	} else if (kind == 3) {
		vec2 e = vec2(hw, hl) - abs(q);
		float r = min(e.x, e.y) - 0.05 * grit;
		a = smoothstep(0.0, 0.03, r) * 0.80;
		float s = fract(UV2.y * 7.31 + hw * 3.1);
		c = mix(vec3(0.045), vec3(0.13, 0.13, 0.128), s) * (0.8 + 0.4 * grit);
		c = mix(c, vec3(0.015), smoothstep(0.05, 0.02, r) * 0.7);
		rough = 0.85;
	} else if (kind == 4) {
		float r = length(q);
		a = 1.0 - smoothstep(hw - 0.005, hw + 0.01, r);
		vec2 k = abs(fract(q * 14.0) - 0.5);
		float knob = smoothstep(0.30, 0.22, max(k.x, k.y)) * step(r, hw * 0.80);
		float ring = smoothstep(0.012, 0.0, abs(r - hw * 0.86));
		c = vec3(0.105, 0.10, 0.095) * (0.75 + 0.55 * knob) * (1.0 - 0.6 * ring);
		c = mix(c, vec3(0.012), smoothstep(hw - 0.035, hw - 0.015, r) * 0.8);
		rough = 0.45;
	} else if (kind == 5) {
		vec2 k = fract(vec2(q.x * 7.0, q.y * 15.0)) - 0.5;
		float hole = step(abs(k.x), 0.36) * step(abs(k.y), 0.30);
		c = mix(vec3(0.13, 0.125, 0.12), vec3(0.006), hole);
		rough = 0.5;
	} else if (kind == 6) {
		float w = (vnoise(vec2(q.y * 1.3, hl * 91.0)) - 0.5) * 0.5 + (vnoise(vec2(q.y * 5.0, hl * 17.0)) - 0.5) * 0.12;
		float d = abs(q.x - w * smoothstep(hl, 0.0, abs(q.y)));
		float fw = fwidth(q.x);
		a = (1.0 - smoothstep(0.018, 0.026 + fw, d)) * 0.75 * smoothstep(hl, hl - 0.4, abs(q.y)) * min(1.0, 0.04 / fw);
		c = vec3(0.02);
	} else {
		a = 0.0;
	}
	float wet = nyc_wetness;
	c *= mix(1.0, 0.65, wet);
	a *= 1.0 - nyc_snow * 0.75;
	vec4 lm = lightmap(wp);
	ALBEDO = c;
	ALPHA = a;
	ROUGHNESS = mix(rough, 0.18, wet);
	SPECULAR = 0.4;
	AO = mix(0.35, 1.0, lm.a);
	EMISSION = c * lm.rgb * nyc_night * 1.5;
}
