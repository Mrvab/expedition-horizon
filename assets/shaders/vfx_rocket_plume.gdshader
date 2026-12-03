// RPG Rocket Exhaust Thruster Plume for Godot 4
// Adapted from Procedural Torch Flame (MIT, Copyright 2026 gennai, https://godotshaders.com/shader/torch-flame-shader-fire-on-one-quad/)
// and Jet Thruster End-Edge Fading (CC0, https://godotshaders.com/shader/updated-futuristic-jet-thruster-advanced-end-edge-fading/).
//
// Axial billboard around local +Y axis so the plume streams backward out of the rocket tail
// from any flight pitch/yaw while always facing the camera.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, skip_vertex_transform, shadows_disabled, fog_disabled;

group_uniforms flame;
uniform float width : hint_range(0.2, 1.4) = 0.88;
uniform float turbulence : hint_range(0.0, 2.0) = 0.85;
uniform float breakup : hint_range(0.0, 1.5) = 0.65;
uniform float speed : hint_range(0.0, 12.0) = 6.5;
uniform float seed : hint_range(0.0, 100.0) = 0.0;

group_uniforms look;
uniform vec4 color_cool : source_color = vec4(0.95, 0.22, 0.04, 1.0);
uniform vec4 color_hot : source_color = vec4(1.0, 0.62, 0.14, 1.0);
uniform vec4 color_core : source_color = vec4(1.0, 0.96, 0.78, 1.0);
uniform float intensity : hint_range(0.0, 8.0) = 2.6;
uniform float flicker : hint_range(0.0, 1.0) = 0.22;

float rp_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float rp_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(rp_hash(i), rp_hash(i + vec2(1.0, 0.0)), f.x),
			mix(rp_hash(i + vec2(0.0, 1.0)), rp_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float rp_fbm(vec2 p) {
	float s = 0.0;
	float a = 0.5;
	for (int o = 0; o < 4; o++) {
		s += rp_noise(p) * a;
		p = p * 2.03 + 17.1;
		a *= 0.5;
	}
	return s / 0.9375;
}

vec3 rp_ramp(float h) {
	h = clamp(h, 0.0, 1.0);
	if (h < 0.5) {
		return mix(color_cool.rgb, color_hot.rgb, h * 2.0);
	}
	return mix(color_hot.rgb, color_core.rgb, h * 2.0 - 1.0);
}

void vertex() {
	// Keep the plume aligned along its local +Y axis (tail direction) and rotate width around +Y toward camera.
	vec3 axis_y = normalize((MODELVIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	vec3 centre = (MODELVIEW_MATRIX * vec4(0.0, VERTEX.y, 0.0, 1.0)).xyz;
	bool ortho = PROJECTION_MATRIX[3][3] > 0.5;
	vec3 view_dir = ortho ? vec3(0.0, 0.0, -1.0) : normalize(centre);
	vec3 side = cross(view_dir, axis_y);
	float sl = length(side);
	side = sl > 1e-5 ? side / sl : vec3(1.0, 0.0, 0.0);
	float sx = length(MODEL_MATRIX[0].xyz);
	VERTEX = centre + side * (VERTEX.x * sx);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float x = (UV.x - 0.5) * 2.0;
	// UV.y = 1.0 at nozzle root -> 0.0 at tail tip
	float y = 1.0 - UV.y;
	float t = TIME * speed;
	float s = seed * 1.37;
	float n1 = rp_fbm(vec2(x * 1.4 + s, y * 1.8 - t * 1.4));
	float n2 = rp_fbm(vec2(x * 2.8 + s * 0.5 + 9.0, y * 3.6 - t * 2.4));
	float xw = x + (n1 - 0.5) * 1.15 * y * turbulence + (n2 - 0.5) * 0.32 * y * turbulence;
	float prof = pow(clamp(1.0 - y, 0.0, 1.0), 0.72) * mix(0.65, 1.0, smoothstep(0.0, 0.18, y)) * 0.90 * width;
	float f = 1.0 - abs(xw) / max(prof, 0.001);
	float field = f + (n2 - 0.5) * breakup - y * 0.32;
	float shock_rings = 0.85 + 0.25 * pow(0.5 + 0.5 * cos((y * 4.5 - t * 0.7) * TAU), 4.0);
	float dens = smoothstep(0.0, 0.30, field) * smoothstep(0.0, 0.06, y);
	float heat = clamp(smoothstep(0.0, 0.88, field) * (1.0 - y * 0.72) * shock_rings, 0.0, 1.0);
	float fl = 1.0 - flicker * (0.5 + 0.5 * rp_noise(vec2(t * 9.0 + s, 1.0)));
	ALBEDO = rp_ramp(heat) * intensity * fl;
	ALPHA = clamp(dens, 0.0, 1.0);
}
