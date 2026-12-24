shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

// ==============================================================================
// EXPEDITION HORIZON - OPAQUE LUSH DEFORMABLE GRASS SHADER
// Designed for Intel Iris Xe (zero alpha discard / zero fragment texture reads):
// - Preserves hardware Early-Z / Hi-Z culling
// - Smooth arched blade bending along persistent Cube-Sphere trail direction
// - Multi-day/week wear thinning & soil-path browning matching terrain shader
// - Instant elastic parting for player & active muscle car (LOD0 only)
// - Cohesive lush green palette across Rainforest, Foothills, and Parks
// ==============================================================================

uniform bool has_trail_tex = false;
uniform sampler2D trail_tex : filter_linear, repeat_disable;

uniform vec3 tile_tan_u = vec3(1.0, 0.0, 0.0);
uniform vec3 tile_tan_v = vec3(0.0, 0.0, 1.0);
uniform vec3 tile_up = vec3(0.0, 1.0, 0.0);

uniform float wind_speed : hint_range(0.5, 6.0) = 2.15;
uniform float wind_strength : hint_range(0.02, 0.6) = 0.14;
uniform float density_compensation : hint_range(1.0, 1.45) = 1.0;

uniform float fade_start_dist = 64.0;
uniform float fade_end_dist = 86.0;

uniform bool enable_live_push = false;
uniform vec3 player_pos = vec3(0.0, -9999.0, 0.0);
uniform vec3 car_pos = vec3(0.0, -9999.0, 0.0);
uniform vec3 car_fwd = vec3(0.0, 0.0, -1.0);
uniform vec3 car_right = vec3(1.0, 0.0, 0.0);
uniform vec2 car_half_ext = vec2(1.12, 2.52);

uniform vec3 sun_dir_approx = vec3(0.45, 0.80, 0.35);

// Lush natural emerald green palettes harmonized with terrain_biome.gdshader
uniform vec3 jungle_root_color : source_color = vec3(0.055, 0.23, 0.075);
uniform vec3 jungle_tip_color : source_color = vec3(0.24, 0.56, 0.16);

uniform vec3 foothills_root_color : source_color = vec3(0.07, 0.26, 0.07);
uniform vec3 foothills_tip_color : source_color = vec3(0.30, 0.62, 0.18);

uniform vec3 alpine_root_color : source_color = vec3(0.055, 0.21, 0.085);
uniform vec3 alpine_tip_color : source_color = vec3(0.23, 0.50, 0.21);

uniform vec3 park_root_color : source_color = vec3(0.05, 0.25, 0.08);
uniform vec3 park_tip_color : source_color = vec3(0.22, 0.58, 0.17);

uniform vec3 trampled_tint : source_color = vec3(0.28, 0.34, 0.12);
uniform vec3 worn_path_tint : source_color = vec3(0.27, 0.19, 0.11);

varying vec4 v_biome_weights;
varying vec3 v_trail_meta;   // x: trample, y: wear, z: blade_t
varying vec3 v_inst_meta;    // x: rand_var, y: park_flag, z: blade_shade
varying vec3 v_up_view;
varying float v_backlit;

void vertex() {
	// UV.x stores side/center blade shading offset [0..1]; UV.y stores root-to-tip height [0..1]
	float blade_t = clamp(UV.y, 0.0, 1.0);
	float blade_shade = clamp(UV.x, 0.0, 1.0);

	v_biome_weights = COLOR;
	vec4 inst_custom = INSTANCE_CUSTOM;
	vec2 tile_lu = inst_custom.xy;
	float rand_var = inst_custom.z;
	float park_flag = inst_custom.w;

	vec3 origin_w = MODEL_MATRIX[3].xyz;
	float cam_dist = length(origin_w - CAMERA_POSITION_WORLD);
	float dist_fade = 1.0 - smoothstep(fade_start_dist, fade_end_dist, cam_dist);

	// Sample persistent trail deformation map (mip 0, single fetch per vertex)
	vec2 bend_uv = vec2(0.0);
	float trample = 0.0;
	float wear = 0.0;
	if (has_trail_tex) {
		vec2 t_uv = (tile_lu * 127.0 + 0.5) / 128.0;
		vec4 tr = textureLod(trail_tex, t_uv, 0.0);
		bend_uv = tr.rg * 2.0 - 1.0;
		trample = tr.b;
		wear = tr.a;
	}

	// Heavily worn desire paths shorten blades smoothly and open bare soil above wear ~0.68
	float wear_h = mix(1.0, 0.14, smoothstep(0.08, 0.72, wear));
	float wear_vis = 1.0 - smoothstep(0.68, 0.90, wear);
	float final_scale_y = wear_h * wear_vis * dist_fade;

	// Subtle horizontal widening when adaptive FPS guard reduces instance count
	vec3 local_v = VERTEX;
	local_v.x *= density_compensation;
	local_v.z *= density_compensation;

	if (final_scale_y <= 0.004) {
		VERTEX = vec3(0.0);
		v_trail_meta = vec3(trample, wear, 0.0);
		v_inst_meta = vec3(rand_var, park_flag, blade_shade);
		v_up_view = normalize((VIEW_MATRIX * vec4(tile_up, 0.0)).xyz);
		v_backlit = 0.0;
	} else {
		float orig_h = max(local_v.y, 0.0);
		local_v.y = orig_h * final_scale_y;

		// Basis vectors for fast world->local tangent projection (handles clump scaling cleanly)
		vec3 col0 = MODEL_MATRIX[0].xyz;
		vec3 col1 = MODEL_MATRIX[1].xyz;
		vec3 col2 = MODEL_MATRIX[2].xyz;
		float sx = max(length(col0), 0.001);
		float sy = max(length(col1), 0.001);
		float sz = max(length(col2), 0.001);
		vec3 bx = col0 / sx;
		vec3 by = col1 / sy;
		vec3 bz = col2 / sz;

		float scaled_h = local_v.y * sy;

		// Combine persistent trail bend & live player/car push in world tangent space
		vec3 total_bend_dir = vec3(0.0);
		float total_flat = trample;

		float b_len_sq = dot(bend_uv, bend_uv);
		if (trample > 0.01) {
			if (b_len_sq > 0.0009) {
				total_bend_dir = normalize(tile_tan_u * bend_uv.x + tile_tan_v * bend_uv.y) * trample;
			} else {
				// Fallback outward splay when trampled with zero directional velocity (e.g. blast/spawn)
				vec2 rad_fb = vec2(cos(rand_var * 6.28318), sin(rand_var * 6.28318));
				total_bend_dir = (tile_tan_u * rad_fb.x + tile_tan_v * rad_fb.y) * trample * 0.65;
			}
		}

		// Instant elastic contact push (LOD0 near grass only)
		if (enable_live_push && blade_t > 0.04) {
			vec3 dp = origin_w - player_pos;
			float dp_up = abs(dot(dp, tile_up));
			if (dp_up < 2.2) {
				vec3 dp_t = dp - tile_up * dot(dp, tile_up);
				float dp_d2 = dot(dp_t, dp_t);
				if (dp_d2 < 1.15) {
					float d = sqrt(dp_d2);
					float p_push = (1.0 - smoothstep(0.18, 1.07, d)) * 0.92;
					vec3 p_dir = (d > 0.04) ? (dp_t / d) : bx;
					total_bend_dir += p_dir * p_push;
					total_flat = max(total_flat, p_push);
				}
			}

			vec3 dc = origin_w - car_pos;
			float dc_up = abs(dot(dc, tile_up));
			if (dc_up < 2.4 && dot(dc, dc) < 18.0) {
				float lx = dot(dc, car_right);
				float lz = dot(dc, car_fwd);
				float ex = max(abs(lx) - car_half_ext.x, 0.0);
				float ez = max(abs(lz) - car_half_ext.y, 0.0);
				float box_d = sqrt(ex * ex + ez * ez);
				if (box_d < 0.72) {
					float c_push = (1.0 - smoothstep(0.0, 0.72, box_d)) * 0.98;
					vec3 c_dir = (abs(lx) > 0.05) ? (car_right * sign(lx)) : car_fwd;
					total_bend_dir += c_dir * c_push * 1.15;
					total_flat = max(total_flat, c_push);
				}
			}
		}

		total_flat = clamp(total_flat, 0.0, 1.0);
		vec3 disp_w = vec3(0.0);

		// Arc-preserving bend toward flattened direction (keeps roots strictly grounded!)
		if (total_flat > 0.005 && blade_t > 0.02) {
			float bend_len = length(total_bend_dir);
			vec3 bend_n = (bend_len > 0.001) ? (total_bend_dir / bend_len) : bx;
			float theta = total_flat * 1.48 * pow(blade_t, 0.82);
			disp_w += bend_n * (sin(theta) * scaled_h);
			disp_w -= tile_up * ((1.0 - cos(theta)) * scaled_h);
		}

		// Cohesive rolling meadow wind wave (suppressed smoothly while trampled down)
		float wind_mask = (1.0 - total_flat * 0.90) * dist_fade;
		if (wind_mask > 0.02 && blade_t > 0.06) {
			float gust_phase = dot(origin_w, vec3(0.11, 0.06, 0.09)) + TIME * 0.65;
			float gust = sin(gust_phase) * 0.42 + 0.58;
			float phase = dot(origin_w, vec3(0.55, 0.31, 0.47)) + rand_var * 3.1;
			float wave = sin(TIME * wind_speed + phase) * 0.68 + cos(TIME * wind_speed * 0.73 + phase * 1.4) * 0.32;
			float sway = wave * wind_strength * gust * wind_mask * (blade_t * blade_t);
			disp_w += (tile_tan_u * 0.82 + tile_tan_v * 0.57) * sway;
			disp_w -= tile_up * abs(sway) * 0.14;
		}

		local_v.x += dot(disp_w, bx) / sx;
		local_v.y += dot(disp_w, by) / sy;
		local_v.z += dot(disp_w, bz) / sz;

		VERTEX = local_v;
		v_trail_meta = vec3(total_flat, wear, blade_t);
		v_inst_meta = vec3(rand_var, park_flag, blade_shade);
		v_up_view = normalize((VIEW_MATRIX * vec4(tile_up, 0.0)).xyz);

		// Subtle warm translucent backlight when viewing toward the sun
		vec3 view_dir = normalize(CAMERA_POSITION_WORLD - origin_w);
		v_backlit = clamp(pow(max(dot(-view_dir, normalize(sun_dir_approx)), 0.0), 3.0), 0.0, 1.0) * blade_t;
	}
}

void fragment() {
	// Smooth upward-biased normal eliminates harsh dark backfaces & matches velvety meadow lighting
	vec3 base_n = FRONT_FACING ? NORMAL : -NORMAL;
	NORMAL = normalize(mix(base_n, v_up_view, 0.74));

	float trample = v_trail_meta.x;
	float wear = v_trail_meta.y;
	float blade_t = v_trail_meta.z;
	float rand_var = v_inst_meta.x;
	float park_flag = v_inst_meta.y;
	float blade_shade = v_inst_meta.z;

	float w_sum = max(v_biome_weights.r + v_biome_weights.g + v_biome_weights.a, 0.001);
	float w_j = v_biome_weights.r / w_sum;
	float w_m = v_biome_weights.g / w_sum;
	float w_f = v_biome_weights.a / w_sum;

	vec3 root_col = jungle_root_color * w_j + foothills_root_color * w_f + alpine_root_color * w_m;
	vec3 tip_col = jungle_tip_color * w_j + foothills_tip_color * w_f + alpine_tip_color * w_m;

	if (park_flag > 0.5) {
		root_col = mix(root_col, park_root_color, 0.85);
		tip_col = mix(tip_col, park_tip_color, 0.85);
	}

	// Natural per-clump sunlit vs shaded emerald hue variation
	vec3 hue_shift = mix(vec3(0.86, 0.94, 0.88), vec3(1.12, 1.06, 0.82), rand_var);
	vec3 grass_col = mix(root_col, tip_col * hue_shift, smoothstep(0.0, 0.95, blade_t));

	// Root-to-tip ambient occlusion & slight inner-blade shading
	float ao = mix(0.62, 1.08, smoothstep(0.0, 0.88, blade_t)) * mix(0.92, 1.05, blade_shade);
	grass_col *= ao;

	// Warm sunlit translucency sheen
	grass_col += vec3(0.12, 0.18, 0.03) * v_backlit * 0.32;

	// Bruised olive tone when freshly trampled; dry thatch/soil tone on heavily worn trails
	grass_col = mix(grass_col, trampled_tint * mix(0.68, 1.0, blade_t), clamp(trample * 0.52, 0.0, 0.58));
	grass_col = mix(grass_col, worn_path_tint, clamp(smoothstep(0.20, 0.82, wear) * 0.84, 0.0, 0.86));

	ALBEDO = clamp(grass_col, vec3(0.0), vec3(1.0));
	ROUGHNESS = mix(0.76, 0.94, max(trample * 0.3, wear));
	SPECULAR = mix(0.14, 0.04, wear);
	METALLIC = 0.0;
}
