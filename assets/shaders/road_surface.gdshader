shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

// ==============================================================================
// EXPEDITION HORIZON - STYLIZED LOW-POLY ROAD SURFACE SHADER
// Renders engineered asphalt highway, scenic gravel byways, muddy rainforest trails,
// rocky mountain passes, and glacial ice highways with crisp markings and low-poly shading.
// ==============================================================================

// Palette Colors
uniform vec3 asphalt_base_color : source_color = vec3(0.18, 0.19, 0.22);
uniform vec3 asphalt_marking_color : source_color = vec3(0.96, 0.92, 0.82);
uniform vec3 asphalt_shoulder_color : source_color = vec3(0.35, 0.32, 0.28);

uniform vec3 gravel_base_color : source_color = vec3(0.72, 0.60, 0.42);
uniform vec3 gravel_rut_color : source_color = vec3(0.58, 0.48, 0.32);

uniform vec3 mud_base_color : source_color = vec3(0.26, 0.17, 0.11);
uniform vec3 mud_rut_color : source_color = vec3(0.16, 0.10, 0.06);

uniform vec3 rocky_base_color : source_color = vec3(0.38, 0.40, 0.44);
uniform vec3 rocky_rut_color : source_color = vec3(0.28, 0.30, 0.34);

uniform vec3 ice_base_color : source_color = vec3(0.88, 0.94, 0.98);
uniform vec3 ice_rut_color : source_color = vec3(0.32, 0.70, 0.92);

uniform float wetness_factor : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_pos;
varying vec2 v_uv;   // x: cross section (0=left, 0.5=center, 1=right), y: longitudinal distance (m)
varying vec4 v_info; // r: surface_type, g: category, b: is_bridge, a: is_junction

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_uv = UV;
	v_info = COLOR;
}

void fragment() {
	// 1. Faceted View Normal
	vec3 flat_view_normal = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
	NORMAL = flat_view_normal;

	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(flat_view_normal, 0.0)).xyz);
	float facet_ao = clamp(world_n.y * 0.30 + 0.70, 0.65, 1.0);

	float u = clamp(v_uv.x, 0.0, 1.0);
	float dist_m = v_uv.y;

	// Surface Type: 0=Mud, 1=Gravel, 2=Rocky, 3=Ice, 4=Asphalt
	float surf_id = v_info.r;
	float is_bridge = v_info.b;
	float is_junction = v_info.a;

	vec3 road_albedo = asphalt_base_color;
	float road_roughness = 0.75;
	float road_specular = 0.15;

	// Road center distance in normalized units (-1 to +1)
	float center_dist = abs(u - 0.5) * 2.0;

	// Tire track ruts (at ~28% and ~72% across the road)
	float rut_dist = min(abs(u - 0.28), abs(u - 0.72));
	float rut_mask = smoothstep(0.12, 0.02, rut_dist);

	// --------------------------------------------------------------------------
	// 4. ENGINEERED HIGHWAY ASPHALT
	// --------------------------------------------------------------------------
	if (surf_id > 3.5 || (is_bridge > 0.5 && surf_id < 0.5)) {
		road_albedo = asphalt_base_color;
		road_roughness = 0.65;
		road_specular = 0.18;

		// Dashed Centerline (3.5m dash, 4.5m gap = 8.0m cycle)
		if (is_junction < 0.5) {
			float dash_cycle = mod(dist_m, 8.0);
			bool is_dash = (dash_cycle < 3.8);
			float center_line_dist = abs(u - 0.5);
			if (center_line_dist < 0.018 && is_dash) {
				road_albedo = asphalt_marking_color;
				road_roughness = 0.55;
			}

			// Solid White Edge Lines (at u = 0.10 and u = 0.90)
			float left_edge_dist = abs(u - 0.12);
			float right_edge_dist = abs(u - 0.88);
			if (min(left_edge_dist, right_edge_dist) < 0.014) {
				road_albedo = asphalt_marking_color;
				road_roughness = 0.55;
			}
		}

		// Gravel / dirt shoulder verge fading on edges (u < 0.08 or u > 0.92)
		if (center_dist > 0.84) {
			float shoulder_t = smoothstep(0.84, 1.0, center_dist);
			road_albedo = mix(road_albedo, asphalt_shoulder_color, shoulder_t * 0.85);
			road_roughness = mix(road_roughness, 0.92, shoulder_t);
		}
	}
	// --------------------------------------------------------------------------
	// 1. COMPACTED GRAVEL ROAD
	// --------------------------------------------------------------------------
	else if (surf_id > 0.5 && surf_id < 1.5) {
		road_albedo = mix(gravel_base_color, gravel_rut_color, rut_mask * 0.45);
		road_roughness = 0.92;
		road_specular = 0.08;

		// Dusty faded edges
		if (center_dist > 0.80) {
			float edge_t = smoothstep(0.80, 1.0, center_dist);
			road_albedo = mix(road_albedo, gravel_base_color * 0.85, edge_t);
		}
	}
	// --------------------------------------------------------------------------
	// 0. MUDDY RAINFOREST TRAIL
	// --------------------------------------------------------------------------
	else if (surf_id < 0.5) {
		road_albedo = mix(mud_base_color, mud_rut_color, rut_mask * 0.70);
		road_roughness = mix(0.70, 0.35, rut_mask);
		road_specular = mix(0.18, 0.40, rut_mask);

		if (center_dist > 0.80) {
			float edge_t = smoothstep(0.80, 1.0, center_dist);
			road_albedo = mix(road_albedo, mud_base_color * 1.15, edge_t);
		}
	}
	// --------------------------------------------------------------------------
	// 2. ROCKY MOUNTAIN PASS
	// --------------------------------------------------------------------------
	else if (surf_id > 1.5 && surf_id < 2.5) {
		road_albedo = mix(rocky_base_color, rocky_rut_color, rut_mask * 0.40);
		road_roughness = 0.94;
		road_specular = 0.06;

		if (center_dist > 0.82) {
			float edge_t = smoothstep(0.82, 1.0, center_dist);
			road_albedo = mix(road_albedo, rocky_base_color * 0.75, edge_t);
		}
	}
	// --------------------------------------------------------------------------
	// 3. GLACIAL ICE HIGHWAY
	// --------------------------------------------------------------------------
	else {
		road_albedo = mix(ice_base_color, ice_rut_color, rut_mask * 0.85);
		road_roughness = mix(0.68, 0.22, rut_mask);
		road_specular = mix(0.25, 0.52, rut_mask);
	}

	// Dynamic wetness (rain)
	if (wetness_factor > 0.01) {
		road_albedo *= (1.0 - wetness_factor * 0.22);
		road_roughness = mix(road_roughness, 0.35, wetness_factor * 0.65);
		road_specular = mix(road_specular, 0.35, wetness_factor * 0.65);
	}

	// Faceted geometric ambient occlusion
	road_albedo *= facet_ao;

	ALBEDO = road_albedo;
	ROUGHNESS = road_roughness;
	SPECULAR = road_specular;
	METALLIC = 0.0;
}
