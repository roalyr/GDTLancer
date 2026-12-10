// Laser beam (LaserBeam): a faint additive line from a shooter to where its shot landed, a gameplay
// cue (lasers are invisible in vacuum). Vertex colour: rgb the beam's colour, alpha its brightness
// (fading out per beam), so one material serves every beam. The brightness is dithered and posterized.
shader_type spatial;
render_mode blend_add, cull_disabled, depth_draw_never, unshaded, shadows_disabled;

uniform float intensity = 1.0;

uniform float posterization_levels = 8.0;
uniform float dither_strength = 0.6;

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
	ALBEDO = COLOR.rgb * dither_posterize(clamp(COLOR.a * intensity, 0.0, 1.0), FRAGCOORD.xy);
}
