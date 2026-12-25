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
		// break the tile with a second scale and older, cracked areas
		vec4 a2 = texture(tex_a, vec3(uv * 0.37 + 0.31, 14.0));
		float old = smoothstep(0.42, 0.72, big);
		c = mix(c, a2.rgb, old * 0.65);
		c *= 0.86 + 0.24 * mid;
		c *= 0.92 + 0.16 * big;
		rough = 0.86;
		puddle = smoothstep(0.55, 0.75, vnoise(g * 0.22 + 5.0) * 0.7 + mid * 0.3);
	} else if (m == 3 && !wall) {
		// 5 ft concrete flags with scored joints
		vec2 f = g / 1.524;
		vec2 id = floor(f);
		vec2 q = (fract(f) - 0.5) * 1.524;
		float h = hash12(id);
		c *= 0.88 + 0.20 * h;
		c = mix(c, c * vec3(1.03, 1.0, 0.94), hash12(id + 7.0));
		float j = max(aaline(0.762 - abs(q.x), 0.009), aaline(0.762 - abs(q.y), 0.009));
		c *= 1.0 - 0.42 * j;
		c *= 0.84 + 0.22 * mid;
		// old chewing gum and stains
		vec2 cell = floor(g * 1.7);
		vec2 o = hash22(cell);
		float r = length(fract(g * 1.7) - 0.25 - 0.5 * o);
		c *= 1.0 - 0.30 * step(0.45, hash12(cell + 3.0)) * smoothstep(0.05, 0.03, r) * smoothstep(25.0, 8.0, dist);
		puddle = 0.6 * smoothstep(0.62, 0.8, mid);
	} else if (m == 2) {
		float along = wall ? p.x : 0.0;
		if (wall) c *= 1.0 - 0.35 * aaline(fract(along / 1.8) * 1.8 - 0.9, 0.008);
		c *= wall ? 0.80 + 0.2 * mid : 0.92;
		rough = 0.8;
	} else if (m == 6 || m == 12) {
		vec4 a2 = texture(tex_a, vec3(uv * 0.31, m == 12 ? 1.0 : 13.0));
		if (m == 6) {
			float worn = smoothstep(0.50, 0.82, big * 0.6 + mid * 0.4);
			vec4 a3 = texture(tex_a, vec3(uv * 0.23 + 0.4, 6.0));
			c = mix(mix(c, a3.rgb, 0.4), a2.rgb, worn * 0.6);
			c *= 0.80 + 0.34 * vnoise(g * 0.11);
			c *= mix(vec3(1.0), vec3(1.10, 1.03, 0.84), big);
			rough = 0.95;
			ns = 0.8;
		} else {
			c = mix(c, vec3(0.20, 0.27, 0.24), 0.45) * (0.9 + 0.2 * mid);
		}
	} else if (m == 5) {
		c *= 0.86 + 0.26 * mid;
		c *= 0.93 + 0.14 * big;
		puddle = 0.7 * smoothstep(0.6, 0.78, mid);
	} else {
		c *= 0.86 + 0.26 * mid;
		if (m >= 16) c *= 0.72 + 0.3 * vnoise(p * vec2(0.8, 0.12));
		if (m == 18) c *= 0.8;
	}

	float wet = nyc_wetness;
	float porous = (m == 6 || m == 9 || m == 11) ? 0.35 : 1.0;
	float pud = clamp(puddle * 1.6 * smoothstep(0.35, 1.0, wet) , 0.0, 1.0) * (wall ? 0.0 : 1.0);
	c *= mix(1.0, 0.58, wet * mix(0.6, 1.0, porous));
	rough = mix(rough, mix(0.42, 0.20, porous), wet * porous);
	rough = mix(rough, 0.04, pud);
	ns *= mix(1.0, 0.25, wet * porous) * (1.0 - pud);

	float sn = nyc_snow * smoothstep(0.35, 0.8, n.y) * smoothstep(0.0, 0.5, nyc_snow * 1.5 - ((m == 0 || m == 1) ? 0.45 : 0.0) + mid * 0.4 - 0.2);
	c = mix(c, vec3(0.86, 0.88, 0.92), clamp(sn, 0.0, 1.0));

	vec2 nxy = (nt.xy * 2.0 - 1.0) * ns * smoothstep(90.0, 20.0, dist);
	vec3 wnn = normalize(n + T * nxy.x - B * nxy.y);
	vec4 lm = lightmap(wp);
	NORMAL = normalize((VIEW_MATRIX * vec4(wnn, 0.0)).xyz);
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = 0.4;
	AO = mix(0.35, 1.0, lm.a);
	AO_LIGHT_AFFECT = 0.0;
	EMISSION = c * lm.rgb * nyc_night * 1.5 * (m == 18 ? 0.3 : 1.0);
	if (m == 18) EMISSION += c * 0.22 * vec3(1.0, 0.8, 0.55) * nyc_night + c * 0.02;
}
