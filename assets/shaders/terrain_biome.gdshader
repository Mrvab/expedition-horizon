shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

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

uniform vec3 foothills_grass_light : source_color = vec3(0.82, 0.66, 0.28);
uniform vec3 foothills_grass_dark : source_color = vec3(0.60, 0.48, 0.21);
uniform vec3 foothills_meadow : source_color = vec3(0.45, 0.62, 0.24);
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

varying vec3 v_world_pos;
varying vec4 v_biome_weights; // r: jungle, g: mountain, b: glacier, a: foothills
varying vec2 v_hydro_climate; // x: river_factor, y: moisture

float facet_hash(vec3 p) {
	vec3 fp = floor(p * 0.22);
	float h = sin(dot(fp, vec3(12.9898, 78.233, 45.164))) * 43758.5453;
	return fract(abs(h));
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_biome_weights = COLOR;
	v_hydro_climate = UV2;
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

	// --- 2. BIOME COLOR PALETTES ---
	// A. Emerald Rainforest
	vec3 jungle_grass = mix(jungle_grass_dark, jungle_grass_light, clamp(macro_var * 0.5 + 0.5 + f_jit, 0.0, 1.0));
	vec3 jungle_col = mix(jungle_grass, jungle_soil_color, clamp(slope * 8.5 - 0.12, 0.0, 1.0));

	// B. Amber Ridge Foothills & Arid Sandstone Mesas
	float arid_t = clamp((-moist_v + 0.22) * 1.25, 0.0, 1.0);
	vec3 savanna_grass = mix(foothills_grass_dark, foothills_grass_light, clamp(macro_var * 0.55 + 0.5 + f_jit, 0.0, 1.0));
	if (macro_var < -0.25) {
		savanna_grass = mix(savanna_grass, foothills_meadow, clamp((-macro_var - 0.25) * 1.4, 0.0, 0.72));
	}
	vec3 desert_ground = mix(desert_sandstone_dark, desert_sandstone_light, clamp(macro_var * 0.5 + 0.5 + f_jit, 0.0, 1.0));
	vec3 foothills_base = mix(savanna_grass, desert_ground, arid_t * 0.78);
	vec3 foothills_col = mix(foothills_base, desert_sandstone_dark, clamp(slope * 7.5 - 0.06, 0.0, 1.0));

	// C. Mount Boreas (Alpine granite & summit snow clinging to flatter ledges)
	float rock_mix = clamp(macro_var * 0.5 + 0.5 + f_jit, 0.0, 1.0);
	vec3 mtn_rock = mix(mountain_rock_dark, mountain_rock_light, rock_mix);
	float snow_slope_mask = 1.0 - smoothstep(0.08, 0.24, slope);
	float altitude_snow = clamp((altitude - 60.0) / 22.0, 0.0, 1.0) * snow_slope_mask;
	vec3 mountain_col = mix(mtn_rock, mountain_snow_color, altitude_snow);

	// D. Permafrost Glacier (Cyan ice shelves and frosted snow)
	float ice_blend = clamp(sin(unit_pos.x * 28.0 + unit_pos.z * 24.0) * 0.5 + 0.5 + f_jit, 0.0, 1.0);
	vec3 glacier_ice = mix(vec3(0.46, 0.72, 0.88), vec3(0.68, 0.87, 0.96), ice_blend);
	vec3 glacier_col = mix(glacier_ice, glacier_snow_color, clamp(macro_var * 0.45 + 0.62, 0.0, 1.0));

	// Weighted biome blend
	vec3 ground_col = jungle_col * v_biome_weights.r
					+ mountain_col * v_biome_weights.g
					+ glacier_col * v_biome_weights.b
					+ foothills_col * v_biome_weights.a;

	// --- 3. BIOME-SPECIFIC GEOLOGICAL CLIFF STRATA ---
	float cliff_blend = smoothstep(cliff_slope_threshold - 0.015, cliff_slope_threshold + 0.06, slope);
	float strata_band = sin(altitude * 0.30 + macro_var * 1.4);
	float strata_step = smoothstep(-0.35, 0.35, strata_band) * 0.55 + 0.22;

	vec3 mtn_cliff = mix(mountain_rock_dark * 0.90, mountain_rock_light * 0.95, strata_step);
	vec3 sand_cliff = mix(desert_sandstone_dark * 0.92, desert_sandstone_light * 1.02, strata_step);
	vec3 jungle_cliff = mix(vec3(0.24, 0.26, 0.21), vec3(0.35, 0.40, 0.27), strata_step);
	vec3 glacier_cliff = mix(vec3(0.48, 0.68, 0.84), vec3(0.76, 0.89, 0.97), strata_step);

	vec3 cliff_col = jungle_cliff * v_biome_weights.r
				   + mtn_cliff * v_biome_weights.g
				   + glacier_cliff * v_biome_weights.b
				   + sand_cliff * v_biome_weights.a;

	vec3 final_albedo = mix(ground_col, cliff_col, cliff_blend);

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

	// --- 5. DYNAMIC WEATHER WETNESS ---
	float eff_wetness = clamp(wetness_factor + wet_shore * 0.75, 0.0, 1.0);
	if (wetness_factor > 0.01) {
		final_albedo *= (1.0 - wetness_factor * 0.22);
	}

	float rough = 0.90;
	float spec = 0.08;
	if (v_biome_weights.b > 0.3 && cliff_blend < 0.5) {
		rough = mix(rough, 0.34, v_biome_weights.b * 0.65);
		spec = mix(spec, 0.32, v_biome_weights.b * 0.65);
	}
	if (eff_wetness > 0.05) {
		rough = mix(rough, 0.38, eff_wetness * 0.65);
		spec = mix(spec, 0.28, eff_wetness * 0.55);
	}

	ALBEDO = final_albedo;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	SPECULAR = spec;
}
