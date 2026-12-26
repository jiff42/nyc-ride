shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
#include "common.gdshaderinc"

uniform sampler2DArray tex_a : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2DArray tex_n : repeat_enable, filter_linear_mipmap_anisotropic;

varying vec3 wp;
varying vec3 wn;
varying flat int mat_id;

// surface class -> texture layer, metres per tile
const int LAYER[19] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 1, 12, 8, 8, 15, 15, 15};
const float TILE[19] = {5.0, 4.0, 1.2, 3.0, 2.4, 4.0, 3.0, 4.8, 3.5, 3.0, 3.0, 4.0, 4.0, 2.0, 3.0, 3.0, 3.0, 3.6, 2.6};

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = NORMAL;
	mat_id = int(COLOR.r * 255.0 + 0.5);
}

void fragment() {
	int m = mat_id;
	vec3 n = normalize(wn);
	bool wall = abs(n.y) < 0.5;
	vec2 g = GRID * wp.xz;
	vec2 p = wall ? vec2(dot(wp.xz, vec2(-n.z, n.x)), -wp.y) : g;
	vec3 T = wall ? vec3(-n.z, 0.0, n.x) : vec3(GRID[0].x, 0.0, GRID[1].x);
	vec3 B = wall ? vec3(0.0, -1.0, 0.0) : vec3(GRID[0].y, 0.0, GRID[1].y);
	float dist = length(wp - CAMERA_POSITION_WORLD);
	float big = vnoise(g * 0.045);
	float mid = vnoise(g * 0.31 + 17.0);
	float lay = float(LAYER[m]);
	vec2 uv = p / TILE[m];
	vec4 a = texture(tex_a, vec3(uv, lay));
	vec3 nt = texture(tex_n, vec3(uv, lay)).xyz;
	float ns = 1.0;
	vec3 c = a.rgb;
	float rough = mix(0.55, 1.0, a.a);
	float puddle = 0.0;

	if (m == 0 || m == 1) {
		// Multi-scale neutral charcoal NYC aggregate asphalt with subtle tar cracks and weathered patches.
		vec4 a2 = texture(tex_a, vec3(uv * 0.37 + 0.31, 14.0));
		float old = smoothstep(0.42, 0.72, big);
		c = mix(c, a2.rgb, old * 0.50);
		float lum = dot(c, vec3(0.299, 0.587, 0.114));
		c = mix(vec3(lum), c, 0.25) * 1.45 + vec3(0.022, 0.021, 0.020);
		c *= 0.88 + 0.22 * mid;
		c *= 0.91 + 0.16 * big;
		float crack = smoothstep(0.024, 0.0, abs(vnoise(g * 0.65 + 3.1) - 0.5)) * smoothstep(55.0, 12.0, dist);
		c *= 1.0 - 0.22 * crack;
		rough = 0.88;
		puddle = smoothstep(0.54, 0.74, vnoise(g * 0.22 + 5.0) * 0.7 + mid * 0.3);
	} else if (m == 3 && !wall) {
		// 5 ft concrete flags with scored joints
		vec2 f = g / 1.524;
		vec2 id = floor(f);
		vec2 q = (fract(f) - 0.5) * 1.524;
		float h = hash12(id);
		c *= 0.86 + 0.20 * h;
		c = mix(c, c * vec3(1.04, 1.01, 0.95), hash12(id + 7.0));
		float j = max(aaline(0.762 - abs(q.x), 0.011), aaline(0.762 - abs(q.y), 0.011));
		c *= 1.0 - 0.45 * j;
		c *= 0.86 + 0.20 * mid;
		// subtle grime & weathered stains
		vec2 cell = floor(g * 1.7);
		vec2 o = hash22(cell);
		float r = length(fract(g * 1.7) - 0.25 - 0.5 * o);
		c *= 1.0 - 0.24 * step(0.48, hash12(cell + 3.0)) * smoothstep(0.055, 0.03, r) * smoothstep(28.0, 8.0, dist);
		puddle = 0.55 * smoothstep(0.62, 0.80, mid);
	} else if (m == 2) {
		float along = wall ? p.x : 0.0;
		if (wall) c *= 1.0 - 0.38 * aaline(fract(along / 1.8) * 1.8 - 0.9, 0.009);
		c *= wall ? 0.78 + 0.22 * mid : 0.90;
		rough = 0.78;
	} else if (m == 6 || m == 12) {
		vec4 a2 = texture(tex_a, vec3(uv * 0.31, m == 12 ? 1.0 : 13.0));
		if (m == 6) {
			float worn = smoothstep(0.52, 0.84, big * 0.6 + mid * 0.4);
			vec4 a3 = texture(tex_a, vec3(uv * 0.23 + 0.4, 6.0));
			c = mix(mix(c, a3.rgb, 0.42), a2.rgb, worn * 0.45);
			c *= 0.76 + 0.30 * vnoise(g * 0.11);
			c *= mix(vec3(0.92, 0.98, 0.84), vec3(1.06, 0.98, 0.76), big);
			rough = 0.94;
			ns = 0.85;
		} else {
			c = mix(c, vec3(0.18, 0.26, 0.22), 0.42) * (0.9 + 0.2 * mid);
		}
	} else if (m == 5) {
		c *= 0.88 + 0.22 * mid;
		c *= 0.93 + 0.12 * big;
		puddle = 0.65 * smoothstep(0.60, 0.78, mid);
	} else {
		c *= 0.88 + 0.24 * mid;
		if (m >= 16) c *= 0.74 + 0.28 * vnoise(p * vec2(0.8, 0.12));
		if (m == 18) c *= 0.8;
	}

	float wet = nyc_wetness;
	float porous = (m == 6 || m == 9 || m == 11) ? 0.35 : 1.0;
	float pud = clamp(puddle * 1.65 * smoothstep(0.30, 1.0, wet), 0.0, 1.0) * (wall ? 0.0 : 1.0);
	c *= mix(1.0, 0.58, wet * mix(0.6, 1.0, porous));
	rough = mix(rough, mix(0.40, 0.18, porous), wet * porous);
	rough = mix(rough, 0.03, pud);
	ns *= mix(1.0, 0.22, wet * porous) * (1.0 - pud);

	float sn = nyc_snow * smoothstep(0.35, 0.8, n.y) * smoothstep(0.0, 0.5, nyc_snow * 1.5 - ((m == 0 || m == 1) ? 0.45 : 0.0) + mid * 0.4 - 0.2);
	c = mix(c, vec3(0.86, 0.88, 0.92), clamp(sn, 0.0, 1.0));

	vec2 nxy = (nt.xy * 2.0 - 1.0) * ns * smoothstep(90.0, 20.0, dist);
	vec3 wnn = normalize(n + T * nxy.x - B * nxy.y);
	vec4 lm = lightmap(wp);
	NORMAL = normalize((VIEW_MATRIX * vec4(wnn, 0.0)).xyz);
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = mix(0.26, 0.88, pud);
	METALLIC = pud * 0.08;
	AO = mix(0.55, 1.0, lm.a);
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = c * lm.rgb * nyc_night * 1.5 * (m == 18 ? 0.3 : 1.0);
	if (m == 18) EMISSION += c * 0.22 * vec3(1.0, 0.8, 0.55) * nyc_night + c * 0.02;
}
