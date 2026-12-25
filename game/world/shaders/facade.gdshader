shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
#include "common.gdshaderinc"

uniform sampler2DArray tex_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2DArray tex_n : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D signs : source_color, repeat_disable, filter_linear_mipmap;

varying vec3 wp;
varying vec3 wn;
varying vec4 cust;
varying vec4 tint;

const int LAYERS[9] = {4, 0, 5, 6, 8, 10, 1, 8, 0};      // brown, tenement, prewar, deco, modern, glass, loft, util, spare
const float FLOOR_H[9] = {3.0, 3.05, 3.2, 3.35, 3.4, 3.9, 3.7, 3.4, 3.2};
const float BAY_W[9] = {2.6, 2.8, 3.0, 3.1, 3.0, 1.6, 4.6, 3.4, 3.0};

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = NORMAL;
	cust = CUSTOM0;
	tint = COLOR;
}

float whash(vec2 c, float seed) {
	return hash12(c * 7.13 + seed * 271.7);
}

void fragment() {
	int arch = int(cust.x + 0.5);
	float gh = cust.y;
	float seed = cust.z;
	float top = cust.w;
	bool lod1 = arch >= 100 && arch < 900;
	if (lod1) arch -= 100;
	vec3 n = normalize(wn);
	float u = UV.x;
	float v = UV.y;
	int flags = int(tint.a * 255.0 + 0.5);

	if (arch == 90) { // water tank
		ALBEDO = tint.rgb * (0.85 + 0.3 * vnoise(wp.xz + wp.y));
		ROUGHNESS = 0.85;
		NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
		return;
	}

	if (n.y > 0.7) { // roof
		float lay = seed < 0.6 ? 13.0 : 14.0;
		vec4 a = texture(tex_a, vec3(wp.xz / 5.0, lay));
		vec3 c = a.rgb * tint.rgb * (0.8 + 0.35 * vnoise(wp.xz * 0.23));
		ALBEDO = c;
		ROUGHNESS = 0.95;
		vec4 lm = lightmap(wp);
		AO = mix(0.4, 1.0, lm.a);
		EMISSION = c * lm.rgb * nyc_night * 0.8;
		return;
	}
	bool glass = arch == 5;
	int lay_i = LAYERS[arch];
	if (arch == 2 && seed > 0.5) lay_i = 1;
	if (arch == 3 && seed > 0.6) lay_i = 2;
	float fh = FLOOR_H[arch];
	float bw = BAY_W[arch];

	float tex_scale = glass ? 3.0 : 2.2;
	vec4 a = texture(tex_a, vec3(vec2(u, -wp.y) / tex_scale, float(lay_i)));
	vec3 nt = texture(tex_n, vec3(vec2(u, -wp.y) / tex_scale, float(lay_i))).xyz;
	vec3 c = a.rgb * tint.rgb;
	float rough = mix(0.6, 1.0, a.a);
	float ns = glass ? 0.25 : 0.9;

	// floor lines
	float fr = fract(v / fh);
	float groove = 0.0;
	if (arch == 3 || arch == 2) groove = aaline(fr * fh - 0.05, 0.03) * 0.35;
	if (arch == 1) groove = aaline(fr * fh - 0.04, 0.025) * 0.5;
	c *= 1.0 - groove;

	// window grid above the ground floor
	float vg = v - gh;
	vec2 cell = vec2(floor(u / bw), floor(vg / fh));
	vec2 cq = vec2(fract(u / bw), fract(vg / fh));
	bool iswin = false;
	vec2 wq;
	if (vg > 0.0) {
		vec2 m0 = glass ? vec2(0.06, 0.04) : vec2(0.30, 0.38);
		vec2 m1 = glass ? vec2(0.94, 0.97) : vec2(0.70, 0.82);
		if (arch == 0) { m0 = vec2(0.26, 0.30); m1 = vec2(0.74, 0.90); }
		if (arch == 6) { m0 = vec2(0.12, 0.30); m1 = vec2(0.88, 0.80); }
		iswin = cq.x > m0.x && cq.x < m1.x && cq.y > m0.y && cq.y < m1.y;
		wq = (cq - m0) / (m1 - m0);
	}
	float lit = 0.0;
	vec3 wcol = vec3(0.05, 0.06, 0.075);
	if (iswin && !(lod1 && v < 1.0)) {
		// frame and reveal
		float edge = min(min(wq.x, 1.0 - wq.x) * bw * (glass ? 1.5 : 1.0), min(wq.y, 1.0 - wq.y) * fh);
		float frame = smoothstep(0.0, 0.03, edge);
		vec3 frame_c = glass ? vec3(0.16, 0.17, 0.19) : c * 1.25;
		float wh = whash(cell, seed);
		// glass: sky reflection handled by low roughness; tint varies per window
		wcol = mix(vec3(0.045, 0.055, 0.07), vec3(0.10, 0.12, 0.14), wh);
		wcol *= glass ? 1.0 : 0.8 + 0.5 * whash(cell + 3.0, seed);
		c = mix(wcol, frame_c, 1.0 - frame);
		rough = mix(0.12, 0.6, 1.0 - frame);
		ns = 0.0;
		float ratio = (arch == 5 || arch == 4) ? 0.22 : 0.42;
		lit = step(whash(cell + 11.0, seed), ratio) * (0.4 + 0.6 * whash(cell + 5.0, seed));
		// blinds
		if (!glass && whash(cell + 9.0, seed) < 0.35) c = mix(c, vec3(0.75, 0.72, 0.65), 0.55 * step(wq.y, 0.5 + 0.3 * whash(cell + 4.0, seed)));
	}
	// window AC units
	if (!glass && !lod1 && iswin && (arch == 1 || arch == 0 || arch == 6) && whash(cell + 21.0, seed) < 0.10 && wq.y < 0.30 && wq.x > 0.2 && wq.x < 0.8) {
		c = vec3(0.55, 0.56, 0.55) * (0.7 + 0.5 * whash(cell, seed));
		rough = 0.5;
		lit = 0.0;
	}

	// ground floor
	if (v < gh && v >= 0.0 && !lod1) {
		bool store = (flags & 1) != 0 && v < gh - 0.1;
		if (store) {
			float sh = gh - 1.05;
			if (v > sh) {
				// sign band from the invented-brand atlas
				float bay = floor(u / 3.4);
				float idx = floor(whash(vec2(bay, 0.0), seed) * 128.0);
				vec2 suv = vec2((mod(idx, 4.0) + fract(u / 3.4)) / 4.0, (floor(idx / 4.0) + (v - sh) / 0.9) / 32.0);
				vec4 s = texture(signs, suv);
				c = s.rgb;
				lit = s.a;
				rough = 0.4;
			} else if (v > 0.06) {
				// storefront glass with mullions and a recessed door
				float bay = fract(u / 3.4);
				float mull = aaline(bay * 3.4 - 1.7, 0.035) + aaline(fract(v / 2.7) * 2.7 - 0.04, 0.03);
				float door = step(abs(bay * 3.4 - 1.7), 0.45) * step(v, 2.3);
				c = mix(vec3(0.05, 0.055, 0.06), vec3(0.02, 0.022, 0.025), door);
				c = mix(c, vec3(0.25, 0.26, 0.27), clamp(mull, 0.0, 1.0));
				float glow = whash(vec2(floor(u / 3.4), 1.0), seed);
				lit = (0.55 + 0.4 * glow) * (1.0 - door * 0.5) * step(mull, 0.5);
				rough = 0.10;
			}
		} else {
			// base course and entrances
			c *= v < 1.0 ? 0.82 : 1.0;
			float bay = floor(u / bw);
			if (whash(vec2(bay, 2.0), seed) < 0.3 && abs(fract(u / bw) - 0.5) < 0.14 && v < 2.5) {
				c = mix(vec3(0.05, 0.04, 0.035), vec3(0.3, 0.28, 0.25), step(2.1, v)); // door + transom
				lit = step(whash(vec2(bay, 6.0), seed), 0.5) * step(2.1, v) * 0.8;
				rough = 0.4;
			}
			// entrance lamp
			if (abs(fract(u / bw) - 0.5) < 0.03 && v > 2.5 && v < 2.7 && whash(vec2(bay, 2.0), seed) < 0.3) lit = 1.2;
		}
	}

	// cornice near the top of older facades
	if ((arch <= 3 || arch == 6) && v > top - 1.1 && v < top - 0.12) {
		c *= 1.18;
		c *= 1.0 - 0.4 * aaline(v - (top - 0.75), 0.04) - 0.3 * aaline(v - (top - 0.35), 0.03);
	}
	// parapet coping
	if (v > top - 0.12) c *= 0.85;

	// fire escape (tenements): platform + railing drawn flat, reads well from the street
	if ((flags & 2) != 0 && vg > 0.0 && !iswin) {
		float pf = fract(vg / fh);
		float plat = aaline(pf * fh - 0.10, 0.10);
		float rail = (1.0 - smoothstep(0.0, 0.9, abs(pf * fh - 0.62))) * step(0.75, fract(u / 0.11));
		float bars = max(plat, rail * step(pf * fh, 1.0) * step(0.25, pf * fh));
		float diag = aaline(fract((u + vg * 1.6) / 1.4) * 1.4 - 0.04, 0.035) * step(pf, 0.45);
		float fe = clamp(bars + diag * 0.8, 0.0, 1.0);
		c = mix(c, vec3(0.06, 0.06, 0.065), fe * 0.92);
		rough = mix(rough, 0.55, fe);
	}

	// grime near the sidewalk and streaks
	c *= 0.75 + 0.25 * smoothstep(0.0, 2.2, v);
	float streak = vnoise(vec2(u * 1.7, v * 0.14)) * smoothstep(top, top * 0.3, v);
	c *= 1.0 - 0.16 * streak * (1.0 - float(iswin));
	c *= 0.90 + 0.2 * vnoise(vec2(u * 0.4, v * 0.4));

	vec4 lm = lightmap(wp);
	float wet = nyc_wetness;
	c *= mix(1.0, 0.8, wet);
	rough = mix(rough, rough * 0.55, wet);
	rough = mix(rough, 0.10, float(iswin) * wet * 0.5);
	vec2 nxy = (nt.xy * 2.0 - 1.0) * ns * smoothstep(60.0, 15.0, length(wp - CAMERA_POSITION_WORLD));
	vec3 T = normalize(cross(vec3(0.0, 1.0, 0.0), n));
	vec3 wnn = normalize(n + T * nxy.x + vec3(0.0, 1.0, 0.0) * nxy.y);
	NORMAL = normalize((VIEW_MATRIX * vec4(wnn, 0.0)).xyz);
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = 0.45;
	METALLIC = float(iswin) * 0.15;
	AO = mix(0.35, 1.0, lm.a);
	AO_LIGHT_AFFECT = 0.0;
	vec3 warm = mix(vec3(1.0, 0.75, 0.45), vec3(0.75, 0.85, 1.0), step(0.75, whash(cell + 31.0, seed)));
	EMISSION = (iswin || v < gh) ? warm * lit * nyc_night * 1.1 * vec3(1.0) : vec3(0.0);
	EMISSION += c * lm.rgb * nyc_night * 0.7;
}
