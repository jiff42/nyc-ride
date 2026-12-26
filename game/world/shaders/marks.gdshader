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
		float wear = smoothstep(0.22, 0.54, grit + 0.40 - 0.34 * big);
		a *= mix(0.42, 0.94, wear);
		c *= mix(vec3(0.84), vec3(0.96, 0.95, 0.92), grit);
	} else if (kind == 2) {
		// Subtle dark wheel-track sheen and centre oil line (no bright grey stripes).
		float x = abs(q.x);
		float tr = exp(-pow((x - 0.82) / 0.32, 2.0));
		float oil = exp(-pow(x / 0.40, 2.0));
		c = mix(vec3(0.014, 0.015, 0.017), vec3(0.048, 0.049, 0.052), smoothstep(oil * 0.85, oil * 0.85 + 0.15, tr));
		a = max(tr * 0.04, oil * 0.11) * (0.45 + 0.55 * big);
		rough = mix(0.72, 0.50, tr);
	} else if (kind == 3) {
		// Subtle tar-sealed asphalt utility repair patch.
		vec2 e = vec2(hw, hl) - abs(q);
		float r = min(e.x, e.y) - 0.05 * grit;
		a = smoothstep(0.0, 0.05, r) * 0.34;
		float s = fract(UV2.y * 7.31 + hw * 3.1);
		c = mix(vec3(0.040, 0.041, 0.043), vec3(0.072, 0.071, 0.070), s) * (0.86 + 0.26 * grit);
		c = mix(c, vec3(0.018), smoothstep(0.06, 0.02, r) * 0.55);
		rough = 0.88;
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
	c *= mix(1.0, 0.62, wet);
	a *= 1.0 - nyc_snow * 0.75;
	vec4 lm = lightmap(wp);
	ALBEDO = c;
	ALPHA = a;
	ROUGHNESS = mix(rough, 0.14, wet);
	SPECULAR = mix(0.38, 0.68, wet);
	AO = mix(0.35, 1.0, lm.a);
	EMISSION = c * lm.rgb * nyc_night * 1.5;
}
