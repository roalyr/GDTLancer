// Solid: opaque, lit surfaces (ships, rocks, stations, planets) using standard PBR lighting
// (albedo, emission, specular, metallic, roughness).
// - Colour: `albedo` times the vertex colour (white on meshes without one), plus emission.
// - Optional triplanar detail (scratches, dirt: detail_texture's green channel lightens or darkens
//   by detail_paint_strength) and normal map (detail_normal_strength). Each is sampled only while
//   its strength is not 0, so untextured materials skip the texture reads.
// - Farther than NLP's scale_start, NLP shrinks it. No distance fade: nothing drawn with this shader
//   is ever fade_start (300 km) from the camera, and a `discard` anywhere in a shader turns off early
//   depth rejection for everything drawn with it on phone (tile) GPUs. Bodies that can be that far
//   (planets, moons) use solid_fading.gdshader, the same shader with the fade. The fade_* uniforms
//   stay (unused) so materials can move between the two. Both are built from the solid_* blocks of
//   shader_common.glsl.
shader_type spatial;
render_mode blend_mix, cull_back, depth_draw_opaque;

// @common solid_head
// The solid shaders' uniforms and varyings (solid.gdshader, solid_fading.gdshader).
uniform vec4 albedo : hint_color = vec4(0.3, 0.3, 0.3, 1.0);
uniform vec4 emission : hint_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_strength : hint_range(0.0, 500.0, 0.1) = 1.0;
uniform float specular : hint_range(0.0, 10.0) = 0.5;
uniform float metallic : hint_range(-3.0, 3.0) = 0.0;
uniform float roughness : hint_range(-10.0, 10.0) = -0.8;

// Triplanar detail, in the model's own space.
uniform sampler2D detail_texture : hint_white;  // Green channel: scratches, dirt
uniform sampler2D normal_texture : hint_normal;
uniform float detail_paint_scale = 1.0;
uniform float detail_paint_strength : hint_range(-1.0, 1.0) = 0.0;  // 0: off; < 0 darkens, > 0 lightens
uniform float detail_paint_contrast : hint_range(0.1, 10.0) = 1.0;
uniform float detail_normal_scale = 1.0;
uniform float detail_normal_strength : hint_range(-5.0, 5.0) = 0.0;  // 0: off
uniform float uv_triplanar_sharpness : hint_range(0.0, 100.0) = 10.0;
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_offset = vec3(0.0);

// Distance fade: smoothly faded out between fade_start and fade_start * fade_end_mul.
uniform float fade_start = 300000.0;
uniform float fade_end_mul = 5.0;
uniform float fade_power = 2.0;

varying vec3 uv_triplanar_pos;
varying vec3 uv_power_normal;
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

// @common solid_body
vec4 triplanar_texture(sampler2D p_sampler, vec3 p_weights, vec3 p_pos) {
	vec4 samp = vec4(0.0);
	samp += texture(p_sampler, p_pos.xy) * p_weights.z;
	samp += texture(p_sampler, p_pos.xz) * p_weights.y;
	samp += texture(p_sampler, p_pos.zy * vec2(-1.0, 1.0)) * p_weights.x;
	return samp;
}

void vertex() {
	// Triplanar mapping in model space, before NLP, so the detail stays put on the surface.
	TANGENT = normalize(vec3(0.0, 0.0, -1.0) * abs(NORMAL.x) + vec3(1.0, 0.0, 0.0) * abs(NORMAL.y) + vec3(1.0, 0.0, 0.0) * abs(NORMAL.z));
	BINORMAL = normalize(vec3(0.0, 1.0, 0.0) * abs(NORMAL.x) + vec3(0.0, 0.0, -1.0) * abs(NORMAL.y) + vec3(0.0, 1.0, 0.0) * abs(NORMAL.z));
	uv_power_normal = pow(max(abs(NORMAL), vec3(1e-4)), vec3(uv_triplanar_sharpness));
	uv_power_normal /= dot(uv_power_normal, vec3(1.0));
	uv_triplanar_pos = (VERTEX * uv_scale + uv_offset) * vec3(1.0, -1.0, 1.0);

	VERTEX = nlp_scale(VERTEX, MODELVIEW_MATRIX);
}
// @end

void fragment() {
// @common solid_surface
	vec3 color = albedo.rgb * COLOR.rgb;
	if (detail_paint_strength != 0.0) {
		float detail = pow(max(triplanar_texture(detail_texture, uv_power_normal, uv_triplanar_pos * detail_paint_scale).g, 1e-4), detail_paint_contrast);
		color = max(color + vec3(detail * detail_paint_strength), vec3(0.0));
	}
	ALBEDO = color;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	if (detail_normal_strength != 0.0) {
		NORMALMAP = triplanar_texture(normal_texture, uv_power_normal, uv_triplanar_pos * detail_normal_scale).rgb;
		NORMALMAP_DEPTH = detail_normal_strength;
	}
	EMISSION = emission.rgb * COLOR.rgb * emission_strength;
// @end
}
