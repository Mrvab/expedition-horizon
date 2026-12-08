shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

// Stylized Low-Poly Destructible Building Shader (Iris Xe Fast Single-Pass)
// Supports both MeshInstance3D instance uniforms and MultiMesh INSTANCE_CUSTOM:
//   INSTANCE_CUSTOM.r = damage_ratio [0..1]
//   INSTANCE_CUSTOM.g = hit_flash [0..1]
//   COLOR.r = Primary surface vs Trim accent
//   COLOR.g = Crevice / Structural AO factor
//   COLOR.b = Emissive strip/window mask

uniform sampler2D detail_noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 primary_color : source_color = vec3(0.72, 0.68, 0.62);
uniform vec3 accent_color : source_color = vec3(0.32, 0.30, 0.28);
uniform vec3 crack_core_color : source_color = vec3(0.10, 0.09, 0.08);
uniform float roughness_val : hint_range(0.0, 1.0) = 0.86;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.05;
uniform vec3 emissive_color : source_color = vec3(0.25, 0.85, 1.0);
uniform float emissive_strength : hint_range(0.0, 8.0) = 0.0;
uniform float is_column_flag : hint_range(0.0, 1.0) = 0.0;

instance uniform float damage_ratio : hint_range(0.0, 1.0) = 0.0;
instance uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_local_pos;
varying vec3 v_local_norm;
varying vec4 v_vert_col;
varying float v_dmg;
varying float v_flash;

void vertex() {
	v_local_pos = VERTEX;
	v_local_norm = NORMAL;
	v_vert_col = COLOR;
	v_dmg = max(damage_ratio, INSTANCE_CUSTOM.r);
	v_flash = max(hit_flash, INSTANCE_CUSTOM.g);
}

void fragment() {
	float surf_mix = clamp(v_vert_col.r, 0.0, 1.0);
	float ao_val = clamp(v_vert_col.g, 0.45, 1.0);
	float em_mask = clamp(v_vert_col.b, 0.0, 1.0);

	vec2 det_uv = (abs(v_local_norm.y) > 0.65)
		? v_local_pos.xz * 0.32
		: (abs(v_local_norm.x) > 0.65 ? v_local_pos.zy * 0.32 : v_local_pos.xy * 0.32);
	vec4 det = texture(detail_noise_tex, det_uv);

	float block_jit = (det.a - 0.5) * 0.055;
	vec3 base_col = mix(accent_color, primary_color, surf_mix);
	base_col = clamp(base_col * ao_val + vec3(block_jit), vec3(0.0), vec3(1.0));

	float dmg = clamp(v_dmg, 0.0, 1.0);
	float final_rough = roughness_val;
	float final_metal = metallic_val;

	if (dmg > 0.02) {
		float crack_mask = smoothstep(1.0 - dmg * (0.58 + is_column_flag * 0.14), 0.96, det.r);
		float scorch = smoothstep(0.22, 0.88, det.g) * dmg * 0.38;
		base_col = mix(base_col, crack_core_color, clamp(crack_mask * 0.92 + scorch, 0.0, 0.96));
		final_rough = mix(final_rough, 0.97, crack_mask);
		final_metal = mix(final_metal, 0.0, crack_mask);
	}

	if (v_flash > 0.01) {
		base_col = mix(base_col, vec3(1.0, 0.86, 0.55), clamp(v_flash * 0.55, 0.0, 0.55));
	}

	ALBEDO = base_col;
	ROUGHNESS = final_rough;
	METALLIC = final_metal;
	SPECULAR = 0.22;

	float strip_mask = smoothstep(0.35, 0.60, em_mask);
	float em_amt = strip_mask * emissive_strength * (1.0 - dmg * 0.85);
	if (em_amt > 0.005) {
		EMISSION = emissive_color * em_amt;
	} else if (is_column_flag > 0.5 && dmg > 0.55) {
		float stress_edge = smoothstep(0.84, 0.98, det.r);
		EMISSION = vec3(1.0, 0.38, 0.10) * stress_edge * (dmg - 0.55) * 1.6;
	}
}
