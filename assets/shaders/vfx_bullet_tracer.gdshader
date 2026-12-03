// Lightning / Laser Beam for Godot 4 (adapted for high-speed glowing bullet tracer streaks)
// MIT License. Copyright (c) 2026 gennai (https://gennai.itch.io)
// Source: https://godotshaders.com/shader/laser-and-lightning-beam/
//
// A glowing beam on one thin strip. UV.x runs along the beam (+X), UV.y across it.
// With face_camera on, the strip turns around its long axis to face the camera.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled, fog_disabled;

group_uniforms timing;
uniform float appear : hint_range(0.0, 1.0) = 1.0;
uniform float vanish : hint_range(0.0, 1.0) = 0.0;
uniform float end_fade : hint_range(0.0, 0.5) = 0.08;

group_uniforms shape;
uniform bool face_camera = true;
uniform float core_width : hint_range(0.02, 1.0) = 0.22;
uniform float glow_falloff : hint_range(0.5, 8.0) = 2.1;
uniform float jag_amount : hint_range(0.0, 1.0) = 0.0;
uniform float jag_frequency : hint_range(2.0, 30.0) = 8.0;
uniform float jag_rate : hint_range(0.0, 30.0) = 10.0;
uniform float flash : hint_range(0.0, 3.0) = 0.25;

group_uniforms flow;
uniform float noise_scale : hint_range(0.2, 12.0) = 3.0;
uniform float flow_speed : hint_range(-10.0, 10.0) = 4.0;
uniform float edge_noise : hint_range(0.0, 1.0) = 0.22;
uniform float body_noise : hint_range(0.0, 1.0) = 0.30;
uniform float band_strength : hint_range(0.0, 4.0) = 0.4;
uniform float band_spacing : hint_range(0.02, 1.0) = 0.18;
uniform float seed : hint_range(0.0, 100.0) = 0.0;

group_uniforms colors;
uniform vec4 core_color : source_color = vec4(1.0, 0.96, 0.80, 1.0);
uniform vec4 glow_color : source_color = vec4(1.0, 0.68, 0.22, 1.0);
uniform float core_energy : hint_range(0.0, 10.0) = 4.2;
uniform float glow_energy : hint_range(0.0, 10.0) = 2.0;
uniform float intensity : hint_range(0.0, 4.0) = 1.1;

float bm_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.x, p.y, p.x) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float bm_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = bm_hash(i);
	float b = bm_hash(i + vec2(1.0, 0.0));
	float c = bm_hash(i + vec2(0.0, 1.0));
	float d = bm_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float bm_fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.55;
	for (int i = 0; i < 3; i++) {
		v += bm_noise(p) * amp;
		p = p * 2.03 + vec2(13.1, 7.7);
		amp *= 0.5;
	}
	return v / 0.9625;
}

float bm_poly(float x, float roll) {
	float i = floor(x);
	float a = bm_hash(vec2(i, roll)) - 0.5;
	float b = bm_hash(vec2(i + 1.0, roll)) - 0.5;
	return mix(a, b, fract(x));
}

void vertex() {
	vec3 p = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (face_camera) {
		// Keep the strip on its long (local X) axis and turn its width toward the camera.
		vec3 centre = (MODELVIEW_MATRIX * vec4(VERTEX.x, 0.0, 0.0, 1.0)).xyz;
		vec3 t = (MODELVIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz;
		bool ortho = PROJECTION_MATRIX[3][3] > 0.5;
		vec3 view_dir = ortho ? vec3(0.0, 0.0, -1.0) : normalize(centre);
		vec3 side = cross(t, view_dir);
		float sl = length(side);
		side = sl > 1e-5 ? side / sl : vec3(0.0, 1.0, 0.0);
		p = centre + side * VERTEX.y * length(MODEL_MATRIX[1].xyz);
	}
	VERTEX = p;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float x = UV.x;
	float v = UV.y * 2.0 - 1.0;
	float tick = floor(TIME * jag_rate);
	float roll = mod(tick, 997.0) * 1.37 + seed * 5.0;
	float jag = bm_poly(x * jag_frequency, roll) * 0.6
		+ bm_poly(x * jag_frequency * 3.3, roll + 41.0) * 0.28
		+ bm_poly(x * jag_frequency * 8.1, roll + 83.0) * 0.12;
	float centre_x = clamp(jag * jag_amount * 2.0, -0.8, 0.8);
	centre_x *= smoothstep(0.0, 0.06, x) * smoothstep(1.0, 0.94, x);
	float pulse = 1.0 + flash * exp(-fract(TIME * jag_rate) * 9.0);
	float d = abs(v - centre_x);
	float n = bm_fbm(vec2(x * noise_scale * 4.0 - TIME * flow_speed, v * 1.3 + seed));
	float d_eff = d / max(1.0 - edge_noise * (n - 0.2), 0.05);
	float core = 1.0 - smoothstep(core_width * 0.45, core_width, d_eff);
	float halo = pow(clamp(1.0 - d_eff, 0.0, 1.0), glow_falloff);
	float body = mix(1.0, 0.45 + 1.1 * n, body_noise);
	float bands = 1.0;
	if (band_strength > 0.0) {
		float b = 0.5 + 0.5 * cos((x / band_spacing - TIME * flow_speed * 0.5) * TAU);
		bands = 1.0 + band_strength * pow(b, 6.0);
	}
	float fade = max(end_fade, 1e-4);
	float head = appear * (1.0 + fade);
	float tail = vanish * (1.0 + fade) - fade;
	float ends = smoothstep(0.0, fade, x) * smoothstep(1.0, 1.0 - fade, x);
	ends *= smoothstep(head, head - fade, x) * smoothstep(tail, tail + fade, x);
	float edge_mask = 1.0 - smoothstep(0.8, 1.0, abs(v));
	vec3 col = core_color.rgb * (core_energy * core) + glow_color.rgb * (glow_energy * halo);
	float alpha_mask = clamp((core + halo * 0.65) * ends * edge_mask, 0.0, 1.0);
	ALBEDO = col * (intensity * pulse * body * bands * ends * edge_mask);
	ALPHA = alpha_mask;
}
