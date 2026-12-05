// Nebula: an additive cloud shell seen from inside (cull_front). Triplanar normal noise
// (normal_noise) fakes relief in the colour, with rim and ambient colours on top; fades in past
// fade_distance_near and out toward fade_distance_far, and dithers away where faint.
shader_type spatial;
render_mode blend_add, cull_front, depth_draw_opaque, unshaded;

uniform vec4 albedo : hint_color;
uniform vec4 albedo_rim : hint_color;
uniform vec4 albedo_ambient : hint_color;

uniform float normal_intensity : hint_range(-1.0, 1.0) = 1.0;
uniform float normal_detail_power : hint_range(0.0, 5.0) = 1.0;
uniform float normal_detail_factor : hint_range(0.0, 5.0) = 0.1;
uniform float normal_strength : hint_range(0.0, 5.0) = 1.0;
uniform float normal_detail_clamp : hint_range(0.0, 1.0) = 1.0;

uniform float rim_factor : hint_range(0.0, 5.0) = 1.0;
uniform float rim_strength : hint_range(0.0, 5.0) = 1.0;
uniform float rim_exponent : hint_range(0.0, 5.0) = 1.0;
uniform float rim_ambient_exponent : hint_range(0.0, 5.0) = 1.0;

uniform float fade_distance_near = 1e5;
uniform float fade_distance_far = 1e6;
uniform float fade_power = .2;

// Dither and posterization (the dither block).
uniform float dither_strength = 0.50;
uniform float posterization_levels = 80.0;

uniform float uv1_blend_sharpness = 10.0;

uniform float normal_detail_uv1_scale = 1.0;
uniform vec3 normal_detail_uv1_offset = vec3(0.0);

uniform sampler2D normal_noise;

const float pi = 3.1415926535;

varying vec3 normal_detail_uv1_triplanar_pos;
varying vec3 uv1_power_normal;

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
	vec3 normal = NORMAL;
	TANGENT = vec3(0.0,0.0,-1.0) * abs(normal.x);
	TANGENT+= vec3(1.0,0.0,0.0) * abs(normal.y);
	TANGENT+= vec3(1.0,0.0,0.0) * abs(normal.z);
	TANGENT = normalize(TANGENT);
	BINORMAL = vec3(0.0,1.0,0.0) * abs(normal.x);
	BINORMAL+= vec3(0.0,0.0,-1.0) * abs(normal.y);
	BINORMAL+= vec3(0.0,1.0,0.0) * abs(normal.z);
	BINORMAL = normalize(BINORMAL);
	uv1_power_normal=pow(max(abs(NORMAL), vec3(1e-4)),vec3(uv1_blend_sharpness));
	normal_detail_uv1_triplanar_pos = VERTEX * pow(2.0, normal_detail_uv1_scale) + normal_detail_uv1_offset;
	uv1_power_normal/=dot(uv1_power_normal,vec3(1.0));
	normal_detail_uv1_triplanar_pos *= vec3(1.0,-1.0, 1.0);
	
	// Non-linear perspective
	VERTEX = nlp_scale(VERTEX, MODELVIEW_MATRIX);
}

vec4 triplanar_texture(sampler2D p_sampler,vec3 p_weights,vec3 p_triplanar_pos) {
	vec4 samp=vec4(0.0);
	samp+= texture(p_sampler,p_triplanar_pos.xy) * p_weights.z;
	samp+= texture(p_sampler,p_triplanar_pos.xz) * p_weights.y;
	samp+= texture(p_sampler,p_triplanar_pos.zy * vec2(-1.0,1.0)) * p_weights.x;
	return samp;
}

void fragment()
{
	// Get tangent, binormal and normal of the vertex.
	vec3 N = normalize(NORMAL);
	vec3 T = normalize(TANGENT);
	vec3 B = normalize(BINORMAL);

	// Get texture data.
	// Normal textures.
	vec4 nm_detail_minor_noise = triplanar_texture(
		normal_noise,
		uv1_power_normal,
		normal_detail_uv1_triplanar_pos);
	vec3 nm_detail_minor_noise_normalized = normalize(nm_detail_minor_noise.rgb * 2.0 - 1.0);
	vec3 nm_normal_detail_view = sign(normal_intensity)*normalize(mat3(T, B, normal_intensity*N) * nm_detail_minor_noise_normalized);

	// Calculate the dot product between the normal and view direction.
	float dt = clamp(abs(dot(NORMAL, VIEW)), 1e-6, 1.0);
	float dt_normal_detail = clamp(abs(dot(nm_normal_detail_view, VIEW)), 1e-6, 1.0);

	// Attenuate the dot product.
	float rim_normal_detail = clamp((dt_normal_detail), 1e-6, 1.0);
	float rim = clamp(pow(dt,rim_exponent), 1e-6, 1.0);
	float rim_ambient = clamp(pow(dt,rim_ambient_exponent), 1e-6, 1.0);
	
	ALBEDO = albedo.rgb;

	// Emulate normal map
	float normal_mask = clamp(1.0 - pow(max((1.0-rim_normal_detail) * normal_detail_power, 1e-4), normal_detail_factor), 1e-6, normal_detail_clamp);
	ALBEDO *= normal_strength * normal_mask;

	// Apply rim
	float rim_mask = pow(max((1.0 - rim)*rim, 1e-4), rim_factor);
	ALBEDO += rim_strength * rim_mask * normal_mask * albedo_rim.rgb;

	// Fade near and far.
	float dist = length(VERTEX);
	float fade_out = clamp(smoothstep(fade_distance_far, 0.0, dist), 1e-6, 1.0); // fades out
	float fade_in = clamp(smoothstep(0.0, fade_distance_near, dist), 1e-6, 1.0); // fades in
	float fade = pow(fade_in*fade_out, fade_power);

	// Apply fade to base + rim first, then add ambient — so all terms scale by fade¹ equally.
	// Previously ambient was added before ALBEDO*=fade, giving it an unintended fade² weight.
	ALBEDO *= fade;
	ALBEDO += rim_ambient * albedo_ambient.rgb * (1.0 - rim_mask) * (1.0 - normal_mask) * fade;

	// Distance fade discard
	if (fade < bayer_at(FRAGCOORD.xy) * 0.05) {
		discard;
	}

	// Clamp before dithering so saturated channels have full headroom for the dither offset.
	// Bi-directional Bayer dithering and posterization on the fully composed color.
	ALBEDO = dither_posterize3(ALBEDO, FRAGCOORD.xy);
}