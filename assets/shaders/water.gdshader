shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, diffuse_lambert, specular_schlick_ggx;

// ==============================================================================
// EXPEDITION HORIZON - STYLIZED LOW-POLY SPHERICAL FACETED WATER SHADER
// Spherical radial Gerstner ripples, crisp flat triangle facet normals,
// crystal turquoise-to-sapphire gradient, and depth-buffer shoreline foam.
// ==============================================================================

uniform vec3 shallow_color : source_color = vec3(0.16, 0.78, 0.82); // Crystal turquoise
uniform vec3 deep_color : source_color = vec3(0.04, 0.26, 0.48);    // Deep sapphire azure
uniform vec3 foam_color : source_color = vec3(0.96, 0.98, 1.0);     // Crisp white foam

uniform float wave_speed : hint_range(0.1, 4.0) = 1.35;
uniform float wave_height : hint_range(0.02, 0.8) = 0.16;
uniform float wave_scale : hint_range(0.05, 1.0) = 0.28;

uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;

varying vec3 v_world_pos;

float wave_func(vec3 wpos, float time) {
	float w1 = sin(wpos.x * wave_scale + wpos.z * (wave_scale * 0.65) + time * wave_speed);
	float w2 = cos(wpos.z * (wave_scale * 0.90) - wpos.y * (wave_scale * 0.70) - time * (wave_speed * 0.88));
	float w3 = sin((wpos.y + wpos.x) * (wave_scale * 0.55) + time * (wave_speed * 1.15));
	return (w1 * 0.45 + w2 * 0.35 + w3 * 0.20) * wave_height;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 sphere_normal = normalize(v_world_pos);
	float w = wave_func(v_world_pos, TIME);
	VERTEX += sphere_normal * w;
}

void fragment() {
	vec3 flat_normal = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
	NORMAL = flat_normal;

	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	float water_depth = 6.0;

	if (raw_depth > 0.0005) {
		vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
		vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
		if (abs(view.w) > 0.0001) {
			view.xyz /= view.w;
			float depth_distance = -view.z;
			float surface_distance = -VERTEX.z;
			if (depth_distance > surface_distance) {
				water_depth = depth_distance - surface_distance;
			}
		}
	}

	// Crisp stylized shoreline foam ring
	float foam_factor = 0.0;
	if (water_depth < 0.55) {
		float f_raw = 1.0 - (water_depth / 0.55);
		foam_factor = smoothstep(0.18, 0.86, f_raw);
	}

	float depth_mix = clamp(water_depth / 3.8, 0.0, 1.0);
	vec3 water_col = mix(shallow_color, deep_color, depth_mix);
	vec3 final_albedo = mix(water_col, foam_color, foam_factor * 0.88);

	ALBEDO = final_albedo;
	ROUGHNESS = 0.14;
	METALLIC = 0.02;
	SPECULAR = 0.48;
	ALPHA = clamp(0.74 + depth_mix * 0.22 + foam_factor * 0.24, 0.72, 0.96);
}
