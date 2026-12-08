// Shared vertex + fragment logic for single-pass destructible Sketchfab buildings.
// Eliminates second-pass material_overlay and per-pixel 27-tap 3D Voronoi loops.
// Supports seamless texture-atlas UV tiling via textureGrad + UV2 piece/tile tags.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D detail_noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float roughness_val : hint_range(0.0, 1.0) = 0.84;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.04;
uniform vec3 emission_tint : source_color = vec3(0.0);
uniform float emission_strength : hint_range(0.0, 8.0) = 0.0;
uniform int atlas_cols = 1;
uniform int atlas_rows = 1;
uniform float atlas_pad_uv = 0.0;

// Bitmasks for up to 48 structural pieces (24 bits per signed int for Vulkan safety)
instance uniform int broken_bits_lo = 0;
instance uniform int broken_bits_hi = 0;
instance uniform int damaged_bits_lo = 0;
instance uniform int damaged_bits_hi = 0;
instance uniform int heavy_dmg_bits_lo = 0;
instance uniform int heavy_dmg_bits_hi = 0;
instance uniform int flash_piece_id = -1;
instance uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
instance uniform vec4 biome_weather = vec4(0.0, 0.0, 0.0, 0.0);

varying vec3 v_local_pos;
varying vec3 v_local_norm;
varying flat int v_piece_id;
varying flat int v_tile_id;
varying flat float v_piece_dmg;
varying flat float v_piece_flash;

bool _test_piece_bit(int pid, int lo_bits, int hi_bits) {
	if (pid < 0 || pid >= 48) {
		return false;
	}
	if (pid < 24) {
		return (lo_bits & (1 << pid)) != 0;
	}
	return (hi_bits & (1 << (pid - 24))) != 0;
}

void vertex() {
	v_local_pos = VERTEX;
	v_local_norm = NORMAL;
	int pid = int(floor(UV2.x * 64.0 + 0.1));
	v_piece_id = pid;
	v_tile_id = int(floor(UV2.y * 64.0 + 0.1));

	if (_test_piece_bit(pid, broken_bits_lo, broken_bits_hi)) {
		// Collapse broken piece triangles to zero-area point at local origin (zero shading/shadow cost)
		VERTEX = vec3(0.0);
		NORMAL = vec3(0.0, 1.0, 0.0);
		v_piece_dmg = 0.0;
		v_piece_flash = 0.0;
	} else {
		bool is_heavy = _test_piece_bit(pid, heavy_dmg_bits_lo, heavy_dmg_bits_hi);
		bool is_light = _test_piece_bit(pid, damaged_bits_lo, damaged_bits_hi);
		v_piece_dmg = is_heavy ? 0.85 : (is_light ? 0.42 : 0.0);
		v_piece_flash = (pid == flash_piece_id || flash_piece_id == 99) ? hit_flash : 0.0;
	}
}

vec4 compute_building_surface(vec2 frag_uv, out float out_rough, out float out_metal, out vec3 out_emit) {
	vec4 tex_col;
	if (atlas_cols > 1 || atlas_rows > 1) {
		int cols = max(atlas_cols, 1);
		int rows = max(atlas_rows, 1);
		int max_tile = cols * rows - 1;
		int tid = clamp(v_tile_id, 0, max_tile);
		int c_idx = tid % cols;
		int r_idx = tid / cols;
		vec2 cell_sz = vec2(1.0 / float(cols), 1.0 / float(rows));
		vec2 inner_sz = cell_sz * (1.0 - 2.0 * atlas_pad_uv);
		vec2 cell_origin = vec2(float(c_idx), float(r_idx)) * cell_sz + cell_sz * atlas_pad_uv;
		vec2 tiled_uv = fract(frag_uv);
		vec2 atlas_uv = cell_origin + tiled_uv * inner_sz;
		tex_col = textureGrad(albedo_tex, atlas_uv, dFdx(frag_uv) * inner_sz, dFdy(frag_uv) * inner_sz) * albedo_tint;
	} else {
		tex_col = texture(albedo_tex, frag_uv) * albedo_tint;
	}
	vec3 base_col = tex_col.rgb;

	// Cheap O(1) planar/triplanar-lite detail noise lookup (crack, soot, patina, grit)
	vec2 det_uv = (abs(v_local_norm.y) > 0.65)
		? v_local_pos.xz * 0.24
		: (abs(v_local_norm.x) > 0.65 ? v_local_pos.zy * 0.24 : v_local_pos.xy * 0.24);
	vec4 det = texture(detail_noise_tex, det_uv);

	// Subtle biome weathering patina (moss at plinth, frost/dust on roofs)
	float w_str = clamp(biome_weather.a, 0.0, 0.35);
	if (w_str > 0.005) {
		float cold_bias = smoothstep(0.02, 0.14, biome_weather.b - biome_weather.r);
		float skirt_mask = 1.0 - smoothstep(0.0, 2.2, max(v_local_pos.y, 0.0));
		float roof_mask = smoothstep(0.25, 0.85, v_local_norm.y) * smoothstep(1.2, 3.6, v_local_pos.y);
		float w_pat = mix(skirt_mask, max(roof_mask, skirt_mask * 0.35), cold_bias) * (0.55 + det.b * 0.65);
		base_col = mix(base_col, biome_weather.rgb, clamp(w_pat * w_str, 0.0, 0.42));
	}

	out_rough = roughness_val;
	out_metal = metallic_val;

	// Localized per-piece structural cracks & blast scorch
	if (v_piece_dmg > 0.01) {
		float crack_mask = smoothstep(1.0 - v_piece_dmg * 0.55, 0.96, det.r);
		float scorch = smoothstep(0.25, 0.85, det.g) * v_piece_dmg * 0.45;
		float dmg_mix = clamp(crack_mask * 0.88 + scorch, 0.0, 0.92);
		base_col = mix(base_col, vec3(0.07, 0.06, 0.06), dmg_mix);
		out_rough = mix(out_rough, 0.97, crack_mask);
		out_metal = mix(out_metal, 0.0, crack_mask);
	}

	out_emit = emission_tint * emission_strength * (1.0 - v_piece_dmg * 0.7);
	if (v_piece_flash > 0.02) {
		float fl = clamp(v_piece_flash, 0.0, 1.0);
		base_col = mix(base_col, vec3(1.0, 0.85, 0.55), fl * 0.48);
		out_emit += vec3(1.0, 0.68, 0.25) * fl * 0.45;
	}

	return vec4(base_col, tex_col.a);
}
