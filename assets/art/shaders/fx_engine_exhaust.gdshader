// Engine exhaust (from the legacy project): additive, unshaded glow on the exhaust cone models
// (assets/models/fx). Vertex colour red shapes the glow along the cone (bright at the nozzle,
// fading out); `power` sharpens that falloff. The cone pulses lengthwise. `intensity` (0..1)
// follows the engine's thrust (EngineExhaust), so an idle engine barely glows. The brightness is
// dithered and posterized, as in the other glows.
shader_type spatial;
render_mode blend_add, cull_disabled, depth_draw_opaque, unshaded;

uniform vec4 albedo : hint_color;
uniform float pulse_amount : hint_range(0.0, 1.0) = 0.05;
uniform float pulse_frequency = 50.0;
uniform float power = 3.0;
uniform float intensity = 0.9;
uniform float boost = 1.0;

uniform float posterization_levels = 16.0;
uniform float dither_strength = 0.5;

// @common dither
// Dithering and posterization removed: pass-through helpers kept for shared shader compatibility.
float dither_posterize(float value, vec2 fragcoord) {
	return clamp(value, 0.0, 1.0);
}

vec3 dither_posterize3(vec3 value, vec2 fragcoord) {
	return clamp(value, 0.0, 1.0);
}
// @end

void vertex() {
	float a = (cos(TIME * pulse_frequency) + 1.0) * 0.5;
	VERTEX.y = VERTEX.y * (a * pulse_amount + (1.0 - pulse_amount));
}

void fragment() {
	ALBEDO = albedo.rgb * dither_posterize(clamp(pow(max(COLOR.r, 1e-4), power) * intensity, 0.0, 1.0), FRAGCOORD.xy) * boost;
}
