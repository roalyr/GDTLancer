// Hull slag blobs (HullScars): small solid-edged blobs on the scorch marks, merged into chunk
// meshes (lumps and placement baked on the CPU). Glows orange, cools through cherry red to dark
// char, and flares up again every relight_min..relight_max s (from its UV2.y seed).
// Per vertex (the same for a whole blob): UV2.x = start time (on the `now` clock), UV2.y = random
// seed, COLOR.r = facing (1 head-on).
shader_type spatial;
render_mode cull_back, unshaded, shadows_disabled;

uniform float now = 0.0;  // HullScars.clock(), set by HullScars while slag is present
uniform float cool_time = 7.0;  // s
uniform float relight_min = 6.0;  // s between flare-ups, shortest; 0: never
uniform float relight_max = 14.0;  // s, longest
uniform float relight_rise = 0.5;  // s a flare-up takes to brighten
uniform vec4 char_color : hint_color = vec4(0.06, 0.045, 0.035, 1.0);
uniform vec4 glow_color : hint_color = vec4(0.72, 0.05, 0.06, 1.0);  // Cooling: cherry red
uniform vec4 hot_color : hint_color = vec4(1.0, 0.62, 0.14, 1.0);  // Flare-up: orange

// Dither and posterization (the dither block).
uniform float posterization_levels = 5.0;
uniform float dither_strength = 1.0;

// @common dither
// Bayer dithering and posterization, the look every shader shares. The shader declares
// `uniform float posterization_levels` (bands over 0..1) and `uniform float dither_strength`
// (0: hard bands, 1: dithered a whole band either way).
const float DITHER_PIXEL_SIZE = 2.0;  // Screen pixels per dither cell

float bayer2x2(vec2 p) {
	return p.x * 2.0 + p.y * (3.0 - 4.0 * p.x);
}

// 8x8 Bayer threshold (0..1) without arrays (GLES2).
float bayer8x8(vec2 screen_pos) {
	vec2 p = mod(floor(screen_pos), 8.0);
	vec2 p0 = mod(p, 2.0);
	vec2 p1 = mod(floor(p / 2.0), 2.0);
	vec2 p2 = floor(p / 4.0);
	float val = 16.0 * bayer2x2(p0) + 4.0 * bayer2x2(p1) + bayer2x2(p2);
	return val / 64.0;
}

// The dither threshold (0..1) at a fragment (FRAGCOORD.xy).
float bayer_at(vec2 fragcoord) {
	return bayer8x8(fragcoord / DITHER_PIXEL_SIZE);
}

// `value` (0..1) dithered both ways, then cut to posterization_levels bands.
float dither_posterize(float value, vec2 fragcoord) {
	float levels = max(1.0, posterization_levels);
	float step_size = 1.0 / levels;
	float dithered = clamp(value + (bayer_at(fragcoord) - 0.5) * step_size * dither_strength, 0.0, 1.0);
	return floor(dithered * levels) / levels;
}

// dither_posterize() per channel, one threshold for all three.
vec3 dither_posterize3(vec3 value, vec2 fragcoord) {
	float levels = max(1.0, posterization_levels);
	float step_size = 1.0 / levels;
	vec3 dithered = clamp(value + vec3((bayer_at(fragcoord) - 0.5) * step_size * dither_strength), 0.0, 1.0);
	return floor(dithered * levels) / levels;
}
// @end

varying float heat;

void vertex() {
	float age = max(now - UV2.x, 0.0);
	float rise = 1.0;
	if (relight_min > 0.0) {
		float period = mix(relight_min, relight_max, fract(UV2.y * 7.31));
		if (age > period) {
			age = mod(age, period);
			rise = smoothstep(0.0, relight_rise, age);  // Re-ignites: brightens, then cools again
		}
	}
	float left = clamp(1.0 - age / cool_time, 0.0, 1.0);
	heat = rise * left * sqrt(left) * mix(0.8, 1.0, COLOR.r);
}

void fragment() {
	float middle = dither_posterize(clamp(dot(NORMAL, VIEW), 0.0, 1.0), FRAGCOORD.xy);
	float h = dither_posterize(heat * mix(0.45, 1.0, middle), FRAGCOORD.xy);
	vec3 cold = char_color.rgb * mix(0.6, 1.6, middle);
	vec3 warm = mix(cold, glow_color.rgb, smoothstep(0.0, 0.35, h));
	ALBEDO = mix(warm, hot_color.rgb, smoothstep(0.35, 0.95, h));
}
