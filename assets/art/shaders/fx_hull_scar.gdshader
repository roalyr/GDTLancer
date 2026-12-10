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
// Dithering and posterization removed: pass-through helpers kept for shared shader compatibility.
float dither_posterize(float value, vec2 fragcoord) {
	return clamp(value, 0.0, 1.0);
}

vec3 dither_posterize3(vec3 value, vec2 fragcoord) {
	return clamp(value, 0.0, 1.0);
}
// @end

void fragment() {
	float middle = dither_posterize(clamp(dot(NORMAL, VIEW), 0.0, 1.0), FRAGCOORD.xy);
	ALBEDO = char_color.rgb * mix(0.6, 1.6, middle);
	float edge = (edge_fade_end > edge_fade_start) ? smoothstep(edge_fade_start, edge_fade_end, COLOR.g) : 1.0;
	float smooth_alpha = edge * edge * edge;
	ALPHA = (smooth_alpha >= 0.99) ? 1.0 : dither_posterize(smooth_alpha, FRAGCOORD.xy);
}
