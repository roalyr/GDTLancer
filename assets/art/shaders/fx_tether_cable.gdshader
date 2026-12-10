// Harpoon cable ribbon (Tether / TetherRope). Vertex colour red carries the strain, 0 slack .. 1
// full: a loose cable is dull metal, a strained one brightens toward a hot steel sheen. The strain
// is dithered and posterized, so the sheen comes on in bands.
shader_type spatial;
render_mode cull_disabled, unshaded;

uniform vec4 slack_color : hint_color = vec4(0.42, 0.42, 0.46, 1.0);
uniform vec4 strained_color : hint_color = vec4(0.95, 0.9, 0.78, 1.0);
uniform float strain_curve = 1.5; // >1: the sheen comes on late, near full strain

uniform float posterization_levels = 6.0;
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
	float strain = dither_posterize(pow(clamp(COLOR.r, 1e-4, 1.0), strain_curve), FRAGCOORD.xy);
	ALBEDO = mix(slack_color.rgb, strained_color.rgb, strain);
}
