shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

// ==============================================================================
// EXPEDITION HORIZON - SKETCHFAB SPHERICAL WIND GRASS SHADER
// Alpha-cutout foliage rendering with spherical tangent-plane wind sway,
// double-sided foliage normals, and 4-biome seasonal tint blending.
// ==============================================================================

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;

uniform vec3 grass_tip_color : source_color = vec3(0.46, 0.86, 0.28);
uniform vec3 dry_grass_tip_color : source_color = vec3(0.92, 0.74, 0.30);
uniform vec3 alpine_grass_tip_color : source_color = vec3(0.38, 0.70, 0.54);
uniform vec3 frost_grass_tip_color : source_color = vec3(0.68, 0.86, 0.94);

uniform float wind_speed : hint_range(0.5, 6.0) = 2.4;
uniform float wind_strength : hint_range(0.05, 0.8) = 0.16;
uniform vec3 wind_direction = vec3(0.85, 0.0, 0.52);

varying vec3 v_world_pos;
varying float v_height_factor;
varying vec4 v_instance_color;
varying vec2 v_uv;

void vertex() {
	v_instance_color = COLOR;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_height_factor = clamp(VERTEX.y / 0.58, 0.0, 1.0);
	v_uv = UV;

	if (v_height_factor > 0.10) {
		float phase = dot(v_world_pos, vec3(0.65, 0.42, 0.53));
		float wave1 = sin(TIME * wind_speed + phase);
		float wave2 = cos(TIME * (wind_speed * 0.78) + v_world_pos.x * 0.35 - v_world_pos.z * 0.72);
		float gust = sin(TIME * 0.38 + v_world_pos.x * 0.09) * 0.35 + 0.65;

		float sway = (wave1 * 0.65 + wave2 * 0.35) * wind_strength * gust * v_height_factor;
		VERTEX.x += wind_direction.x * sway;
		VERTEX.z += wind_direction.z * sway;
		VERTEX.y -= abs(sway) * 0.10;
	}
}

void fragment() {
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}

	vec4 tex = texture(albedo_tex, v_uv);

	vec3 biome_tint = mix(grass_tip_color, dry_grass_tip_color, v_instance_color.a);
	biome_tint = mix(biome_tint, alpine_grass_tip_color, v_instance_color.g);
	biome_tint = mix(biome_tint, frost_grass_tip_color, v_instance_color.b);

	float blade_luma = dot(tex.rgb, vec3(0.30, 0.60, 0.10));
	float blade_shade = clamp(blade_luma * 3.4 + 0.34, 0.40, 1.30);
	vec3 tinted = mix(biome_tint * blade_shade, tex.rgb * biome_tint * 3.2, 0.35);
	ALBEDO = clamp(tinted, vec3(0.0), vec3(1.0));
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = 0.42;
	ROUGHNESS = 0.84;
	SPECULAR = 0.06;
}
