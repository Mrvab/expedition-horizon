shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

uniform float alpha_scissor : hint_range(0.0, 1.0) = 0.42;

#include "res://assets/shaders/building_sketchfab_common.gdshaderinc"

void fragment() {
	float r_val;
	float m_val;
	vec3 em_val;
	vec4 col = compute_building_surface(UV, r_val, m_val, em_val);
	ALBEDO = col.rgb;
	ALPHA = col.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_scissor;
	ROUGHNESS = r_val;
	METALLIC = m_val;
	SPECULAR = 0.22;
	if (length(em_val) > 0.002) {
		EMISSION = em_val;
	}
}
