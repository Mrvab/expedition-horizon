shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

// ==============================================================================
// EXPEDITION HORIZON - STYLIZED LOW-POLY PLANETARY SPHERICAL TERRAIN SHADER
// Features crisp flat-faceted polygon normals, biome-specific geological strata,
// coastal beach & riverbank transitions, high-altitude snowlines, and spherical AO.
// ==============================================================================

uniform float planet_radius = 3000.0;
uniform float water_level = 14.0;

uniform vec3 jungle_grass_light : source_color = vec3(0.20, 0.64, 0.22);
uniform vec3 jungle_grass_dark : source_color = vec3(0.08, 0.39, 0.14);
uniform vec3 jungle_soil_color : source_color = vec3(0.29, 0.19, 0.12);

uniform vec3 foothills_grass_light : source_color = vec3(0.28, 0.68, 0.22);
uniform vec3 foothills_grass_dark : source_color = vec3(0.14, 0.44, 0.14);
uniform vec3 foothills_meadow : source_color = vec3(0.22, 0.62, 0.19);
uniform vec3 desert_sandstone_light : source_color = vec3(0.84, 0.50, 0.28);
uniform vec3 desert_sandstone_dark : source_color = vec3(0.64, 0.33, 0.19);

uniform vec3 mountain_rock_light : source_color = vec3(0.50, 0.54, 0.60);
uniform vec3 mountain_rock_dark : source_color = vec3(0.27, 0.30, 0.35);
uniform vec3 mountain_snow_color : source_color = vec3(0.95, 0.98, 1.0);

uniform vec3 glacier_ice_light : source_color = vec3(0.32, 0.76, 0.94);
uniform vec3 glacier_ice_dark : source_color = vec3(0.15, 0.49, 0.74);
uniform vec3 glacier_snow_color : source_color = vec3(0.92, 0.96, 1.0);

uniform vec3 beach_sand_color : source_color = vec3(0.88, 0.78, 0.56);
uniform vec3 riverbed_mud_color : source_color = vec3(0.22, 0.16, 0.11);
uniform vec3 alpine_pebble_color : source_color = vec3(0.40, 0.42, 0.46);

// Dynamic Weather & Environment
uniform float wetness_factor : hint_range(0.0, 1.0) = 0.0;
uniform float cliff_slope_threshold = 0.075;

// Per-Tile Persistent Destruction & Tire Displacement Overlay
uniform bool has_deform_tex = false;
uniform sampler2D deform_tex : filter_linear, repeat_disable;
uniform vec2 tile_uv_min = vec2(0.0, 0.0);
uniform vec2 tile_uv_span = vec2(0.015625, 0.015625);

// Per-Tile Persistent Grass Trail Overlay (reuses tile_uv_min / tile_uv_span)
uniform bool has_trail_tex = false;
uniform sampler2D trail_tex : filter_linear, repeat_disable;

// Per-Chunk Baked Zone / Road / Sidewalk / Plaza / Park Mask
uniform bool has_zone_mask = false;
uniform sampler2D zone_mask_tex : filter_linear, repeat_disable;
uniform sampler2D zone_meta_tex : filter_nearest, repeat_disable;
uniform vec2 chunk_uv_min = vec2(0.0, 0.0);
uniform vec2 chunk_uv_span = vec2(0.125, 0.125);

varying vec3 v_world_pos;
varying vec4 v_biome_weights; // r: jungle, g: mountain, b: glacier, a: foothills
varying vec2 v_hydro_climate; // x: river_factor, y: moisture
varying vec2 v_deform_meta;   // x: height_delta_m
varying vec2 v_face_uv;       // Cube-face (u, v) in [-1, 1]

float facet_hash(vec3 p) {
	vec3 fp = floor(p * 0.22);
	float h = sin(dot(fp, vec3(12.9898, 78.233, 45.164))) * 43758.5453;
	return fract(abs(h));
}

float magma_crack_pattern(vec3 p) {
	float c1 = abs(sin(p.x * 0.42 + cos(p.z * 0.37) * 1.6) + cos(p.z * 0.45 - sin(p.y * 0.39) * 1.4));
	float c2 = abs(sin((p.x - p.z) * 0.85 + p.y * 0.55));
	float line1 = 1.0 - smoothstep(0.0, 0.22, c1);
	float line2 = 1.0 - smoothstep(0.0, 0.16, c2);
	return clamp(max(line1, line2 * 0.7), 0.0, 1.0);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_biome_weights = COLOR;
	v_hydro_climate = UV2;
	v_deform_meta = CUSTOM0.xy;
	v_face_uv = UV * 0.25;
}

void fragment() {
	// 1. CRISP LOW-POLY FACETED NORMAL
	vec3 flat_view_normal = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
	NORMAL = flat_view_normal;

	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(flat_view_normal, 0.0)).xyz);
	vec3 planet_up = normalize(v_world_pos);
	float altitude = length(v_world_pos) - planet_radius;

	// Spherical Slope: 0.0 = flat horizontal ground, 1.0 = vertical cliff
	float slope = 1.0 - max(dot(world_n, planet_up), 0.0);

	// Geometric facet AO & subtle per-triangle micro-hue variation
	float facet_ao = clamp(dot(world_n, planet_up) * 0.34 + 0.66, 0.62, 1.0);
	float f_jit = (facet_hash(v_world_pos) - 0.5) * 0.07;

	// Smooth 3D spherical variation
	vec3 unit_pos = planet_up;
	float macro_var = sin(unit_pos.x * 22.0 + unit_pos.z * 14.0) * cos(unit_pos.z * 19.0 - unit_pos.y * 15.0);
	macro_var = clamp(macro_var * 0.85, -1.0, 1.0);

	float river_f = clamp(v_hydro_climate.x, 0.0, 1.0);
	float moist_v = clamp(v_hydro_climate.y, -1.0, 1.0);

	// --- 2. BIOME COLOR PALETTES (compute only contributing biomes per pixel) ---
	vec3 ground_col = vec3(0.0);
	if (v_biome_weights.r > 0.004) {
		vec3 jungle_grass = mix(jungle_grass_dark, jungle_grass_light, clamp(macro_var * 0.5 + 0.5 + f_jit, 0.0, 1.0));
		vec3 jungle_col = mix(jungle_grass, jungle_soil_color, clamp(slope * 8.5 - 0.12, 0.0, 1.0));
		ground_col += jungle_col * v_biome_weights.r;
	}
	float desert_mask = smoothstep(-0.06, -0.34, moist_v) * (1.0 - smoothstep(0.12, 0.45, river_f));
	if (v_biome_weights.a > 0.004) {
		vec3 savanna_grass = mix(foothills_grass_dark, foothills_grass_light, clamp(macro_var * 0.55 + 0.5 + f_jit, 0.0, 1.0));
		if (macro_var < -0.25) {
			savanna_grass = mix(savanna_grass, foothills_meadow, clamp((-macro_var - 0.25) * 1.4, 0.0, 0.72));
		}
		float dune_ripples = sin(v_world_pos.x * 0.36 + sin(v_world_pos.z * 0.14) * 2.2) * 0.5 + 0.5;
		vec3 desert_sand = mix(vec3(0.84, 0.66, 0.40), vec3(0.92, 0.78, 0.52), clamp(dune_ripples * 0.42 + macro_var * 0.25 + 0.30 + f_jit, 0.0, 1.0));
		vec3 desert_mesa = mix(desert_sandstone_dark, desert_sandstone_light, clamp(macro_var * 0.5 + 0.5 + f_jit, 0.0, 1.0));
		vec3 desert_ground = mix(desert_sand, desert_mesa, clamp(slope * 5.2 + smoothstep(32.0, 48.0, altitude) * 0.62, 0.0, 1.0));
		vec3 foothills_base = mix(savanna_grass, desert_ground, desert_mask);
		vec3 foothills_col = mix(foothills_base, desert_sandstone_dark, clamp(slope * 7.5 - 0.06, 0.0, 1.0));
		ground_col += foothills_col * v_biome_weights.a;
	}
	if (v_biome_weights.g > 0.004) {
		float rock_mix = clamp(macro_var * 0.5 + 0.5 + f_jit, 0.0, 1.0);
		vec3 mtn_rock = mix(mountain_rock_dark, mountain_rock_light, rock_mix);
		float snow_slope_mask = 1.0 - smoothstep(0.08, 0.24, slope);
		float altitude_snow = clamp((altitude - 60.0) / 22.0, 0.0, 1.0) * snow_slope_mask;
		vec3 mountain_col = mix(mtn_rock, mountain_snow_color, altitude_snow);
		ground_col += mountain_col * v_biome_weights.g;
	}
	if (v_biome_weights.b > 0.004) {
		float ice_blend = clamp(sin(unit_pos.x * 28.0 + unit_pos.z * 24.0) * 0.5 + 0.5 + f_jit, 0.0, 1.0);
		vec3 glacier_ice = mix(vec3(0.46, 0.72, 0.88), vec3(0.68, 0.87, 0.96), ice_blend);
		vec3 glacier_col = mix(glacier_ice, glacier_snow_color, clamp(macro_var * 0.45 + 0.62, 0.0, 1.0));
		ground_col += glacier_col * v_biome_weights.b;
	}

	// --- 3. BIOME-SPECIFIC GEOLOGICAL CLIFF STRATA ---
	float cliff_blend = smoothstep(cliff_slope_threshold - 0.015, cliff_slope_threshold + 0.06, slope);
	vec3 final_albedo = ground_col;
	if (cliff_blend > 0.004) {
		float strata_band = sin(altitude * 0.30 + macro_var * 1.4);
		float strata_step = smoothstep(-0.35, 0.35, strata_band) * 0.55 + 0.22;
		vec3 cliff_col = vec3(0.0);
		if (v_biome_weights.r > 0.004) {
			cliff_col += mix(vec3(0.24, 0.26, 0.21), vec3(0.35, 0.40, 0.27), strata_step) * v_biome_weights.r;
		}
		if (v_biome_weights.g > 0.004) {
			cliff_col += mix(mountain_rock_dark * 0.90, mountain_rock_light * 0.95, strata_step) * v_biome_weights.g;
		}
		if (v_biome_weights.b > 0.004) {
			cliff_col += mix(vec3(0.48, 0.68, 0.84), vec3(0.76, 0.89, 0.97), strata_step) * v_biome_weights.b;
		}
		if (v_biome_weights.a > 0.004) {
			cliff_col += mix(desert_sandstone_dark * 0.92, desert_sandstone_light * 1.02, strata_step) * v_biome_weights.a;
		}
		final_albedo = mix(ground_col, cliff_col, cliff_blend);
	}

	// --- 4. COASTAL BEACHES, SHORELINES & RIVERBEDS ---
	float shore_band = 1.0 - smoothstep(water_level + 0.3, water_level + 2.6, altitude);
	float underwater_band = 1.0 - smoothstep(water_level - 1.5, water_level + 0.4, altitude);
	vec3 shore_col = mix(beach_sand_color, alpine_pebble_color, clamp(v_biome_weights.g * 1.2, 0.0, 1.0));
	shore_col = mix(shore_col, glacier_ice_light * 0.95, clamp(v_biome_weights.b * 1.3, 0.0, 1.0));
	shore_col = mix(shore_col, riverbed_mud_color, clamp(river_f * 0.85, 0.0, 1.0));

	float flat_shore_mask = (1.0 - cliff_blend * 0.75);
	final_albedo = mix(final_albedo, shore_col * (1.0 + f_jit * 0.6), shore_band * flat_shore_mask);

	// Wet darkened shoreline & riverbed rim
	float wet_shore = clamp(underwater_band + river_f * (1.0 - smoothstep(water_level + 0.2, water_level + 4.5, altitude)) * 0.85, 0.0, 1.0);
	final_albedo *= (1.0 - wet_shore * 0.26);

	// Geometric Facet Ambient Occlusion
	final_albedo *= facet_ao;

	// --- 4B. O(1) BAKED ZONE MASK ROADS, SIDEWALKS, PLAZAS, PARKS & INTER-BIOME HIGHWAYS ---
	float rough = 0.90;
	float spec = 0.08;
	vec3 emissive_out = vec3(0.0);
	if (has_zone_mask) {
		vec2 z_uv = clamp((v_face_uv - chunk_uv_min) / max(chunk_uv_span, vec2(0.00001)), vec2(0.0), vec2(1.0));
		vec2 z_uv_lin = (z_uv * 127.0 + 0.5) / 128.0;
		vec2 z_uv_meta = (floor(z_uv * 127.0 + 0.5) + 0.5) / 128.0;
		vec4 zm = texture(zone_mask_tex, z_uv_lin);
		vec4 zmeta = texture(zone_meta_tex, z_uv_meta);

		const float SDF_ZERO = 127.0 / 255.0;
		const float SDF_SCALE = 12.0 * 255.0 / 254.0;
		float road_sd = (SDF_ZERO - zm.r) * SDF_SCALE;
		float walk_sd = (SDF_ZERO - zm.g) * SDF_SCALE;
		float park_sd = (SDF_ZERO - zm.b) * SDF_SCALE;
		float dash_wave = zm.a;

		float road_class = zmeta.r;     // 0.25 alley, 0.50 secondary/village, 0.75 highway, 1.0 arterial/ring
		float walk_subtype = zmeta.g;   // 0.25 sidewalk, 0.50 park_path, 0.75 plaza, 1.0 crosswalk
		float road_hw = zmeta.b * 8.0;  // road half-width in meters (0 at intersection interior)
		float in_city_flag = zmeta.a;   // >0.5 inside settlement urban zone

		if (road_sd < 2.2 || walk_sd < 0.6 || park_sd < 0.6) {
			float bw_j = v_biome_weights.r;
			float bw_m = v_biome_weights.g;
			float bw_g = v_biome_weights.b;
			float bw_f = v_biome_weights.a;

			// Metric 2D coordinates on sphere surface (undistorted across all 6 cube faces)
			vec3 tri_n = abs(planet_up);
			vec2 mp = (tri_n.y >= tri_n.x && tri_n.y >= tri_n.z) ? v_world_pos.xz : ((tri_n.x >= tri_n.z) ? v_world_pos.yz : v_world_pos.xy);
			float cobble = sin(mp.x * 3.1) * sin(mp.y * 3.1);
			float tile_g = max(smoothstep(0.90, 0.99, abs(sin(mp.x * 1.4))), smoothstep(0.90, 0.99, abs(sin(mp.y * 1.4))));
			float plank = smoothstep(0.82, 0.97, abs(sin((mp.x + mp.y) * 2.4)));
			float grate = step(0.35, abs(sin(mp.x * 5.2) * cos(mp.y * 5.2)));

			// 1. Manicured Park Lawn / Median / Courtyard (B channel)
			if (park_sd < 0.35) {
				float pk_m = 1.0 - smoothstep(-0.25, 0.35, park_sd);
				vec3 lawn_col = vec3(0.14, 0.56, 0.18) * bw_j
							  + vec3(0.42, 0.58, 0.22) * bw_f
							  + vec3(0.18, 0.48, 0.22) * bw_m
							  + vec3(0.58, 0.78, 0.88) * bw_g;
				vec3 rim_col = vec3(0.28, 0.23, 0.16) * bw_j
							 + vec3(0.58, 0.36, 0.22) * bw_f
							 + vec3(0.32, 0.34, 0.38) * bw_m
							 + vec3(0.26, 0.34, 0.42) * bw_g;
				vec3 pk_surf = mix(lawn_col * (0.94 + cobble * 0.06), rim_col, smoothstep(-0.55, -0.05, park_sd));
				final_albedo = mix(final_albedo, pk_surf * facet_ao, pk_m * 0.90);
			}

			// 2. Sidewalk / Shoulder / Park Walkway / Civic Plaza (G channel & road shoulder)
			bool is_plaza = (walk_subtype > 0.62 && walk_subtype < 0.88);
			bool is_park_path = (walk_subtype > 0.38 && walk_subtype <= 0.62);
			float eff_sw_w = (road_class > 0.60 && road_class < 0.84 && in_city_flag < 0.5) ? 1.15 : ((road_class < 0.34) ? 0.55 : 1.75);
			float sw_sd_road = road_sd - eff_sw_w;
			float eff_walk_sd = min(walk_sd, sw_sd_road);
			if (eff_walk_sd < 0.28 && road_sd > -0.25) {
				float wk_m = 1.0 - smoothstep(-0.20, 0.25, eff_walk_sd);
				if (is_plaza && walk_sd < 0.25) {
					float pl_m = 1.0 - smoothstep(-0.20, 0.25, walk_sd);
					float ring_pat = smoothstep(0.86, 0.98, abs(sin((mp.x * 0.25 + mp.y * 0.25) * 3.1)));
					vec3 pl_j = mix(vec3(0.34, 0.35, 0.31), vec3(0.22, 0.28, 0.19), max(tile_g, ring_pat) * 0.55);
					vec3 pl_f = mix(vec3(0.72, 0.54, 0.36), vec3(0.54, 0.36, 0.22), max(tile_g, ring_pat) * 0.65);
					vec3 pl_m_c = mix(vec3(0.36, 0.39, 0.44), vec3(0.24, 0.26, 0.30), max(tile_g, ring_pat) * 0.65);
					vec3 pl_g = mix(vec3(0.36, 0.44, 0.52), vec3(0.20, 0.62, 0.80), ring_pat * 0.45 + tile_g * 0.25);
					vec3 pl_col = pl_j * bw_j + pl_f * bw_f + pl_m_c * bw_m + pl_g * bw_g;
					final_albedo = mix(final_albedo, pl_col * facet_ao, pl_m * 0.96);
					rough = mix(rough, mix(0.82, 0.55, bw_g), pl_m);
					spec = mix(spec, mix(0.12, 0.28, bw_g), pl_m);
				} else if (is_park_path && walk_sd < 0.22) {
					float pp_m = 1.0 - smoothstep(-0.18, 0.20, walk_sd);
					vec3 pp_col = (vec3(0.52, 0.46, 0.37) * bw_j
								 + vec3(0.68, 0.48, 0.30) * bw_f
								 + vec3(0.38, 0.39, 0.42) * bw_m
								 + vec3(0.32, 0.38, 0.45) * bw_g) * (0.94 + cobble * 0.06);
					final_albedo = mix(final_albedo, pp_col * facet_ao, pp_m * 0.94);
					rough = mix(rough, 0.84, pp_m);
				} else {
					vec3 sw_j = mix(vec3(0.38, 0.27, 0.17), vec3(0.26, 0.18, 0.11), plank);
					vec3 sw_f = mix(vec3(0.76, 0.60, 0.42), vec3(0.60, 0.45, 0.30), tile_g);
					vec3 sw_m = mix(vec3(0.42, 0.44, 0.48), vec3(0.28, 0.24, 0.20), plank);
					vec3 sw_g = mix(vec3(0.44, 0.50, 0.58), vec3(0.28, 0.34, 0.42), tile_g);
					vec3 sw_col = sw_j * bw_j + sw_f * bw_f + sw_m * bw_m + sw_g * bw_g;
					float sw_alpha = (in_city_flag < 0.5 && road_class > 0.60 && road_class < 0.84) ? 0.68 : 0.92;
					final_albedo = mix(final_albedo, sw_col * facet_ao, wk_m * sw_alpha);
					rough = mix(rough, 0.86, wk_m);
				}
			}

			// 3. Roads, Arterials, Alleys & Inter-Biome Highways (R channel)
			if (road_sd < 0.25) {
				float rd_m = 1.0 - smoothstep(-0.22, 0.25, road_sd);
				float curb = smoothstep(-0.42, -0.04, road_sd);
				bool is_alley = (road_class > 0.12 && road_class < 0.35);
				bool is_major = (road_class >= 0.62);
				bool has_center = is_major && (road_hw > 0.4);
				float center_dist = abs(road_sd + road_hw);
				float center_dash = has_center ? ((1.0 - smoothstep(0.08, 0.17, center_dist)) * smoothstep(0.42, 0.58, dash_wave)) : 0.0;
				float edge_stripe = (is_major && road_hw > 0.4) ? (1.0 - smoothstep(0.04, 0.11, abs(road_sd + 0.48))) : 0.0;
				float crosswalk_bars = (walk_subtype > 0.88 && road_sd < -0.35) ? smoothstep(0.25, 0.55, abs(sin(road_sd * 2.9))) : 0.0;

				vec3 rd_col = vec3(0.0);
				if (bw_j > 0.004) {
					vec3 base_j = mix(vec3(0.24, 0.23, 0.21), vec3(0.30, 0.28, 0.25), clamp(cobble * 0.5 + 0.5, 0.0, 1.0));
					if (is_alley) base_j *= 0.88;
					vec3 rd_j = mix(base_j, vec3(0.19, 0.31, 0.16), curb * 0.55);
					rd_j = mix(rd_j, vec3(0.62, 0.58, 0.45), max(center_dash * 0.58, edge_stripe * 0.35));
					rd_col += rd_j * bw_j;
				}
				if (bw_f > 0.004) {
					float rut_dist = abs(abs(road_sd + max(road_hw, 3.2)) - 1.35);
					float ruts = smoothstep(0.55, 0.0, rut_dist);
					vec3 base_f = mix(vec3(0.54, 0.35, 0.22), vec3(0.43, 0.27, 0.16), ruts * 0.65 + clamp(cobble * 0.2, -0.2, 0.2));
					vec3 rd_f = mix(base_f, vec3(0.68, 0.48, 0.30), curb * 0.55);
					rd_f = mix(rd_f, vec3(0.86, 0.72, 0.48), max(center_dash * 0.52, edge_stripe * 0.30));
					rd_col += rd_f * bw_f;
				}
				if (bw_m > 0.004) {
					vec3 base_m = mix(vec3(0.20, 0.22, 0.25), vec3(0.28, 0.30, 0.34), clamp(cobble * 0.45 + 0.5, 0.0, 1.0));
					vec3 rd_m_col = mix(base_m, vec3(0.66, 0.72, 0.78), curb * 0.48);
					rd_m_col = mix(rd_m_col, vec3(0.78, 0.72, 0.44), max(center_dash * 0.65, edge_stripe * 0.38));
					rd_col += rd_m_col * bw_m;
				}
				float heat_strip = 0.0;
				if (bw_g > 0.004) {
					vec3 base_g = mix(vec3(0.16, 0.19, 0.24), vec3(0.24, 0.29, 0.35), grate * 0.55);
					heat_strip = smoothstep(-0.36, -0.14, road_sd) * (1.0 - smoothstep(-0.14, 0.02, road_sd));
					vec3 rd_g = mix(base_g, vec3(0.28, 0.75, 0.92), heat_strip * 0.75);
					rd_g = mix(rd_g, vec3(0.88, 0.68, 0.28), max(center_dash * 0.70, edge_stripe * 0.40));
					rd_col += rd_g * bw_g;
				}
				if (crosswalk_bars > 0.05) {
					vec3 cw_col = mix(vec3(0.84, 0.83, 0.78), vec3(0.55, 0.88, 0.98), bw_g * 0.45);
					rd_col = mix(rd_col, cw_col, crosswalk_bars * 0.68);
				}

				final_albedo = mix(final_albedo, rd_col * facet_ao, rd_m * 0.96);
				emissive_out += vec3(0.18, 0.68, 0.92) * heat_strip * 0.45 * rd_m * bw_g;
				float target_rough = 0.86 * bw_j + 0.88 * bw_f + 0.64 * bw_m + 0.58 * bw_g;
				float target_spec = 0.12 * bw_j + 0.10 * bw_f + 0.22 * bw_m + 0.26 * bw_g;
				rough = mix(rough, target_rough, rd_m);
				spec = mix(spec, target_spec, rd_m);
			}
		}
	}

	// --- 5. PERSISTENT EXCAVATION STRATA, MAGMA BEDROCK & TIRE TRACK DISPLACEMENT ---
	float delta_h = v_deform_meta.x;

	// Subsurface geological strata exposed in craters
	if (delta_h < -0.06) {
		float excav_t = smoothstep(0.06, 0.95, -delta_h);
		float deep_t = smoothstep(3.0, 18.0, -delta_h);
		float strata_sub = smoothstep(-0.4, 0.4, sin(altitude * 0.72 + macro_var * 2.2)) * 0.35 + 0.35;
		vec3 subsoil_col = jungle_soil_color * v_biome_weights.r
						 + mountain_rock_dark * v_biome_weights.g
						 + glacier_ice_dark * v_biome_weights.b
						 + desert_sandstone_dark * v_biome_weights.a;
		subsoil_col = mix(subsoil_col, vec3(0.24, 0.22, 0.21) * (0.75 + strata_sub * 0.5), deep_t);
		vec3 basalt_col = vec3(0.11, 0.11, 0.13) * (0.8 + strata_sub * 0.4);
		float basalt_t = smoothstep(20.0, 48.0, -delta_h);
		vec3 crater_rock = mix(subsoil_col, basalt_col, basalt_t);
		final_albedo = mix(final_albedo, crater_rock * facet_ao, excav_t * 0.78);
		rough = mix(rough, 0.96, excav_t);
	}

	// Deep crust magma fissures near planetary bedrock limit (-68m)
	float bedrock_heat = max(smoothstep(44.0, 64.0, -altitude), smoothstep(42.0, 62.0, -delta_h));
	if (bedrock_heat > 0.02) {
		float cracks = magma_crack_pattern(v_world_pos);
		vec3 magma_glow = mix(vec3(0.85, 0.18, 0.02), vec3(1.0, 0.58, 0.12), cracks);
		final_albedo = mix(final_albedo, vec3(0.07, 0.06, 0.06), bedrock_heat * 0.85);
		emissive_out = magma_glow * cracks * bedrock_heat * 1.85;
	}

	// Sub-meter tire rut / lateral berm / blast scorch texture overlay + normal perturbation
	float extra_wet = 0.0;
	if (has_deform_tex) {
		vec2 t_uv = clamp((v_face_uv - tile_uv_min) / max(tile_uv_span, vec2(0.00001)), vec2(0.0), vec2(1.0));
		vec4 def = texture(deform_tex, t_uv);
		float rut = def.r;
		float berm = def.g;
		float scorch = def.b;
		float churn = def.a;

		if (rut > 0.01 || berm > 0.01 || scorch > 0.01 || churn > 0.01) {
			float step_uv = 1.0 / 128.0;
			vec4 d_r = texture(deform_tex, clamp(t_uv + vec2(step_uv, 0.0), vec2(0.0), vec2(1.0)));
			vec4 d_l = texture(deform_tex, clamp(t_uv - vec2(step_uv, 0.0), vec2(0.0), vec2(1.0)));
			vec4 d_u = texture(deform_tex, clamp(t_uv + vec2(0.0, step_uv), vec2(0.0), vec2(1.0)));
			vec4 d_d = texture(deform_tex, clamp(t_uv - vec2(0.0, step_uv), vec2(0.0), vec2(1.0)));

			float h_r = d_r.g * 0.22 - d_r.r * 0.46;
			float h_l = d_l.g * 0.22 - d_l.r * 0.46;
			float h_u = d_u.g * 0.22 - d_u.r * 0.46;
			float h_d = d_d.g * 0.22 - d_d.r * 0.46;
			vec2 grad_uv = vec2(h_l - h_r, h_d - h_u) * 1.15;

			vec2 duv_dx = dFdx(t_uv);
			vec2 duv_dy = dFdy(t_uv);
			float det = duv_dx.x * duv_dy.y - duv_dx.y * duv_dy.x;
			if (abs(det) > 1e-8) {
				vec3 dp_dx = dFdx(VERTEX);
				vec3 dp_dy = dFdy(VERTEX);
				vec3 tan_u_v = (dp_dx * duv_dy.y - dp_dy * duv_dx.y) / det;
				vec3 tan_v_v = (-dp_dx * duv_dy.x + dp_dy * duv_dx.x) / det;
				tan_u_v = tan_u_v - flat_view_normal * dot(tan_u_v, flat_view_normal);
				tan_v_v = tan_v_v - flat_view_normal * dot(tan_v_v, flat_view_normal);
				float lu = length(tan_u_v);
				float lv = length(tan_v_v);
				if (lu > 1e-5 && lv > 1e-5) {
					vec3 pert_n = flat_view_normal + (tan_u_v / lu) * grad_uv.x + (tan_v_v / lv) * grad_uv.y;
					NORMAL = normalize(pert_n);
				}
			}

			vec3 churn_col = jungle_soil_color * v_biome_weights.r
						   + alpine_pebble_color * v_biome_weights.g
						   + vec3(0.56, 0.74, 0.86) * v_biome_weights.b
						   + desert_sandstone_dark * v_biome_weights.a;

			// Packed tread tracks & subtle recessed rut shading
			final_albedo = mix(final_albedo, churn_col * facet_ao, clamp(churn * 0.32 + rut * 0.20, 0.0, 0.48));
			final_albedo *= (1.0 - rut * 0.16);

			// Subtle displaced loose soil/snow edges along heavy tire ruts
			vec3 berm_col = mix(churn_col, final_albedo * 1.08, 0.50);
			final_albedo = mix(final_albedo, berm_col, clamp(berm * 0.24, 0.0, 0.32));

			// Blast soot & burnt rubber skid marks
			final_albedo = mix(final_albedo, vec3(0.06, 0.055, 0.05), clamp(scorch * 0.60, 0.0, 0.66));
			extra_wet = clamp(rut * 0.12 * v_biome_weights.r, 0.0, 0.16);
			rough = mix(rough, 0.94, scorch * 0.7);
		}
	}

	// Persistent grass trail / worn dirt desire path overlay (visible out to 210m+ on subtiles)
	if (has_trail_tex && cliff_blend < 0.62) {
		vec2 tr_uv = clamp((v_face_uv - tile_uv_min) / max(tile_uv_span, vec2(0.00001)), vec2(0.0), vec2(1.0));
		vec2 tr_uv_lin = (tr_uv * 127.0 + 0.5) / 128.0;
		vec4 tr = texture(trail_tex, tr_uv_lin);
		float tr_trample = tr.b;
		float tr_wear = tr.a;
		if (tr_trample > 0.02 || tr_wear > 0.02) {
			vec3 trail_soil = jungle_soil_color * v_biome_weights.r
							+ alpine_pebble_color * v_biome_weights.g
							+ vec3(0.48, 0.62, 0.72) * v_biome_weights.b
							+ mix(vec3(0.34, 0.24, 0.14), vec3(0.70, 0.52, 0.30), desert_mask) * v_biome_weights.a;
			vec3 bruised_col = final_albedo * vec3(0.76, 0.72, 0.50);
			float tr_mask = clamp(1.0 - cliff_blend * 1.4, 0.0, 1.0);
			final_albedo = mix(final_albedo, bruised_col, clamp(tr_trample * 0.52, 0.0, 0.58) * tr_mask);
			final_albedo = mix(final_albedo, trail_soil * facet_ao, clamp(smoothstep(0.08, 0.76, tr_wear) * 0.88, 0.0, 0.90) * tr_mask);
			rough = mix(rough, 0.95, clamp(tr_wear * 0.88, 0.0, 0.88) * tr_mask);
		}
	}

	// --- 6. DYNAMIC WEATHER WETNESS ---
	float eff_wetness = clamp(wetness_factor + wet_shore * 0.75 + extra_wet, 0.0, 1.0);
	if (wetness_factor > 0.01) {
		final_albedo *= (1.0 - wetness_factor * 0.22);
	}

	if (v_biome_weights.b > 0.3 && cliff_blend < 0.5) {
		rough = mix(rough, 0.34, v_biome_weights.b * 0.65);
		spec = mix(spec, 0.32, v_biome_weights.b * 0.65);
	}
	if (eff_wetness > 0.05) {
		rough = mix(rough, 0.38, eff_wetness * 0.65);
		spec = mix(spec, 0.28, eff_wetness * 0.55);
	}

	ALBEDO = final_albedo;
	EMISSION = emissive_out;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	SPECULAR = spec;
}
