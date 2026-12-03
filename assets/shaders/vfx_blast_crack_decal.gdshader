// Ground Crack Decal for Godot 4
// MIT License. Copyright (c) 2026 gennai (https://gennai.itch.io)
// Source: https://godotshaders.com/shader/ground-crack-shader-spreading-decal/
//
// Cracks & scorched glow spreading outward from blast center on a PlaneMesh laid tangent to ground.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, shadows_disabled;

group_uniforms crack;
uniform float spread : hint_range(0.0, 1.0) = 1.0;
uniform float scale : hint_range(1.0, 12.0) = 3.8;
uniform float width : hint_range(0.005, 0.3) = 0.13;
uniform float wobble : hint_range(0.0, 1.0) = 0.42;
uniform float taper : hint_range(0.0, 1.0) = 0.72;
uniform float seed : hint_range(0.0, 100.0) = 0.0;

group_uniforms look;
uniform vec4 crack_color : source_color = vec4(0.02, 0.015, 0.012, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.38, 0.06, 1.0);
uniform float glow_energy : hint_range(0.0, 8.0) = 1.4;
uniform float shadow : hint_range(0.0, 1.0) = 0.62;
uniform float lift : hint_range(0.0, 0.05) = 0.025;
uniform float fade_out : hint_range(0.0, 1.0) = 1.0;

float gc_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 gc_hash2(vec2 p) {
	return vec2(gc_hash(p), gc_hash(p + 37.7));
}

float gc_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(gc_hash(i), gc_hash(i + vec2(1.0, 0.0)), f.x),
			mix(gc_hash(i + vec2(0.0, 1.0)), gc_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float gc_cells(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = gc_hash2(i + g + seed);
			float d = length(g + o - f);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return d2 - d1;
}

void vertex() {
	VERTEX += NORMAL * lift;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	vec2 w = vec2(gc_noise(p * 4.0 + seed), gc_noise(p * 4.0 + 31.0 + seed)) - 0.5;
	vec2 q = p + w * wobble * 0.5;
	float rn = r + (gc_noise(p * 3.0 + seed * 1.7) - 0.5) * 0.3;
	float reach = spread * 1.25;
	float grow = smoothstep(reach, reach - 0.18, rn);
	float tp = 1.0 - taper * clamp(r, 0.0, 1.0);
	float big = gc_cells(q * scale);
	float small = gc_cells(q * scale * 2.3 + 7.0);
	float wd = width * tp;
	float line_big = 1.0 - smoothstep(wd * 0.5, wd, big);
	float line_small = (1.0 - smoothstep(wd * 0.15, wd * 0.35, small)) * smoothstep(0.4, 0.05, r) * 0.8;
	float crack = max(line_big, line_small * 0.9) * grow;
	float halo = (1.0 - smoothstep(0.0, wd * 3.0, big)) * grow * shadow;
	float scorch = exp(-r * r * 3.5) * 0.42 * grow;
	float edge_fade = smoothstep(1.0, 0.78, r);
	float a = max(max(crack, halo * 0.6), scorch) * edge_fade * fade_out;
	float inner = crack * (1.0 - smoothstep(0.0, wd * 0.6, big)) * edge_fade;
	ALBEDO = crack_color.rgb;
	ROUGHNESS = 1.0;
	EMISSION = glow_color.rgb * glow_energy * inner * (1.0 - r * 0.6) * fade_out;
	ALPHA = clamp(a, 0.0, 1.0);
}
