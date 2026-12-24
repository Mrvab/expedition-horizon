shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;

// Zero-CPU GPU wing-flap shader for Tier-1 MultiMesh soaring bird flocks.
// Expects wings extended roughly along local X axis; INSTANCE_CUSTOM.x = phase offset.
uniform float flap_speed = 6.2;
uniform float flap_amplitude = 0.38;
uniform float wing_span_start = 0.08;
uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

void vertex() {
	float phase = INSTANCE_CUSTOM.x;
	float speed_mul = max(0.35, INSTANCE_CUSTOM.y);
	float wing_dist = max(0.0, abs(VERTEX.x) - wing_span_start);
	float flap = sin(TIME * flap_speed * speed_mul + phase);
	// Glide intermittently when INSTANCE_CUSTOM.z > 0.5
	float glide = mix(1.0, 0.12, step(0.5, INSTANCE_CUSTOM.z));
	VERTEX.y += wing_dist * flap * flap_amplitude * glide;
}

void fragment() {
	ALBEDO = COLOR.rgb * tint_color.rgb;
	ROUGHNESS = 0.9;
}
