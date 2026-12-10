// Ember flake sprite: a small, crisp, additive flake of burning hull, like burning paper flaking
// off. Billboarded, never smaller than min_screen_height on screen; each flake flickers on its own.
shader_type spatial;
render_mode blend_add, cull_disabled, depth_draw_never, unshaded, shadows_disabled;

uniform vec4 tint : hint_color = vec4(1.0);
uniform float intensity = 1.0;
uniform float brightness = 1.6;  // Over the colour ramp: embers glow, they are not lit
uniform float min_screen_height = 0.003;  // Fraction of the viewport height.
uniform float flicker = 0.35;  // Share of the brightness that flickers
uniform float flicker_speed = 9.0;  // rad/s

// Dither and posterization (the dither block).
uniform float posterization_levels = 12.0;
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

// @common billboard
// Camera-facing quads that never shrink below `uniform float min_screen_height` (a share of the
// viewport height). In vertex():
//     MODELVIEW_MATRIX = billboard(INV_CAMERA_MATRIX, CAMERA_MATRIX, WORLD_MATRIX);
//     VERTEX *= billboard_scale(VERTEX, MODELVIEW_MATRIX, WORLD_MATRIX, PROJECTION_MATRIX);
mat4 billboard(mat4 inv_camera, mat4 camera, mat4 world) {
	return inv_camera * mat4(camera[0], camera[1], camera[2], world[3]);
}

// The node's scale, raised so the quad covers at least min_screen_height of the screen.
float billboard_scale(vec3 vertex, mat4 modelview, mat4 world, mat4 projection) {
	float world_scale = length(world[0].xyz);
	float view_distance = max(-(modelview * vec4(0.0, 0.0, 0.0, 1.0)).z, 0.001);
	float half_size = max(length(vertex.xy) * world_scale, 0.0001);
	// A world length L at distance d covers L * P[1][1] / d of the 2-unit NDC height.
	float min_half_size = min_screen_height * view_distance / projection[1][1];
	return world_scale * max(1.0, min_half_size / half_size);
}
// @end

varying float flick;
varying float seed;

void vertex() {
	MODELVIEW_MATRIX = billboard(INV_CAMERA_MATRIX, CAMERA_MATRIX, WORLD_MATRIX);
	VERTEX *= billboard_scale(VERTEX, MODELVIEW_MATRIX, WORLD_MATRIX, PROJECTION_MATRIX);
	seed = dot(WORLD_MATRIX[3].xyz, vec3(0.731, 1.37, 0.913));  // Each flake its own phase and outline
	flick = 1.0 - flicker * (0.5 + 0.5 * sin(TIME * flicker_speed + seed) * sin(TIME * flicker_speed * 0.63 + seed * 2.1));
}

void fragment() {
	// A hard-edged, ragged flake of its own outline: a bright core, no soft halo.
	vec2 p = UV - vec2(0.5);
	float a = (dot(p, p) > 1e-8) ? atan(p.y, p.x) : 0.0;
	float ragged = 0.38 + 0.06 * sin(a * 2.0 + seed) + 0.04 * sin(a * 3.0 + seed * 1.9);
	float d = length(p);
	float inside = step(d, ragged);  // Additive: black outside adds nothing (no discard, cheaper on mobile)
	vec4 color = COLOR * tint;
	float core = mix(0.55, 1.0, 1.0 - smoothstep(0.0, ragged, d));
	// Additive: the brightness itself is dithered and posterized, as in fx_hit_flash.
	float value = dither_posterize(clamp(color.a * core * flick * intensity, 0.0, 1.0), FRAGCOORD.xy);
	ALBEDO = color.rgb * value * brightness * inside;
}
