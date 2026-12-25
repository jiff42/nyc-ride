shader_type spatial;

uniform vec3 base_color : source_color = vec3(0.25);
uniform vec3 spot_color : source_color = vec3(0.2);
uniform float grain_scale = 1.6;
uniform float roughness_dry = 0.92;
uniform float relief = 0.5;
uniform float cobble = 0.0;
uniform float slab = 0.0;
uniform float markings = 0.0;
uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
global uniform float nyc_wetness;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float line(float x, float centre, float half_width) {
	float edge = fwidth(x) + 0.002;
	return 1.0 - smoothstep(half_width - edge, half_width + edge, abs(x - centre));
}

void fragment() {
	vec2 p = world_pos.xz;
	float fine = texture(noise_tex, p * grain_scale).r;
	float medium = texture(noise_tex, p * 0.11).r;
	float large = texture(noise_tex, p * 0.017).r;
	vec3 color = mix(base_color, spot_color, smoothstep(0.35, 0.7, medium * 0.6 + fine * 0.4));
	color *= 0.82 + 0.36 * large;
	color *= 0.86 + 0.28 * fine;
	float rough = roughness_dry;
	vec3 bump = texture(noise_normal, p * grain_scale).rgb;

	float fade = 1.0 - smoothstep(0.2, 1.2, fwidth(p.x) * 8.0 + fwidth(p.y) * 8.0);
	if (cobble > 0.5) {
		vec2 cell = p / vec2(0.22, 0.13);
		cell.x += 0.5 * mod(floor(cell.y), 2.0);
		vec2 f = abs(fract(cell) - 0.5);
		float gap = smoothstep(0.36, 0.48, max(f.x, f.y));
		float id = fract(sin(dot(floor(cell), vec2(12.98, 78.23))) * 43758.5);
		color *= mix(1.0, (0.75 + 0.5 * id) * (1.0 - 0.6 * gap), fade);
	}
	if (slab > 0.5) {
		vec2 f = abs(fract(p / 1.5) - 0.5) * 1.5;
		float joint = smoothstep(0.735, 0.745, max(f.x, f.y));
		color *= 1.0 - 0.45 * joint * fade;
	}
	if (markings > 0.5) {
		float dash = step(fract(UV.y / 6.0), 0.5);
		float worn = smoothstep(0.25, 0.5, fine * 0.5 + medium * 0.6);
		float paint = line(UV.x, 0.0, 0.06) * dash + line(abs(UV.x), 3.6, 0.05);
		color = mix(color, vec3(0.72, 0.71, 0.66), clamp(paint, 0.0, 1.0) * mix(0.55, 0.9, worn));
	}
	float puddle = smoothstep(0.52, 0.62, medium) * smoothstep(0.35, 0.9, nyc_wetness);
	float wet = max(nyc_wetness * 0.8, puddle);
	color *= mix(1.0, 0.55, wet);
	ALBEDO = color;
	ROUGHNESS = mix(rough, mix(0.42, 0.06, puddle), wet);
	SPECULAR = 0.4;
	NORMAL_MAP = mix(bump, vec3(0.5, 0.5, 1.0), puddle);
	NORMAL_MAP_DEPTH = relief * fade;
}
