// Stylized Volumetric-Look Billboard Smoke & Blast Plume Shader for Godot 4
// Inspired by GodotShaders CC0 Stylized Smoke (https://godotshaders.com/shader/stylized-smoke-shader/)
// and sin-free procedural FBM hashes (MIT pattern). Zero external texture dependencies.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

group_uniforms anim;
uniform float progress : hint_range(0.0, 1.0) = 0.25;
uniform float seed : hint_range(0.0, 100.0) = 0.0;
uniform float swirl_speed : hint_range(0.0, 3.0) = 0.65;

group_uniforms look;
uniform vec4 smoke_color : source_color = vec4(0.32, 0.30, 0.28, 0.82);
uniform vec4 shadow_color : source_color = vec4(0.14, 0.13, 0.13, 0.85);
uniform vec4 ember_color : source_color = vec4(1.0, 0.45, 0.10, 1.0);
uniform float ember_glow : hint_range(0.0, 3.0) = 0.35;
uniform float density : hint_range(0.0, 2.0) = 1.05;

float sm_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float sm_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(sm_hash(i), sm_hash(i + vec2(1.0, 0.0)), f.x),
			mix(sm_hash(i + vec2(0.0, 1.0)), sm_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float sm_fbm(vec2 p) {
	float s = 0.0;
	float a = 0.55;
	for (int o = 0; o < 4; o++) {
		s += sm_noise(p) * a;
		p = p * 2.04 + vec2(11.7, 5.3);
		a *= 0.5;
	}
	return s / 0.9625;
}

void vertex() {
	// Full camera-facing billboard preserving node scale.
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	float sz = length(MODEL_MATRIX[2].xyz);
	mat4 bb = mat4(
		MAIN_CAM_INV_VIEW_MATRIX[0] * sx,
		MAIN_CAM_INV_VIEW_MATRIX[1] * sy,
		MAIN_CAM_INV_VIEW_MATRIX[2] * sz,
		MODEL_MATRIX[3]
	);
	MODELVIEW_MATRIX = VIEW_MATRIX * bb;
}

void fragment() {
	vec2 q = (UV - 0.5) * 2.0;
	float r = length(q);
	float ang = seed * 2.13 + progress * swirl_speed;
	mat2 rot = mat2(vec2(cos(ang), -sin(ang)), vec2(sin(ang), cos(ang)));
	vec2 p = rot * q;

	float n1 = sm_fbm(p * 2.2 + vec2(seed * 3.7, -TIME * 0.45));
	float n2 = sm_noise(p * 5.2 - vec2(TIME * 0.6, seed * 1.9));
	float field = n1 * 0.72 + n2 * 0.28;

	// Soft circular billow with organic noise-dissolving edges as progress approaches 1.
	float radial_mask = 1.0 - smoothstep(0.32, 0.98, r + (field - 0.5) * 0.42);
	float dissolve = smoothstep(progress * 0.95 - 0.15, progress * 0.95 + 0.18, field + 0.14);
	float life_fade = smoothstep(0.0, 0.08, progress) * (1.0 - smoothstep(0.62, 1.0, progress));

	// Subtle top-lit volumetric shading across the puff.
	float top_shade = clamp(0.55 + q.y * 0.35 + (n1 - 0.5) * 0.35, 0.0, 1.0);
	vec3 base_col = mix(shadow_color.rgb, smoke_color.rgb, top_shade);

	// Optional hot ember core early in smoke puff lifetime.
	float hot_t = (1.0 - smoothstep(0.0, 0.42, progress)) * exp(-r * r * 3.0) * ember_glow;
	vec3 final_col = mix(base_col, ember_color.rgb * 1.4, clamp(hot_t, 0.0, 1.0));

	float alpha = radial_mask * dissolve * life_fade * smoke_color.a * density;
	ALBEDO = final_col;
	ALPHA = clamp(alpha, 0.0, 0.92);
}
