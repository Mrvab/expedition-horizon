// Explosion Fireball on One Sphere for Godot 4
// MIT License. Copyright (c) 2026 gennai (https://gennai.itch.io)
// Source: https://godotshaders.com/shader/explosion-fireball-shader/
//
// A fireball that swells out of nothing, burns white to orange to red, then turns to dark
// smoke and breaks apart. Use a SphereMesh with radius 1, height 2 and 48 segments x 24 rings.
// Do not scale the node to animate it: the shader grows the ball by itself via size & progress.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

group_uniforms blast;
uniform float progress : hint_range(0.0, 1.0) = 0.3;
uniform float size : hint_range(0.1, 20.0) = 4.8;
uniform float lumpiness : hint_range(0.0, 1.0) = 0.45;
uniform float noise_scale : hint_range(0.5, 6.0) = 1.8;
uniform float churn : hint_range(0.0, 4.0) = 1.1;
uniform float seed : hint_range(0.0, 100.0) = 0.0;

group_uniforms look;
uniform vec4 color_core : source_color = vec4(1.0, 0.92, 0.62, 1.0);
uniform vec4 color_flame : source_color = vec4(1.0, 0.45, 0.06, 1.0);
uniform vec4 color_ember : source_color = vec4(0.68, 0.11, 0.02, 1.0);
uniform vec4 color_smoke : source_color = vec4(0.10, 0.09, 0.085, 1.0);
uniform float emission : hint_range(0.0, 8.0) = 2.2;

varying vec3 v_pos;
varying float v_lump;

float fb_hash(vec3 p) {
	vec3 p3 = fract(p * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float fb_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(fb_hash(i), fb_hash(i + vec3(1.0, 0.0, 0.0)), f.x);
	float b = mix(fb_hash(i + vec3(0.0, 1.0, 0.0)), fb_hash(i + vec3(1.0, 1.0, 0.0)), f.x);
	float c = mix(fb_hash(i + vec3(0.0, 0.0, 1.0)), fb_hash(i + vec3(1.0, 0.0, 1.0)), f.x);
	float d = mix(fb_hash(i + vec3(0.0, 1.0, 1.0)), fb_hash(i + vec3(1.0, 1.0, 1.0)), f.x);
	return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

float fb_fbm(vec3 p) {
	float s = 0.0;
	float a = 0.5;
	for (int o = 0; o < 4; o++) {
		s += fb_noise(p) * a;
		p = p * 2.02 + 7.3;
		a *= 0.5;
	}
	return s / 0.9375;
}

void vertex() {
	float t = progress;
	float grow = 1.0 - pow(1.0 - clamp(t * 1.6, 0.0, 1.0), 3.0);
	vec3 dir = normalize(VERTEX);
	float n = fb_fbm(dir * noise_scale * 1.05 + vec3(0.0, -TIME * churn * 0.5, 0.0) + seed * 3.1);
	v_lump = n;
	float r = size * grow * (1.0 + (n - 0.5) * lumpiness * 1.25);
	v_pos = dir;
	VERTEX = dir * r;
}

void fragment() {
	float t = progress;
	vec3 p = v_pos * noise_scale * 2.2 + seed * 3.1;
	float n = fb_fbm(p + vec3(0.0, -TIME * churn, 0.0));
	float n2 = fb_noise(p * 3.0 - vec3(0.0, TIME * churn * 1.8, 0.0));
	float fres = pow(clamp(dot(NORMAL, VIEW), 0.0, 1.0), 0.75);
	float cut = smoothstep(0.54, 1.0, t) * 0.95;
	float field = n * 0.78 + n2 * 0.22;
	float alive = smoothstep(cut * 0.95, cut * 0.95 + 0.12, field + 0.12 - cut * 0.1);
	float heat = clamp(0.92 - t * 0.90 + (field - 0.5) * 0.66 + fres * 0.14, 0.0, 1.0);
	vec3 col;
	if (heat > 0.66) {
		col = mix(color_flame.rgb, color_core.rgb, (heat - 0.66) / 0.34);
	} else if (heat > 0.33) {
		col = mix(color_ember.rgb, color_flame.rgb, (heat - 0.33) / 0.33);
	} else {
		col = mix(color_smoke.rgb / max(emission, 0.001), color_ember.rgb, heat / 0.33);
	}
	float smoke = 1.0 - smoothstep(0.0, 0.45, heat);
	vec3 rgb = col * emission;
	rgb = mix(rgb, color_smoke.rgb * (0.6 + 0.8 * n), smoke * smoke);
	float a = alive * fres;
	a *= 1.0 - smoothstep(0.88, 1.0, t);
	a = mix(a, min(1.0, a * 1.8), 1.0 - smoke);
	ALBEDO = rgb;
	ALPHA = clamp(a, 0.0, 1.0) * smoothstep(0.0, 0.03, t);
}
