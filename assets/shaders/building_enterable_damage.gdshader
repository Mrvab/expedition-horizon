shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert, specular_schlick_ggx;

// Overlay shader for curated Sketchfab EnterableBuildings.
// Renders subtle biome weathering patina (moss/dust/frost), structural cracks, scorch, and impact flash.

instance uniform float damage_ratio : hint_range(0.0, 1.0) = 0.0;
instance uniform float hit_flash : hint_range(0.0, 1.0) = 0.0;
instance uniform vec4 biome_weather = vec4(0.0, 0.0, 0.0, 0.0);

varying vec3 v_local_pos;
varying vec3 v_local_norm;

float hash31(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float crack_field(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int x = -1; x <= 1; x++) {
		for (int y = -1; y <= 1; y++) {
			for (int z = -1; z <= 1; z++) {
				vec3 g = vec3(float(x), float(y), float(z));
				vec3 o = vec3(
					hash31(i + g),
					hash31(i + g + vec3(17.1, 31.7, 11.3)),
					hash31(i + g + vec3(43.2, 19.4, 29.8))
				);
				vec3 r = g + o - f;
				float d = dot(r, r);
				if (d < d1) {
					d2 = d1;
					d1 = d;
				} else if (d < d2) {
					d2 = d;
				}
			}
		}
	}
	return sqrt(d2) - sqrt(d1);
}

void vertex() {
	v_local_pos = VERTEX;
	v_local_norm = NORMAL;
	VERTEX += NORMAL * 0.004;
}

void fragment() {
	float dmg = clamp(damage_ratio, 0.0, 1.0);
	float flash = clamp(hit_flash, 0.0, 1.0);
	float w_str = clamp(biome_weather.a, 0.0, 0.40);

	if (dmg <= 0.01 && flash <= 0.01 && w_str <= 0.005) {
		ALPHA = 0.0;
		ALBEDO = vec3(0.0);
	} else {
		// Subtle biome weathering patina: warm lower splash/moss or cold upper frost/rime
		float cold_bias = smoothstep(0.02, 0.14, biome_weather.b - biome_weather.r);
		float skirt_mask = 1.0 - smoothstep(0.0, 2.3, max(v_local_pos.y, 0.0));
		float roof_mask = smoothstep(0.25, 0.85, v_local_norm.y) * smoothstep(1.2, 3.6, v_local_pos.y);
		float w_pat = mix(skirt_mask, max(roof_mask, skirt_mask * 0.35), cold_bias);
		float w_alpha = w_pat * w_str;

		float cell_edge = crack_field(v_local_pos * 2.1);
		float crack_thresh = mix(0.025, 0.25, dmg);
		float crack_mask = (1.0 - smoothstep(0.0, crack_thresh, cell_edge)) * smoothstep(0.02, 0.20, dmg);
		float scorch = smoothstep(0.18, 0.95, dmg) * 0.36;
		float dmg_alpha = clamp(max(crack_mask * 0.88 + scorch, flash * 0.45), 0.0, 0.92);

		vec3 dmg_col = mix(vec3(0.08, 0.07, 0.06), vec3(1.0, 0.85, 0.55), flash * 0.85);
		vec3 col = mix(biome_weather.rgb, dmg_col, clamp(dmg_alpha * 1.4, 0.0, 1.0));
		ALBEDO = col;
		ALPHA = clamp(max(w_alpha, dmg_alpha), 0.0, 0.92);
		ROUGHNESS = mix(0.92, 0.96, clamp(dmg_alpha, 0.0, 1.0));
		METALLIC = 0.0;
		if (flash > 0.05) {
			EMISSION = vec3(1.0, 0.72, 0.30) * flash * 0.5;
		}
	}
}
