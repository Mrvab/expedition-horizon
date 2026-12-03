// Procedural Blast Shockwave Pressure Ring Shader for Godot 4
// Inspired by GodotShaders MIT ripple/shockwave shaders (gennai, https://godotshaders.com/author/gennai/).
// Placed on a tangent PlaneMesh around the explosion center; expands and fades over progress 0 -> 1.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform float progress : hint_range(0.0, 1.0) = 0.25;
uniform float ring_width : hint_range(0.02, 0.4) = 0.13;
uniform float seed : hint_range(0.0, 100.0) = 0.0;
uniform vec4 ring_color : source_color = vec4(1.0, 0.72, 0.30, 1.0);
uniform vec4 core_color : source_color = vec4(1.0, 0.95, 0.82, 1.0);
uniform float energy : hint_range(0.0, 6.0) = 2.4;

float sw_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float sw_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(sw_hash(i), sw_hash(i + vec2(1.0, 0.0)), f.x),
			mix(sw_hash(i + vec2(0.0, 1.0)), sw_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec2 q = (UV - 0.5) * 2.0;
	float r = length(q);
	float ang = atan(q.y, q.x);
	float jitter = (sw_noise(vec2(cos(ang) * 3.5 + seed, sin(ang) * 3.5 + seed)) - 0.5) * 0.08;

	// Fast deceleration expansion curve matching real blast wave physics
	float t = clamp(progress, 0.0, 1.0);
	float front = 0.12 + 0.82 * (1.0 - pow(1.0 - t, 2.2));
	float dist = abs((r + jitter) - front);
	float wave = exp(-pow(dist / max(ring_width * (1.0 - t * 0.35), 0.02), 2.0));
	float secondary = exp(-pow(abs((r + jitter) - front * 0.74) / max(ring_width * 0.55, 0.02), 2.0)) * 0.45;

	float edge_fade = smoothstep(1.0, 0.82, r);
	float life = (1.0 - t) * (1.0 - t);
	float v = clamp((wave + secondary) * edge_fade * life, 0.0, 1.0);
	vec3 col = mix(ring_color.rgb, core_color.rgb, clamp(wave * 1.15, 0.0, 1.0));

	ALBEDO = col * energy * v;
	ALPHA = v * ring_color.a;
}
