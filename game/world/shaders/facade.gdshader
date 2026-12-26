shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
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
	} else if (n.y > 0.7) { // roof
		float lay = seed < 0.6 ? 13.0 : 14.0;
		vec4 a = texture(tex_a, vec3(wp.xz / 5.0, lay));
		vec3 c = a.rgb * tint.rgb * (0.8 + 0.35 * vnoise(wp.xz * 0.23));
		ALBEDO = c;
		ROUGHNESS = 0.95;
		vec4 lm = lightmap(wp);
		AO = mix(0.4, 1.0, lm.a);
		EMISSION = c * lm.rgb * nyc_night * 0.8;
	} else {
		bool glass = arch == 5;
		int lay_i = LAYERS[clamp(arch, 0, 8)];
		if (arch == 2 && seed > 0.5) lay_i = 1;
		if (arch == 3 && seed > 0.6) lay_i = 2;
		float fh = FLOOR_H[clamp(arch, 0, 8)];
		float bw = BAY_W[clamp(arch, 0, 8)];

		float tex_scale = glass ? 3.2 : 2.4;
		vec4 a = texture(tex_a, vec3(vec2(u, -wp.y) / tex_scale, float(lay_i)));
		vec3 nt = texture(tex_n, vec3(vec2(u, -wp.y) / tex_scale, float(lay_i))).xyz;
		vec3 c = a.rgb * tint.rgb;
		float rough = mix(0.58, 0.96, a.a);
		float ns = glass ? 0.20 : 1.05;
		float spec = 0.45;
		float metal = 0.0;

		vec3 T = normalize(cross(vec3(0.0, 1.0, 0.0), n));
		vec3 view_dir = normalize(wp - CAMERA_POSITION_WORLD);
		float view_ndv = max(dot(n, -view_dir), 0.0);
		float fresnel = pow(1.0 - view_ndv, 3.5);

		// Floor belt courses, rusticated base lines & cornice bands
		float fr = fract(v / fh);
		float groove = 0.0;
		if (arch == 3 || arch == 2) groove = aaline(fr * fh - 0.06, 0.035) * 0.42;
		if (arch == 1 || arch == 0) groove = aaline(fr * fh - 0.05, 0.028) * 0.50;
		c *= 1.0 - groove;
		if ((arch == 2 || arch == 3) && abs(fr * fh - 0.14) < 0.08) c *= 1.12;

		// Window grid above the ground floor
		float vg = v - gh;
		vec2 cell = vec2(floor(u / bw), floor(vg / fh));
		vec2 cq = vec2(fract(u / bw), fract(vg / fh));
		bool iswin = false;
		bool is_glass_px = false;
		vec2 wq = vec2(0.0);
		if (vg > 0.0) {
			vec2 m0 = glass ? vec2(0.05, 0.04) : vec2(0.24, 0.28);
			vec2 m1 = glass ? vec2(0.95, 0.96) : vec2(0.76, 0.86);
			if (arch == 0) { m0 = vec2(0.22, 0.24); m1 = vec2(0.78, 0.90); }
			if (arch == 6) { m0 = vec2(0.10, 0.24); m1 = vec2(0.90, 0.84); }
			if (arch == 4) { m0 = vec2(0.14, 0.22); m1 = vec2(0.86, 0.86); }
			iswin = cq.x > m0.x && cq.x < m1.x && cq.y > m0.y && cq.y < m1.y;
			wq = (cq - m0) / (m1 - m0);
			// Projecting stone sill directly under each masonry window
			if (!glass && cq.x > m0.x - 0.05 && cq.x < m1.x + 0.05 && cq.y <= m0.y && cq.y > m0.y - 0.085) {
				c = mix(c * 1.24, vec3(0.72, 0.70, 0.66), 0.45);
				rough = 0.72;
			}
			// Recessed top stone lintel
			if (!glass && cq.x > m0.x - 0.04 && cq.x < m1.x + 0.04 && cq.y >= m1.y && cq.y < m1.y + 0.07) {
				c *= 0.82;
			}
		}

		float lit = 0.0;
		float emit_boost = 1.0;
		if (iswin && !(lod1 && v < 1.0)) {
			is_glass_px = true;
			float edge = min(min(wq.x, 1.0 - wq.x) * bw * (glass ? 1.5 : 1.0), min(wq.y, 1.0 - wq.y) * fh);
			float frame = smoothstep(0.0, 0.045, edge);
			float sash_h = (!glass) ? step(abs(wq.y - 0.50), 0.032) : 0.0;
			float sash_v = (arch == 6 || arch == 4) ? step(abs(wq.x - 0.50), 0.025) : step(abs(wq.x - 0.50), 0.018);
			float mullion = clamp(max(sash_h, sash_v * (glass ? 0.85 : 0.55)), 0.0, 1.0);
			vec3 frame_c = glass ? vec3(0.11, 0.12, 0.14) : mix(vec3(0.22, 0.21, 0.20), c * 1.22, 0.35);

			// 3D interior room projection behind glass
			float wh = whash(cell, seed);
			vec3 rdir = vec3(dot(view_dir, T), view_dir.y, -dot(view_dir, n));
			rdir.z = max(rdir.z, 0.18);
			float depth = 2.4;
			vec2 hit_back = wq + (rdir.xy / rdir.z) * (depth / max(bw, 1.8));
			vec3 room_base = mix(vec3(0.06, 0.055, 0.05), vec3(0.045, 0.058, 0.072), step(0.5, whash(cell + 13.0, seed)));
			// Ceiling lighter, floor darker, back wall warm/neutral
			float ceiling = smoothstep(0.68, 0.88, hit_back.y);
			float floor_m = smoothstep(0.30, 0.08, hit_back.y);
			vec3 room = room_base * (0.68 + 0.42 * ceiling - 0.28 * floor_m);
			// Interior vertical curtains / horizontal blinds (muted dark-neutral tones)
			if (!glass && whash(cell + 9.0, seed) < 0.36) {
				float blind_h = 0.48 + 0.32 * whash(cell + 4.0, seed);
				room = mix(room, vec3(0.28, 0.27, 0.24), 0.52 * step(blind_h, wq.y));
			}
			// Top reveal shadow + side jamb shadow
			float reveal = smoothstep(0.0, 0.14, min(wq.x, 1.0 - wq.x)) * smoothstep(0.0, 0.18, 1.0 - wq.y);
			room *= 0.40 + 0.60 * reveal;
			// Natural Fresnel sky tint over dark tinted window glass
			vec3 sky_refl = mix(vec3(0.22, 0.31, 0.44), vec3(0.04, 0.06, 0.10), nyc_night);
			vec3 glass_col = mix(room * (0.72 + 0.40 * wh), sky_refl, 0.16 + 0.48 * fresnel);

			c = mix(glass_col, frame_c, max(1.0 - frame, mullion));
			rough = mix(0.05, 0.55, max(1.0 - frame, mullion));
			spec = mix(0.85, 0.45, max(1.0 - frame, mullion));
			metal = mix(0.14, 0.28, max(1.0 - frame, mullion));
			ns = 0.0;

			float ratio = (arch == 5 || arch == 4) ? 0.26 : 0.40;
			lit = step(whash(cell + 11.0, seed), ratio) * (0.35 + 0.65 * whash(cell + 5.0, seed)) * (1.0 - max(1.0 - frame, mullion));
			emit_boost = smoothstep(0.10, 0.60, nyc_night) * 0.52;
		}

		// Window AC units
		if (!glass && !lod1 && iswin && (arch == 1 || arch == 0 || arch == 6) && whash(cell + 21.0, seed) < 0.12 && wq.y < 0.28 && wq.x > 0.24 && wq.x < 0.76) {
			c = vec3(0.46, 0.47, 0.46) * (0.75 + 0.35 * whash(cell, seed));
			rough = 0.55;
			metal = 0.25;
			lit = 0.0;
			is_glass_px = false;
			ns = 0.0;
		}

		// Ground floor commercial storefronts with crisp signage
		if (v < gh && v >= 0.0 && !lod1) {
			bool store = (flags & 1) != 0 && v < gh - 0.05;
			if (store) {
				float bw_s = 3.8;
				float bay_i = floor(u / bw_s);
				float bay = fract(u / bw_s);
				float sh = gh - 1.05;
				float fascia_bot = sh - 0.12;
				if (v > sh) {
					float idx = floor(whash(vec2(bay_i, 0.0), seed) * 128.0);
					float su = clamp(bay, 0.015, 0.985);
					// Flip V so top of PNG matches top of sign band in world +Y
					float sv = 1.0 - clamp((v - sh) / 0.96, 0.03, 0.97);
					vec2 suv = vec2((mod(idx, 4.0) + su) / 4.0, (floor(idx / 4.0) + sv) / 32.0);
					vec2 ddx_s = dFdx(vec2(u / (bw_s * 4.0), -v / (0.96 * 32.0)));
					vec2 ddy_s = dFdy(vec2(u / (bw_s * 4.0), -v / (0.96 * 32.0)));
					vec4 s = textureGrad(signs, suv, ddx_s, ddy_s);
					// Dark metallic sign frame border
					float sborder = step(bay, 0.025) + step(0.975, bay) + step(v, sh + 0.05) + step(sh + 0.92, v);
					c = mix(s.rgb, vec3(0.05, 0.055, 0.06), clamp(sborder, 0.0, 1.0));
					lit = s.a * (1.0 - clamp(sborder, 0.0, 1.0));
					emit_boost = smoothstep(0.08, 0.55, nyc_night) * 0.55;
					rough = 0.38;
					ns = 0.0;
				} else if (v > fascia_bot) {
					// Shadowed fascia cornice ledge directly beneath sign band
					c = vec3(0.055, 0.06, 0.068);
					rough = 0.52;
					metal = 0.45;
					ns = 0.0;
				} else if (v > 0.02) {
					float dist_edge = min(bay, 1.0 - bay) * bw_s;
					bool pilaster = dist_edge < 0.22;
					bool transom = abs(v - 2.68) < 0.075;
					bool kneewall = v < 0.56 && abs(bay * bw_s - bw_s * 0.5) > 0.62;
					bool door = abs(bay * bw_s - bw_s * 0.5) < 0.62 && v < 2.58;
					if (pilaster) {
						c = mix(vec3(0.11, 0.11, 0.12), c * 0.78, 0.30);
						rough = 0.62;
						metal = 0.15;
						ns = 0.25;
					} else if (kneewall) {
						c = vec3(0.09, 0.088, 0.085) * (0.85 + 0.25 * vnoise(vec2(u * 1.4, v * 1.4)));
						rough = 0.48;
						ns = 0.20;
					} else if (transom) {
						c = vec3(0.08, 0.085, 0.095);
						rough = 0.40;
						metal = 0.62;
						ns = 0.0;
					} else {
						// Deep recessed retail interior visible through reflective storefront glass
						float shop_id = whash(vec2(bay_i, 1.0), seed);
						vec3 shop_tint = mix(vec3(0.24, 0.18, 0.12), vec3(0.14, 0.18, 0.22), step(0.65, shop_id));
						float shelf = step(0.45, fract(v * 1.4)) * step(v, 1.75) * 0.10;
						float back_depth = smoothstep(0.55, 2.55, v);
						float display_glow = exp(-pow((bay - 0.5) * 3.0, 2.0)) * smoothstep(2.4, 1.0, abs(v - 1.75));
						vec3 interior = shop_tint * (0.30 + 0.22 * back_depth - shelf + 0.24 * display_glow);
						if (door) {
							float dframe = step(abs(bay * bw_s - bw_s * 0.5), 0.03) + step(abs(abs(bay * bw_s - bw_s * 0.5) - 0.58), 0.04);
							interior *= 0.62;
							interior = mix(interior, vec3(0.14, 0.15, 0.16), clamp(dframe, 0.0, 1.0));
						}
						vec3 sky_refl = mix(vec3(0.20, 0.27, 0.36), vec3(0.04, 0.06, 0.10), nyc_night);
						c = mix(interior, sky_refl, 0.14 + 0.44 * fresnel);
						lit = (0.38 + 0.42 * shop_id) * (0.45 + 0.55 * display_glow - shelf * 0.45) * (door ? 0.60 : 1.0);
						emit_boost = smoothstep(0.06, 0.50, nyc_night) * 0.48;
						rough = 0.06;
						spec = 0.85;
						metal = 0.12;
						ns = 0.0;
						is_glass_px = true;
					}
				}
			} else {
				c *= v < 1.0 ? 0.78 : 1.0;
				float bay = floor(u / bw);
				if (whash(vec2(bay, 2.0), seed) < 0.32 && abs(fract(u / bw) - 0.5) < 0.15 && v < 2.55) {
					c = mix(vec3(0.06, 0.05, 0.045), vec3(0.22, 0.20, 0.18), step(2.1, v));
					lit = step(whash(vec2(bay, 6.0), seed), 0.5) * step(2.1, v) * 0.55;
					emit_boost = smoothstep(0.08, 0.55, nyc_night) * 0.50;
					rough = 0.38;
					ns = 0.0;
				}
				if (abs(fract(u / bw) - 0.5) < 0.03 && v > 2.5 && v < 2.7 && whash(vec2(bay, 2.0), seed) < 0.32) {
					lit = 0.85;
					emit_boost = smoothstep(0.08, 0.55, nyc_night) * 0.55;
				}
			}
		}

		// Cornice near the top of older facades
		if ((arch <= 3 || arch == 6) && v > top - 1.2 && v < top - 0.12) {
			c *= 1.18;
			c *= 1.0 - 0.45 * aaline(v - (top - 0.78), 0.045) - 0.35 * aaline(v - (top - 0.36), 0.032);
		}
		if (v > top - 0.12) c *= 0.82;

		// Fire escape (tenements)
		if ((flags & 2) != 0 && vg > 0.0 && !iswin) {
			float pf = fract(vg / fh);
			float plat = aaline(pf * fh - 0.10, 0.10);
			float rail = (1.0 - smoothstep(0.0, 0.9, abs(pf * fh - 0.62))) * step(0.75, fract(u / 0.11));
			float bars = max(plat, rail * step(pf * fh, 1.0) * step(0.25, pf * fh));
			float diag = aaline(fract((u + vg * 1.6) / 1.4) * 1.4 - 0.04, 0.035) * step(pf, 0.45);
			float fe = clamp(bars + diag * 0.8, 0.0, 1.0);
			c = mix(c, vec3(0.055, 0.055, 0.06), fe * 0.94);
			rough = mix(rough, 0.50, fe);
			metal = mix(metal, 0.65, fe);
		}

		// Ground splash grime & vertical weathering streaks (skip on clean glass and storefront signs)
		bool is_sign_band = (v < gh && !lod1 && (flags & 1) != 0 && v > (gh - 1.05));
		if (!is_glass_px && !is_sign_band) {
			c *= 0.76 + 0.24 * smoothstep(0.0, 2.2, v);
			float streak = vnoise(vec2(u * 1.7, v * 0.14)) * smoothstep(top, top * 0.28, v);
			c *= 1.0 - 0.18 * streak;
			c *= 0.90 + 0.20 * vnoise(vec2(u * 0.4, v * 0.4));
		}

		vec4 lm = lightmap(wp);
		float wet = nyc_wetness;
		c *= mix(1.0, 0.80, wet * (is_glass_px ? 0.2 : 1.0));
		rough = mix(rough, rough * 0.52, wet);
		rough = mix(rough, 0.04, float(is_glass_px) * wet * 0.6);
		vec2 nxy = (nt.xy * 2.0 - 1.0) * ns * smoothstep(65.0, 14.0, length(wp - CAMERA_POSITION_WORLD));
		vec3 wnn = normalize(n + T * nxy.x + vec3(0.0, 1.0, 0.0) * nxy.y);
		NORMAL = normalize((VIEW_MATRIX * vec4(wnn, 0.0)).xyz);
		ALBEDO = c;
		ROUGHNESS = rough;
		SPECULAR = spec;
		METALLIC = metal;
		AO = mix(0.35, 1.0, lm.a);
		AO_LIGHT_AFFECT = 0.0;
		vec3 warm = mix(vec3(1.0, 0.72, 0.40), vec3(0.76, 0.84, 1.0), step(0.76, whash(cell + 31.0, seed)));
		vec3 emit_col = is_sign_band ? c : warm;
		EMISSION = (iswin || v < gh) ? emit_col * max(lit, 0.0) * emit_boost : vec3(0.0);
		EMISSION += c * lm.rgb * nyc_night * 0.7;
	}
}
