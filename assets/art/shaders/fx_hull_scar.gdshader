// Hull scorch marks (HullScars): squashed spheres sunk into the plating, all of a ship's merged
// into one mesh (lumps and placement baked on the CPU). Always dark burnt char with a smooth
// dithered alpha rim (COLOR.g = dome height). Unshaded: no light passes.
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, unshaded, shadows_disabled;

uniform vec4 char_color : hint_color = vec4(0.05, 0.045, 0.04, 1.0);

// Dither and posterization (the dither block).
uniform float posterization_levels = 3.0;
uniform float dither_strength = 1.0;
uniform float edge_fade_start = 0.58;  // COLOR.g where the plating-contact rim starts to fade out
uniform float edge_fade_end = 0.99;  // COLOR.g where the dome is fully solid (<= start: off)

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

void fragment() {
	float middle = dither_posterize(clamp(dot(NORMAL, VIEW), 0.0, 1.0), FRAGCOORD.xy);
	ALBEDO = char_color.rgb * mix(0.6, 1.6, middle);
	float edge = (edge_fade_end > edge_fade_start) ? smoothstep(edge_fade_start, edge_fade_end, COLOR.g) : 1.0;
	float smooth_alpha = edge * edge * edge;
	ALPHA = (smooth_alpha >= 0.99) ? 1.0 : dither_posterize(smooth_alpha, FRAGCOORD.xy);
}
