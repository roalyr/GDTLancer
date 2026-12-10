// Star corona: an additive shell round a star, on its back faces (cull_front). Its vertices swell
// with moving noise (displacement_texture); the glow is strongest next to the star and fades
// outward, broken up by that noise, and grows with distance up to fade_distance_far.
shader_type spatial;
render_mode blend_add, cull_front, depth_draw_opaque, unshaded;

uniform vec4 corona_color : hint_color = vec4(1.0, 0.9, 0.4, 1.0);
uniform float strength_corona : hint_range(0.0, 1e2, 5e-4) = 40;
uniform float exponent_corona = 2;
uniform float exponent_corona_rim = 2;
uniform float corona_floor_power = 5.0;
uniform float corona_floor : hint_range(0.0, 2, 5e-4) = 1.3;

uniform float fade_distance_far = 15000;
uniform float fade_power = 6.0;

// Dither and posterization (the dither block).
uniform float dither_strength = 0.5;
uniform float posterization_levels = 20.0;

uniform sampler2D displacement_texture;
uniform float displacement_power : hint_range(-0.4, 0.4, 5e-4) = 0.05;
uniform float displacement_scale_xz : hint_range(0.0, 2.0, 5e-4) = 0.95;
uniform float displacement_scale_y : hint_range(0.0, 2.0, 5e-4) = 0.9;
uniform float displacement_velocity : hint_range(0.0, 2.0, 5e-4) = 0.1;
uniform float displacement_frequency : hint_range(0.1, 10.0, 0.05) = 2.5;
uniform float displacement_amplitude : hint_range(0.0, 1.0, 0.01) = 0.5;

varying float noise_val;

// @common dither
// Dithering and posterization removed: pass-through helpers kept for shared shader compatibility.
float dither_posterize(float value, vec2 fragcoord) {
	return clamp(value, 0.0, 1.0);
}

vec3 dither_posterize3(vec3 value, vec2 fragcoord) {
	return clamp(value, 0.0, 1.0);
}
// @end

// @common nlp
// Non-linear perspective: from scale_start out to scale_start * scale_end_mul from the camera, a
// mesh shrinks about its origin to scale_min of its size (scale_power shapes the curve), so huge,
// far bodies stay inside the camera's range. Call in vertex(): VERTEX = nlp_scale(VERTEX, MODELVIEW_MATRIX).
uniform float scale_start = 100000.0;
uniform float scale_end_mul = 100.0;
uniform float scale_power = 1.0;
uniform float scale_min = 0.5;

vec3 nlp_scale(vec3 vertex, mat4 modelview) {
	float distance_vert = -(modelview * vec4(vertex, 1.0)).z;
	float scale_factor = pow(clamp((scale_end_mul * scale_start - distance_vert) / (scale_end_mul * scale_start - scale_start), scale_min, 1.0), scale_power);
	return vertex * scale_factor;
}
// @end

void vertex() {
	// Analytical trig noise in vertex() for GLES2 mobile compatibility (avoids vertex texture fetches).
	vec3 p = VERTEX * displacement_frequency + vec3(-TIME, TIME, -TIME) * displacement_velocity * 0.6;
	float displacement_x = 1.0 + displacement_amplitude * sin(p.y * 2.1 + cos(p.z * 1.7));
	float displacement_y = 1.0 + displacement_amplitude * sin(p.z * 2.3 + cos(p.x * 1.9));
	float displacement_z = 1.0 + displacement_amplitude * sin(p.x * 1.9 + cos(p.y * 2.2));

	noise_val = pow(max(displacement_z * displacement_x * displacement_y, 1e-4), displacement_power);
	VERTEX *= noise_val;
	VERTEX.xz *= displacement_scale_xz;
	VERTEX.y *= displacement_scale_y;

	// Non-linear perspective
	VERTEX = nlp_scale(VERTEX, MODELVIEW_MATRIX);
}

void fragment()
{
	float dt = clamp(abs(dot(NORMAL, VIEW)), 1e-9, 0.99999);
	float corona = pow(dt, exp(exponent_corona)) * pow(1.1, strength_corona);

	// Noise mask: corona_floor controls how much of the noise suppresses the rim
	float noise_mask = clamp(corona_floor - pow(max(noise_val, 1e-4), corona_floor_power), 0.0, 1.0);
	float corona_val = pow(max(corona, 1e-4), exponent_corona_rim) * noise_mask;

	// Fade by vertex distance (smoothstep in → bright when close, fades out far away)
	float dist = length(VERTEX);
	float fade = pow(clamp(smoothstep(0.0, fade_distance_far, dist), 1e-4, 1.0), fade_power);

	// Clamp corona to [0,1] BEFORE fade and dithering so the dither offset
	// has full headroom across the whole range (avoids clipping bright regions to 1.0
	// with no dither benefit there, and preserves gradient detail in mid-tones).
	float final_val = clamp(corona_val, 0.0, 1.0) * fade;

	// Bi-directional Bayer dithering and posterization on the fully composed value
	float quantized_val = dither_posterize(final_val, FRAGCOORD.xy);

	ALBEDO = corona_color.rgb * quantized_val;
}
