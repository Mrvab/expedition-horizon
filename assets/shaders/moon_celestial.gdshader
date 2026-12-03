shader_type spatial;
render_mode unshaded, depth_draw_opaque, cull_back, fog_disabled;

// ==============================================================================
// EXPEDITION HORIZON - STYLIZED 3D SKETCHFAB MOON SHADER
// Preserves FoxVenture's sculpted low-poly crater vertex palette while
// applying true solar phase illumination, cool earthshine, daytime sky blending,
// and weather overcast attenuation with zero distance-fog washout.
// ==============================================================================

uniform vec3 sun_dir = vec3(0.4, 0.7, 0.5);
uniform vec3 local_up = vec3(0.0, 1.0, 0.0);
uniform float sun_elevation = -0.6;
uniform float overcast_factor : hint_range(0.0, 1.0) = 0.0;
uniform vec3 sky_back_color : source_color = vec3(0.02, 0.04, 0.10);
uniform vec3 overcast_color : source_color = vec3(0.18, 0.22, 0.30);

varying vec3 v_world_normal;
varying vec3 v_col;

void vertex() {
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_col = COLOR.rgb;
}

void fragment() {
	// Crisp flat-faceted normal across sculpted craters, guarded so orientation never flips
	vec3 smooth_wn = normalize(v_world_normal);
	vec3 flat_view_n = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(flat_view_n, 0.0)).xyz);
	if (dot(world_n, smooth_wn) < 0.0) {
		world_n = -world_n;
	}

	// Blend smooth & flat crater normals for crisp sculptural readability at 2350m distance
	vec3 n = normalize(mix(smooth_wn, world_n, 0.85));
	vec3 s_dir = normalize(sun_dir);

	// Real 3D solar phase illumination + crater facet relief across lit hemisphere
	float ndl = dot(n, s_dir);
	float lit = smoothstep(-0.15, 0.22, ndl);
	float facet_relief = mix(0.68, 1.06, clamp(ndl, 0.0, 1.0));

	// Preserve FoxVenture's highland/basin crater contrast without clipping lit side to flat white
	vec3 crater_albedo = clamp(pow(max(v_col, vec3(0.02)), vec3(0.75)) * 1.15 + vec3(0.08, 0.10, 0.14), vec3(0.16), vec3(0.95));

	float night_w = smoothstep(0.18, -0.22, sun_elevation);
	float day_w = 1.0 - night_w;

	// Sunlight tint on Moon (slightly warmer at twilight, crisp ivory-silver at night)
	float twi_w = clamp(1.0 - abs(sun_elevation) / 0.25, 0.0, 1.0);
	vec3 moon_lit_tint = mix(vec3(0.98, 1.02, 1.10), vec3(1.06, 0.94, 0.84), twi_w * 0.45);

	// Dark hemisphere: deep cool earthshine at night, seamless sky color blend during day
	vec3 dark_side_night = crater_albedo * vec3(0.14, 0.20, 0.34) + sky_back_color * 0.85;
	vec3 lit_side_night = crater_albedo * moon_lit_tint * facet_relief;
	vec3 night_moon = mix(dark_side_night, lit_side_night, lit);

	// Daytime ghost moon: dark side melts into daytime blue sky, lit craters stay delicately bright
	vec3 day_moon = mix(sky_back_color, max(sky_back_color * 0.85 + crater_albedo * facet_relief * 0.36, sky_back_color), lit);

	vec3 final_col = mix(night_moon, day_moon, day_w * 0.88);
	final_col = mix(final_col, overcast_color, overcast_factor * 0.90);

	ALBEDO = final_col;
}
