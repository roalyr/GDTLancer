# WorldRendering: viewport and rendering settings, plus HUD/jump presentation toggles.
# The 3D world (zone, camera, jump rig) lives in its own viewport, WorldViewContainer/WorldViewport,
# drawn full-screen behind the HUD. Its resolution is a share of the window
# (viewport_downscale_factor) and is stretched to fill it, so the HUD keeps full resolution.
# One camera, one 3D pass; HUD and pointer code convert between the two resolutions with ScreenSpace.

extends Node

const Interp = preload("res://src/core/utils/interp.gd")
const GlobalEnvironment = preload("res://assets/art/environments/global_environment.tres")
const SectorShadowLight = preload("res://src/scenes/game_world/sector_shadow_light.gd")
const SOLID_SHADER = preload("res://assets/art/shaders/solid.gdshader")
const SOLID_FADING_SHADER = preload("res://assets/art/shaders/solid_fading.gdshader")

# This is a section that holds rendering settings.
# Render resolution of the 3D world as a share of the window: 1.0 full, 0.5 half, 0.25 quarter.
# Cycled from the HUD's render scale button (Constants.RENDER_SCALE_STEPS).
var viewport_downscale_factor = 1.0
var viewport_msaa = Viewport.MSAA_DISABLED
var viewport_fxaa = false
var viewport_disable_3d = false
var viewport_sharpen_intensity = 0.0  # GLES2 (the driver) has no sharpening: above 0 it only warns at start
var viewport_keep_3d_linear = false
var viewport_filter_upscaled = false  # Smooth the reduced picture when stretching it (false: crisp pixels)
var projected_target_center_fade_enabled = true
var jump_transition_enabled = true
# CPUParticles on or off, all at once (the HUD's particles button), to spare a slow CPU their
# simulation. Off hides them: a hidden CPUParticles is not simulated, whatever its emitting flag,
# so effects need not know. Particles added while off are hidden as they come; code that shows
# particles itself asks particles_allowed() first.
var particles_enabled = true

const PARTICLES_OFF_META = "particles_off"

var _world_viewport: Viewport = null
var _shadow_light = null
var _generic_materials: Array = []


func _ready():
	Settings.load_file()
	viewport_downscale_factor = float(Settings.get_option("render_scale"))
	if not Settings.is_connected("changed", self, "_on_settings_changed"):
		Settings.connect("changed", self, "_on_settings_changed")
	if not Settings.get_option("particles"):
		call_deferred("set_particles_enabled", false)
	_world_viewport = get_parent().get_node_or_null("WorldViewContainer/WorldViewport")
	if not is_instance_valid(_world_viewport):
		printerr("WorldRendering: no WorldViewContainer/WorldViewport next to it")
		set_process(false)
		return
	_shadow_light = SectorShadowLight.new()
	_shadow_light.name = "SectorShadowLight"
	_world_viewport.add_child(_shadow_light)
	if EventBus and not EventBus.is_connected("zone_loaded", self, "_on_zone_loaded_shadow_style"):
		EventBus.connect("zone_loaded", self, "_on_zone_loaded_shadow_style")
	_world_viewport.disable_3d = viewport_disable_3d
	_world_viewport.sharpen_intensity = viewport_sharpen_intensity
	_world_viewport.keep_3d_linear = viewport_keep_3d_linear
	for key in PICTURE_OPTIONS:
		_apply_option(key, Settings.get_option(key))
	_apply_downscale()
	if Constants.VERBOSE_RUNTIME_LOGS:
		print("Viewport: Is ready")


# The container resizes the world viewport to its own size whenever it is resized; put the
# render resolution back.
func _process(_delta):
	if _world_viewport.size != get_world_render_size_for_window():
		_apply_downscale()


# Options (Settings) that set up the picture, applied at start and as they change.
const PICTURE_OPTIONS = ["pixel_smoothing", "msaa", "fxaa", "glow", "shadows", "shadow_style", "vsync", "frame_cap", "fullscreen", "smooth_motion", "jump_animation", "bracket_fade"]


func _apply_option(key: String, value) -> void:
	if key in WINDOW_OPTIONS and tool_run(get_tree()):
		return
	match key:
		"pixel_smoothing":
			viewport_filter_upscaled = bool(value)
			if is_instance_valid(_world_viewport):
				_world_viewport.get_texture().flags = Texture.FLAG_FILTER if viewport_filter_upscaled else 0
		"msaa":
			viewport_msaa = Constants.MSAA_MODES.get(str(value), Viewport.MSAA_DISABLED)
			if is_instance_valid(_world_viewport):
				_world_viewport.msaa = viewport_msaa
		"fxaa":
			viewport_fxaa = bool(value)
			if is_instance_valid(_world_viewport):
				_world_viewport.fxaa = viewport_fxaa
		"glow":
			GlobalEnvironment.glow_enabled = bool(value)
		"shadows":
			if is_instance_valid(_shadow_light):
				_shadow_light.apply_quality(str(value))
		"shadow_style":
			_apply_shadow_style(str(value))
		"vsync":
			OS.vsync_enabled = bool(value)
		"frame_cap":
			Engine.target_fps = int(value)
		"fullscreen":
			if not OS.get_name() in ["Android", "iOS"]:  # Always full there
				OS.window_fullscreen = bool(value)
		"smooth_motion":
			Interp.set_enabled(get_tree(), bool(value))
		"jump_animation":
			jump_transition_enabled = bool(value)
		"bracket_fade":
			projected_target_center_fade_enabled = bool(value)


# Options a tool run leaves alone (tool_run): it switches vsync off itself, since a hidden window's
# vsync holds it to about a frame a second, and runs uncapped in no window. Applying the player's
# vsync and frame cap when the world loaded held evolution's islands to a quarter of their pace
# overnight (2026-11-22 to 11-23, screens asleep).
const WINDOW_OPTIONS = ["vsync", "frame_cap", "fullscreen"]


# True in a tool run (godot -s tools/<tool>.gd: evolution, islands, soak, the balance runs, the
# tests): its main loop is the tool's script. The game's is a plain SceneTree.
static func tool_run(tree: SceneTree) -> bool:
	return tree != null and tree.get_script() != null


# Options (Settings) as they change: particles, render scale, hit effects and the picture's.
func _on_settings_changed(key: String, value) -> void:
	if key in PICTURE_OPTIONS:
		_apply_option(key, value)
		return
	match key:
		"particles":
			set_particles_enabled(bool(value))
		"render_scale":
			set_downscale_factor(float(value))
		"hit_effects":
			for body in get_tree().get_nodes_in_group("agent_body"):
				if body.has_method("set_hit_effects"):
					body.set_hit_effects(Settings.hit_effects_shown_for(body))
		"max_hull_marks":
			for body in get_tree().get_nodes_in_group("agent_body"):
				if body.has_method("set_max_hull_marks"):
					body.set_max_hull_marks(int(value))


func set_downscale_factor(factor: float) -> void:
	viewport_downscale_factor = factor
	_apply_downscale()


# Steps to the next render scale in Constants.RENDER_SCALE_STEPS (wrapping around) and returns it.
func cycle_downscale_factor() -> float:
	var steps: Array = Constants.RENDER_SCALE_STEPS
	var index: int = steps.find(viewport_downscale_factor)
	set_downscale_factor(steps[(index + 1) % steps.size()])
	return viewport_downscale_factor


func set_particles_enabled(enabled: bool) -> void:
	particles_enabled = enabled
	var tree := get_tree()
	if enabled:
		tree.remove_meta(PARTICLES_OFF_META)
		if tree.is_connected("node_added", self, "_on_node_added"):
			tree.disconnect("node_added", self, "_on_node_added")
	else:
		tree.set_meta(PARTICLES_OFF_META, true)
		if not tree.is_connected("node_added", self, "_on_node_added"):
			tree.connect("node_added", self, "_on_node_added")
	# Switching on shows every emitter again: ones kept out of sight on purpose (camera dust during
	# a jump, the jump rig's when idle) sit under a hidden container, which keeps them hidden.
	var stack: Array = [tree.root]
	while not stack.empty():
		var node: Node = stack.pop_back()
		if node is CPUParticles:
			node.visible = enabled
		stack.append_array(node.get_children())


# False while particles are switched off: code that shows particles itself checks this first.
static func particles_allowed(tree: SceneTree) -> bool:
	return not tree.has_meta(PARTICLES_OFF_META)


func _on_node_added(node: Node) -> void:
	if node is CPUParticles:
		node.visible = false


# The switch lives on the tree: do not leave it off without its keeper (a new game starts with it on).
func _exit_tree() -> void:
	var tree := get_tree()
	tree.remove_meta(PARTICLES_OFF_META)
	if tree.is_connected("node_added", self, "_on_node_added"):
		tree.disconnect("node_added", self, "_on_node_added")


func get_world_render_size_for_window() -> Vector2:
	return (OS.window_size * viewport_downscale_factor).floor()


func _apply_downscale() -> void:
	if not is_instance_valid(_world_viewport):
		return
	_world_viewport.size = get_world_render_size_for_window()
	if Constants.VERBOSE_RUNTIME_LOGS:
		print("Viewport: world renders at ", _world_viewport.size, " for a ", OS.window_size, " window")


func _on_zone_loaded_shadow_style(_zone_node, _zone_path = "", _agent_container = null) -> void:
	_apply_shadow_style(str(Settings.get_option("shadow_style")))


func _apply_shadow_style(style: String) -> void:
	var dither: float = 1.0 if style == "dithered" else 0.0
	if _generic_materials.empty():
		var dir := Directory.new()
		if dir.open("res://assets/art/materials_generic") == OK:
			dir.list_dir_begin(true, true)
			var file_name: String = dir.get_next()
			while file_name != "":
				if file_name.begins_with("mat_") and file_name.ends_with(".tres"):
					var mat = load("res://assets/art/materials_generic/" + file_name)
					if mat is ShaderMaterial and (mat.shader == SOLID_SHADER or mat.shader == SOLID_FADING_SHADER):
						_generic_materials.append(mat)
				file_name = dir.get_next()
			dir.list_dir_end()
	for mat in _generic_materials:
		if is_instance_valid(mat):
			mat.set_shader_param("shadow_dither", dither)
	if is_instance_valid(GlobalRefs.current_zone):
		_apply_shadow_dither_recursive(GlobalRefs.current_zone, dither)


func _apply_shadow_dither_recursive(node: Node, dither: float) -> void:
	if node is MeshInstance:
		for mat in [node.material_override]:
			if mat is ShaderMaterial and (mat.shader == SOLID_SHADER or mat.shader == SOLID_FADING_SHADER):
				mat.set_shader_param("shadow_dither", dither)
		if node.mesh != null:
			for s in range(node.mesh.get_surface_count()):
				var mat = node.get_active_material(s)
				if mat is ShaderMaterial and (mat.shader == SOLID_SHADER or mat.shader == SOLID_FADING_SHADER):
					mat.set_shader_param("shadow_dither", dither)
	for child in node.get_children():
		_apply_shadow_dither_recursive(child, dither)
