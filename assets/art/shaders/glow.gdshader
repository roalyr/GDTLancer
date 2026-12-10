// Glow: an additive glow on a mesh's back faces (cull_front): halos round stars, glow strips on
// ships. Brightest where the shell faces the camera (round the object it surrounds), fading toward
// its outer edge. Fades in past fade_distance_near and out toward fade_distance_far.
shader_type spatial;
render_mode blend_add, cull_front, depth_draw_opaque, unshaded;

uniform vec4 albedo : hint_color;
uniform float rim_strength = 5.0;
uniform float rim_exponent = 30.0;
uniform float rim_power  = 1.0;

uniform float rim_floor  = 0.1;
uniform float rim_outer_strength = 3.0;
uniform float rim_outer_exponent = 3.0;

uniform float fade_distance_near = 100;
uniform float fade_distance_far = 1000;
uniform float fade_power = 1.0;

// Dither and posterization (the dither block).
uniform float dither_strength = 0.5;
uniform float posterization_levels = 24.0;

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
	// Non-linear perspective
	VERTEX = nlp_scale(VERTEX, MODELVIEW_MATRIX);
}

void fragment()
{
	float dt = clamp(abs(dot(NORMAL, VIEW)), 1e-6, 1.0);
	float rim = clamp(pow(dt, rim_exponent)*rim_strength, 1e-6, 1.0);
	float rim_outer = clamp(pow(dt, rim_outer_exponent)*rim_outer_strength, 1e-6, 1.0);

	// Fade near and far.
	float dist = length(VERTEX);
	float fade_out = clamp(smoothstep(fade_distance_far, 0.0, dist), 1e-6, 1.0); // fades out
	float fade_in = clamp(smoothstep(0.0, fade_distance_near, dist), 1e-6, 1.0); // fades in
	float fade = pow(fade_in*fade_out, fade_power);

	// Clamp glow to [0,1] before dithering — rim_strength/rim_outer_strength can push
	// the raw value above 1.0, causing clipping with no dither benefit in bright regions.
	// Bake fade in before posterizing so bands stay crisp through the fade zone.
	float glow_intensity = clamp(rim_floor * rim_outer + pow(rim, rim_power), 0.0, 1.0) * fade;

	// Bi-directional Bayer dithering and posterization on the fully composed value
	float quantized_glow = dither_posterize(glow_intensity, FRAGCOORD.xy);

	ALBEDO = albedo.rgb * quantized_glow;
}
