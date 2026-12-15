shader_type sky;

// ==============================================================================
// EXPEDITION HORIZON - SPHERICAL PLANETARY DAY/NIGHT SKY SHADER
// Horizon, zenith, sun/moon arcs, Rayleigh/Mie scattering, Milky Way,
// cube-projected twinkling starfield, and Aurora Borealis curtains all
// oriented dynamically to the player's local surface normal on the 3000m globe.
// ==============================================================================

uniform vec3 local_up = vec3(0.0, 1.0, 0.0);
uniform vec3 local_north = vec3(0.0, 0.0, -1.0);
uniform vec3 local_east = vec3(1.0, 0.0, 0.0);

uniform vec3 sun_dir = vec3(0.4, 0.7, 0.5);
uniform vec3 moon_dir = vec3(-0.4, -0.7, -0.5);
uniform float sun_elevation = 0.7;      // dot(sun_dir, local_up) in [-1, 1]
uniform float horizon_dip = -0.10;      // Geometric limb angle on R=3000m sphere
uniform float time_hours = 9.5;         // 0..24 used to slowly advance starfield

// Biome weights (0..1)
uniform float jungle_weight = 0.0;
uniform float mountain_weight = 0.0;
uniform float glacier_weight = 0.0;

// Weather controls (0..1)
uniform float overcast_factor = 0.0;    // 0 = clear, 1 = thick overcast
uniform float storm_darkness = 0.0;     // 0 = bright cloud deck, 1 = dark rainstorm
uniform float aurora_intensity = 0.0;   // 0..1 shimmering polar aurora curtains
uniform float lightning_flash = 0.0;    // 0..1 brief distant sheet lightning
uniform float use_3d_moon = 1.0;        // 1 = 3D Sketchfab Moon mesh active (render halo only)

// Fast deterministic hash helpers
float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 hash32(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm2(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += amp * value_noise(p);
		p = rot * p * 2.05 + vec2(17.3, 9.1);
		amp *= 0.5;
	}
	return v;
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float noise3d(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);
	float n000 = hash13(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash13(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash13(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash13(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash13(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash13(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash13(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash13(i + vec3(1.0, 1.0, 1.0));
	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);
	float nxy0 = mix(nx00, nx10, u.y);
	float nxy1 = mix(nx01, nx11, u.y);
	return mix(nxy0, nxy1, u.z);
}

float fbm3(vec3 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		v += amp * noise3d(p);
		p = p * 2.03 + vec3(13.7, 7.3, 19.1);
		amp *= 0.5;
	}
	return v;
}

float fbm3_fast(vec3 p) {
	return 0.5 * noise3d(p) + 0.25 * noise3d(p * 2.03 + vec3(13.7, 7.3, 19.1));
}

// Cube-face projection eliminates polar pinching on spherical sky dome
vec3 get_cube_uv(vec3 d) {
	vec3 ad = abs(d);
	if (ad.x >= ad.y && ad.x >= ad.z) {
		return vec3(d.yz / ad.x, d.x >= 0.0 ? 0.0 : 1.0);
	} else if (ad.y >= ad.x && ad.y >= ad.z) {
		return vec3(d.xz / ad.y, d.y >= 0.0 ? 2.0 : 3.0);
	}
	return vec3(d.xy / ad.z, d.z >= 0.0 ? 4.0 : 5.0);
}

vec3 star_layer(vec3 dir, float scale, float density, float time_sec) {
	vec3 cuv = get_cube_uv(dir);
	vec2 uv = cuv.xy * scale + vec2(cuv.z * 73.17, cuv.z * 31.41);
	vec2 cell = floor(uv);
	vec2 local = fract(uv) - 0.5;

	vec3 rnd = hash32(cell);
	if (rnd.x < density) {
		return vec3(0.0);
	}

	// Keep star center away from cell edge so no neighbor check is needed
	vec2 star_off = (rnd.yz - 0.5) * 0.52;
	float dist = length(local - star_off);

	float size = mix(0.025, 0.075, fract(rnd.x * 19.73));
	float core = smoothstep(size, size * 0.12, dist);

	// Subtle atmospheric twinkle
	float twinkle = 0.72 + 0.28 * sin(time_sec * (1.8 + rnd.y * 3.4) + rnd.z * 62.83);
	float brightness = mix(0.35, 1.45, pow(fract(rnd.z * 41.3), 2.2)) * twinkle;

	// Stellar temperature palette: warm amber -> ivory -> sapphire blue-white
	vec3 warm_star = vec3(1.0, 0.80, 0.58);
	vec3 white_star = vec3(0.95, 0.97, 1.0);
	vec3 blue_star = vec3(0.68, 0.84, 1.0);
	float temp = fract(rnd.y * 23.1);
	vec3 star_col = temp < 0.3 ? mix(warm_star, white_star, temp / 0.3) : mix(white_star, blue_star, (temp - 0.3) / 0.7);

	return star_col * core * brightness;
}

void sky() {
	vec3 up = normalize(local_up);
	vec3 north = normalize(local_north);
	vec3 east = normalize(local_east);
	vec3 s_dir = normalize(sun_dir);
	vec3 m_dir = normalize(moon_dir);
	vec3 ray = normalize(EYEDIR);

	// Local altitude relative to the curved 3000m planetary limb
	float raw_y = dot(ray, up);
	float sky_alt = clamp((raw_y - horizon_dip) / max(1.0 - horizon_dip, 0.001), 0.0, 1.0);
	float below_horizon = smoothstep(horizon_dip + 0.02, horizon_dip - 0.25, raw_y);

	// Atmospheric blending factors across 24h solar elevation
	float day_w = smoothstep(-0.04, 0.30, sun_elevation);
	float night_w = smoothstep(0.05, -0.22, sun_elevation);
	float twilight_w = clamp(1.0 - abs(sun_elevation - 0.02) / 0.22, 0.0, 1.0);
	twilight_w = twilight_w * twilight_w * (3.0 - 2.0 * twilight_w);

	// Vertical atmospheric curves
	float horizon_curve = pow(1.0 - sky_alt, 4.2);
	float mid_curve = pow(1.0 - sky_alt, 1.75);

	// =========================================================================
	// 1. BASE ATMOSPHERIC PALETTES (DAY, GOLDEN TWILIGHT, STARRY NIGHT)
	// =========================================================================
	vec3 day_zenith = vec3(0.08, 0.30, 0.78);
	vec3 day_mid = vec3(0.24, 0.54, 0.90);
	vec3 day_horizon = vec3(0.58, 0.80, 0.96);

	// Biome subtle atmosphere character
	day_zenith = mix(day_zenith, vec3(0.06, 0.24, 0.70), mountain_weight * 0.55);
	day_horizon = mix(day_horizon, vec3(0.52, 0.78, 0.82), jungle_weight * 0.35);
	day_horizon = mix(day_horizon, vec3(0.72, 0.88, 0.98), glacier_weight * 0.55);

	vec3 day_sky = mix(day_zenith, day_mid, mid_curve);
	day_sky = mix(day_sky, day_horizon, horizon_curve);

	// Golden sunrise / sunset palette + anti-solar Belt of Venus
	float sun_horiz_dot = dot(normalize(ray - up * dot(ray, up) + 0.0001 * east),
	                          normalize(s_dir - up * dot(s_dir, up) + 0.0001 * east));
	float sun_side = clamp(sun_horiz_dot * 0.5 + 0.5, 0.0, 1.0);
	float sun_focus = pow(sun_side, 2.2);

	vec3 twi_zenith = vec3(0.07, 0.11, 0.34);
	vec3 twi_mid_anti = vec3(0.28, 0.20, 0.44);    // Lavender-violet anti-solar sky
	vec3 twi_mid_sun = vec3(0.88, 0.42, 0.24);     // Warm coral-apricot glow
	vec3 twi_hor_anti = vec3(0.48, 0.32, 0.50);    // Belt of Venus rose-magenta
	vec3 twi_hor_sun = vec3(1.28, 0.54, 0.16);     // Molten golden amber horizon

	vec3 twi_mid = mix(twi_mid_anti, twi_mid_sun, sun_focus);
	vec3 twi_hor = mix(twi_hor_anti, twi_hor_sun, pow(sun_side, 1.7));
	vec3 twilight_sky = mix(twi_zenith, twi_mid, mid_curve);
	twilight_sky = mix(twilight_sky, twi_hor, horizon_curve);

	// Starry night palette with gentle atmospheric airglow at the limb
	vec3 night_zenith = vec3(0.008, 0.015, 0.048);
	vec3 night_mid = vec3(0.018, 0.034, 0.082);
	vec3 night_horizon = vec3(0.042, 0.072, 0.138);
	if (glacier_weight > 0.1) {
		night_horizon = mix(night_horizon, vec3(0.05, 0.15, 0.20), glacier_weight * 0.6);
	}
	vec3 night_sky = mix(night_zenith, night_mid, mid_curve);
	night_sky = mix(night_sky, night_horizon, horizon_curve);

	// Blend sky phases smoothly
	vec3 sky_col = mix(night_sky, day_sky, day_w);
	sky_col = mix(sky_col, twilight_sky, twilight_w * 0.88);

	// =========================================================================
	// 2. MIE FORWARD SCATTERING & SOLAR DISC
	// =========================================================================
	float sun_cos = dot(ray, s_dir);
	float sun_above = smoothstep(horizon_dip - 0.04, horizon_dip + 0.05, sun_elevation);
	float clear_sky = 1.0 - overcast_factor * 0.88;

	// Warm Mie scattering halo near sun
	float mie_wide = pow(max(sun_cos, 0.0), 6.0);
	float mie_tight = pow(max(sun_cos, 0.0), 48.0);
	float corona = pow(max(sun_cos, 0.0), 260.0);

	vec3 mie_tint = mix(vec3(1.0, 0.50, 0.18), vec3(1.0, 0.94, 0.82), smoothstep(0.02, 0.35, sun_elevation));
	sky_col += mie_tint * (mie_wide * (0.18 + twilight_w * 0.34) + mie_tight * 0.32) * sun_above * clear_sky;

	if (!AT_CUBEMAP_PASS) {
		float sun_disc = smoothstep(0.99915, 0.99950, sun_cos);
		vec3 disc_col = mix(vec3(1.6, 0.72, 0.28), vec3(2.1, 1.98, 1.75), smoothstep(0.0, 0.25, sun_elevation));
		sky_col += (corona * 0.45 * mie_tint + sun_disc * disc_col) * sun_above * (1.0 - overcast_factor * 0.95);
	}

	// =========================================================================
	// 3. STARS, MILKY WAY & CRESCENT/FULL MOON (NIGHT + TWILIGHT)
	// =========================================================================
	float celestial_angle = (time_hours / 24.0) * TAU * 0.35;
	// Transform ray into local tangent frame (east, up, north) and rotate slowly
	vec3 local_ray = vec3(dot(ray, east), raw_y, dot(ray, north));
	float ca = cos(celestial_angle);
	float sa = sin(celestial_angle);
	vec3 celestial_dir = vec3(
		local_ray.x * ca - local_ray.z * sa,
		local_ray.y,
		local_ray.x * sa + local_ray.z * ca
	);

	float star_vis = night_w * smoothstep(horizon_dip, horizon_dip + 0.16, raw_y) * (1.0 - overcast_factor * 0.95);
	if (star_vis > 0.005) {
		// Milky Way galactic band tilted across the sky (skip expensive 3D FBM in radiance cubemap pass)
		vec3 gal_normal = normalize(vec3(0.45, 0.55, -0.70));
		float gal_dist = abs(dot(celestial_dir, gal_normal));
		float gal_band = exp(-gal_dist * gal_dist * 18.0);
		if (!AT_CUBEMAP_PASS) {
			float mw_noise = fbm3(celestial_dir * 4.5 + vec3(2.1, 0.7, 3.4));
			float dust_lane = smoothstep(0.32, 0.68, fbm3_fast(celestial_dir * 8.5 + vec3(5.2, 1.9, 9.3)));
			vec3 mw_col = mix(vec3(0.04, 0.06, 0.13), vec3(0.15, 0.17, 0.28), mw_noise) * (0.45 + 0.55 * dust_lane);
			sky_col += mw_col * gal_band * star_vis * 0.90;

			vec3 stars = star_layer(celestial_dir, 65.0, 0.948, TIME) * 1.35;
			stars += star_layer(celestial_dir * 0.999, 125.0, 0.964, TIME * 1.15) * 0.95;
			stars += star_layer(celestial_dir, 36.0, 0.984, TIME * 0.7) * 1.85; // Bright navigation stars
			sky_col += stars * star_vis;
		} else {
			sky_col += vec3(0.08, 0.10, 0.19) * gal_band * star_vis * 0.65;
		}
	}

	// Moon Disc, Halo & Procedural Lunar Maria
	float moon_elev = dot(m_dir, up);
	float moon_above = smoothstep(horizon_dip - 0.03, horizon_dip + 0.05, moon_elev);
	float moon_cos = dot(ray, m_dir);
	float moon_vis = mix(0.25, 1.0, night_w) * moon_above * (1.0 - overcast_factor * 0.85);

	if (moon_vis > 0.01 && moon_cos > 0.8) {
		float halo_core = mix(0.34, 0.13, step(0.5, use_3d_moon));
		float moon_halo = pow(max(moon_cos, 0.0), 26.0) * 0.12 + pow(max(moon_cos, 0.0), 120.0) * halo_core;
		sky_col += vec3(0.55, 0.74, 0.98) * moon_halo * moon_vis;

		if (!AT_CUBEMAP_PASS && use_3d_moon < 0.5) {
			float moon_rad_cos = 0.99905;
			float moon_disc = smoothstep(moon_rad_cos - 0.00014, moon_rad_cos + 0.00008, moon_cos);
			if (moon_disc > 0.001) {
				// Tangent projection on moon face for crater/maria detail
				vec3 m_right = normalize(cross(up, m_dir) + vec3(0.0001));
				vec3 m_up = normalize(cross(m_dir, m_right));
				float disk_r = sqrt(max(1.0 - moon_rad_cos * moon_rad_cos, 0.00001));
				vec2 m_uv = vec2(dot(ray, m_right), dot(ray, m_up)) / disk_r;
				float maria = fbm2(m_uv * 2.8 + vec2(2.4, 1.1));
				float limb_dark = clamp(1.0 - dot(m_uv, m_uv) * 0.35, 0.55, 1.0);
				// Waxing gibbous illumination with gentle earthshine on dark limb
				float phase_shade = smoothstep(-0.55, 0.35, dot(normalize(vec3(m_uv, 0.65)), normalize(vec3(dot(s_dir, m_right), dot(s_dir, m_up), 0.45))));
				vec3 moon_surf = mix(vec3(0.62, 0.68, 0.78), vec3(1.08, 1.12, 1.18), smoothstep(0.35, 0.70, maria));
				moon_surf *= limb_dark * mix(0.30, 1.25, phase_shade);
				sky_col = mix(sky_col, moon_surf, moon_disc * moon_vis);
			}
		}
	}

	// =========================================================================
	// 4. AURORA BOREALIS CURTAINS (ARCTIC NIGHT & AURORA WEATHER)
	// Uses continuous 3D horizontal ring coordinates (cx, cz) for zero 360-deg seam.
	// =========================================================================
	float aurora_night = smoothstep(-0.04, -0.24, sun_elevation);
	float aurora_vis = aurora_intensity * aurora_night * smoothstep(horizon_dip + 0.02, horizon_dip + 0.18, raw_y) * (1.0 - overcast_factor * 0.7);
	if (aurora_vis > 0.01) {
		float elev_band = smoothstep(0.05, 0.22, sky_alt) * smoothstep(0.92, 0.26, sky_alt);
		float ribbon = elev_band * 0.42;
		if (!AT_CUBEMAP_PASS) {
			vec3 hor_ray = normalize(ray - up * raw_y + 0.0001 * east);
			float cx = dot(hor_ray, east);
			float cz = dot(hor_ray, north);
			float warp = sin(cx * 3.1 + cz * 2.7 + TIME * 0.16) * 0.42 + cos(cx * 4.3 - cz * 3.9 - TIME * 0.12) * 0.28;
			float curtain1 = smoothstep(0.24, 0.82, fbm3(vec3(cx * 2.4 + warp, cz * 2.4 - warp * 0.7, sky_alt * 1.6 - TIME * 0.05)));
			float curtain2 = smoothstep(0.30, 0.84, fbm3_fast(vec3(cx * 3.8 - warp * 0.6 + 4.2, cz * 3.8 + warp, sky_alt * 2.1 + TIME * 0.04)));
			float streaks = 0.45 + 0.55 * noise3d(vec3(cx * 18.0 + TIME * 0.25, cz * 18.0 - TIME * 0.20, sky_alt * 2.2));
			ribbon = (pow(curtain1, 1.9) * 0.85 + pow(curtain2, 2.1) * 0.65) * streaks * elev_band;
		}

		vec3 aur_green = vec3(0.10, 1.05, 0.55);
		vec3 aur_cyan = vec3(0.10, 0.78, 0.98);
		vec3 aur_violet = vec3(0.65, 0.22, 0.95);
		vec3 aur_col = mix(aur_green, aur_cyan, smoothstep(0.16, 0.44, sky_alt));
		aur_col = mix(aur_col, aur_violet, smoothstep(0.42, 0.74, sky_alt));

		sky_col += aur_col * ribbon * aurora_vis * 1.18;
	}

	// =========================================================================
	// 5. WEATHER OVERCAST, BLIZZARD DECK & SHEET LIGHTNING
	// =========================================================================
	if (overcast_factor > 0.005) {
		vec3 overcast_day = mix(vec3(0.66, 0.74, 0.82), vec3(0.20, 0.25, 0.33), storm_darkness);
		vec3 overcast_twi = mix(vec3(0.40, 0.33, 0.38), vec3(0.16, 0.15, 0.22), storm_darkness);
		vec3 overcast_night = mix(vec3(0.04, 0.06, 0.10), vec3(0.02, 0.03, 0.05), storm_darkness);
		vec3 overcast_col = mix(overcast_night, overcast_day, day_w);
		overcast_col = mix(overcast_col, overcast_twi, twilight_w * 0.7);

		float deck_n = AT_CUBEMAP_PASS ? 0.55 : fbm3_fast(local_ray * 4.2 + vec3(TIME * 0.015, 0.0, TIME * 0.008));
		float belly_shade = mix(0.76, 1.08, smoothstep(0.06, 0.65, sky_alt));
		overcast_col *= mix(0.68, 1.24, deck_n) * belly_shade;
		overcast_col += vec3(0.75, 0.85, 1.0) * lightning_flash * (0.4 + 0.6 * deck_n);

		sky_col = mix(sky_col, overcast_col, overcast_factor * 0.88);
	}

	// =========================================================================
	// 6. BELOW-HORIZON GROUND BOUNCE (ONLY FOR AMBIENT CUBEMAP / EDGE)
	// =========================================================================
	vec3 ground_col = mix(vec3(0.02, 0.03, 0.05), vec3(0.14, 0.18, 0.16), day_w);
	ground_col = mix(ground_col, twi_hor * 0.45, twilight_w * 0.5);
	sky_col = mix(sky_col, ground_col, below_horizon);

	COLOR = max(sky_col, vec3(0.0));
}
