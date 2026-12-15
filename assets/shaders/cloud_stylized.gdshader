shader_type spatial;
render_mode depth_draw_opaque, cull_back, diffuse_lambert, specular_disabled, skip_vertex_transform;

// ==============================================================================
// EXPEDITION HORIZON - STYLIZED LOW-POLY FACETED CLOUD SHADER
// Preserves crisp low-poly facet shading while adding sun silver-lining rim,
// sunset under-lighting, night moonlight/aurora glow, and spherical horizon haze.
// ==============================================================================

uniform vec3 wind_axis = vec3(0.18, 0.96, -0.22);
uniform float wind_drift_angle = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.7, 0.5);
uniform vec3 moon_dir = vec3(-0.4, -0.7, -0.5);
uniform float sun_elevation = 0.7;

uniform vec3 cloud_lit_color : source_color = vec3(0.98, 0.99, 1.0);
uniform vec3 cloud_shadow_color : source_color = vec3(0.58, 0.68, 0.84);
uniform vec3 horizon_haze_color : source_color = vec3(0.68, 0.82, 0.95);
uniform vec3 aurora_glow_color : source_color = vec3(0.14, 0.90, 0.62);

uniform float overcast_factor : hint_range(0.0, 1.0) = 0.0;
uniform float aurora_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float lightning_flash : hint_range(0.0, 1.0) = 0.0;
uniform float fade_start_dist = 1050.0;
uniform float fade_end_dist = 1950.0;

varying vec3 v_world_pos;

void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (abs(wind_drift_angle) > 0.00001) {
		vec3 k = normalize(wind_axis);
		float c = cos(wind_drift_angle);
		float s = sin(wind_drift_angle);
		wpos = wpos * c + cross(k, wpos) * s + k * (dot(k, wpos) * (1.0 - c));
	}
	v_world_pos = wpos;
	VERTEX = (VIEW_MATRIX * vec4(wpos, 1.0)).xyz;
}

void fragment() {
	// Crisp low-poly faceted triangle normal
	vec3 flat_view_n = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
	NORMAL = flat_view_n;

	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(flat_view_n, 0.0)).xyz);
	vec3 radial_up = normalize(v_world_pos);
	vec3 s_dir = normalize(sun_dir);
	vec3 m_dir = normalize(moon_dir);
	vec3 cam_vec = v_world_pos - CAMERA_POSITION_WORLD;
	float dist = length(cam_vec);
	vec3 view_dir = cam_vec / max(dist, 0.001);

	// 1. Day/Night directional wrapping on low-poly cloud facets
	float day_w = smoothstep(-0.06, 0.25, sun_elevation);
	float twilight_w = clamp(1.0 - abs(sun_elevation - 0.02) / 0.24, 0.0, 1.0);
	vec3 active_dir = normalize(mix(m_dir, s_dir, day_w));

	float ndl = dot(world_n, active_dir) * 0.5 + 0.5;
	float top_bias = dot(world_n, radial_up) * 0.5 + 0.5;
	float shade_factor = smoothstep(0.18, 0.90, clamp(mix(top_bias, ndl, 0.65), 0.0, 1.0));

	vec3 base_col = mix(cloud_shadow_color, cloud_lit_color, shade_factor);

	// 2. Forward Mie silver-lining rim when cloud silhouettes near sun
	float forward_sun = pow(max(dot(view_dir, s_dir), 0.0), 7.0);
	float rim_factor = pow(1.0 - abs(dot(flat_view_n, normalize(-VERTEX))), 1.8);
	vec3 rim_tint = mix(vec3(1.0, 0.55, 0.22), vec3(1.0, 0.96, 0.88), smoothstep(0.0, 0.30, sun_elevation));
	float sun_above = smoothstep(-0.14, 0.08, sun_elevation);

	// Subtle internal scatter so sunset clouds glow warm golden/coral and night clouds blend into velvet night
	float internal_boost = (0.06 + 0.16 * day_w + 0.28 * twilight_w) * (0.45 + 0.55 * shade_factor);
	vec3 emission_col = base_col * internal_boost;
	emission_col += rim_tint * forward_sun * (0.38 + 0.65 * rim_factor) * sun_above * (1.0 - overcast_factor * 0.60);

	// Subtle moonlight rim on night clouds
	float forward_moon = pow(max(dot(view_dir, m_dir), 0.0), 8.0);
	emission_col += vec3(0.32, 0.46, 0.70) * forward_moon * (1.0 - day_w) * 0.25 * (1.0 - overcast_factor * 0.7);

	// Aurora under-lighting on Arctic clouds at night (preserving low-poly facet contrast)
	if (aurora_intensity > 0.01) {
		float under_facet = clamp(1.0 - top_bias, 0.0, 1.0);
		float facet_contrast = 0.25 + 0.75 * shade_factor;
		emission_col += aurora_glow_color * aurora_intensity * (0.04 + 0.20 * under_facet) * facet_contrast;
	}

	// Storm sheet lightning flash on clouds
	if (lightning_flash > 0.005) {
		emission_col += vec3(0.75, 0.86, 1.0) * lightning_flash * 0.85;
	}

	// 3. Spherical horizon atmospheric blend so distant clouds dissolve seamlessly into limb mist
	float haze_t = smoothstep(fade_start_dist, fade_end_dist, dist);
	vec3 final_albedo = mix(base_col, horizon_haze_color, haze_t * 0.72);
	emission_col = mix(emission_col, horizon_haze_color * (0.18 + 0.34 * day_w + 0.30 * twilight_w), haze_t * 0.68);

	ALBEDO = final_albedo;
	EMISSION = emission_col;
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
	SPECULAR = 0.03;
}
