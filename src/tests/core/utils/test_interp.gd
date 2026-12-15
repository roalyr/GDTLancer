extends "res://addons/gut/test.gd"

const Interp = preload("res://src/core/utils/interp.gd")
const SoundEffects = preload("res://src/core/sound/sound_effects.gd")
const LaserHitScene = preload("res://scenes/prefabs/effects/laser_hit.tscn")
const LaserBeam = preload("res://src/core/agents/effects/laser_beam.gd")
const StarsphereSlot = preload("res://src/scenes/game_world/starsphere_slot.gd")
const SectorShadowLight = preload("res://src/scenes/game_world/sector_shadow_light.gd")

const _PROCESS_TRANSFORM_ALLOWLIST := [
	"res://src/scenes/camera/components/camera_particles_controller.gd",  # Child of OrbitCamera (inherits OFF)
]


func test_project_physics_interpolation_is_enabled():
	assert_true(bool(ProjectSettings.get_setting("physics/common/physics_interpolation")), "Project physics interpolation is enabled")
	assert_eq(float(ProjectSettings.get_setting("physics/common/physics_jitter_fix")), 0.0, "Legacy physics jitter fix stays 0.0 when interpolation is on")
	assert_true(Interp.enabled(), "Interp.enabled() reflects enabled physics interpolation")


func test_sound_listener_is_kept_out_of_interpolation():
	var sfx = SoundEffects.new()
	add_child_autofree(sfx)
	assert_true(is_instance_valid(sfx._listener), "SoundEffects creates a Listener child")
	assert_eq(sfx._listener.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "Sound listener opts out of physics interpolation")


func test_laser_hit_light_stays_interpolatable():
	var hit = LaserHitScene.instance()
	hit.damage = 10.0
	add_child_autofree(hit)
	assert_ne(hit.get_node("Light").physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "Laser hit light stays eligible for physics interpolation")


func test_render_frame_nodes_are_kept_out():
	var from_node := Spatial.new()
	var to_node := Spatial.new()
	add_child_autofree(from_node)
	add_child_autofree(to_node)
	var beam = LaserBeam.new()
	beam.setup(from_node, to_node, Vector3.ZERO, Color.white)
	add_child_autofree(beam)
	assert_eq(beam.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "LaserBeam opts out of physics interpolation")

	var starsphere = StarsphereSlot.new()
	add_child_autofree(starsphere)
	assert_eq(starsphere.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "StarsphereSlot opts out of physics interpolation")

	var shadow_light = SectorShadowLight.new()
	add_child_autofree(shadow_light)
	assert_eq(shadow_light.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "SectorShadowLight opts out of physics interpolation")


func test_tracked_body_interpolates_single_tick_span_across_multi_tick_frames():
	var LooseLance = load("res://src/core/agents/components/loose_lance.gd")
	var body = LooseLance.new()
	add_child_autofree(body)
	body.global_transform.origin = Vector3.ZERO
	Interp.placed(body)
	# Simulate 2 physics ticks in one render frame: x = 0 -> 10 -> 20
	Interp.track_step(body, Transform(Basis(), Vector3(10, 0, 0)))
	Interp.track_step(body, Transform(Basis(), Vector3(20, 0, 0)))
	body.global_transform.origin = Vector3(20, 0, 0)
	assert_almost_eq(body._interp_prev.origin.x, 10.0, 0.001, "Previous transform is from the last tick (x=10), not 2 ticks ago (x=0)")
	assert_almost_eq(body._interp_curr.origin.x, 20.0, 0.001, "Current transform is x=20")
	var expected_x: float = lerp(10.0, 20.0, Engine.get_physics_interpolation_fraction())
	assert_almost_eq(Interp.origin(body).x, expected_x, 0.001, "Interp.origin spans only the last 1 tick")
	# Teleport / placed() snaps both prev and curr
	body.global_transform.origin = Vector3(100, 0, 0)
	Interp.placed(body)
	assert_almost_eq(Interp.origin(body).x, 100.0, 0.001, "Interp.placed snaps tracked body to new origin")


func test_process_transform_writers_opt_out_of_interpolation():
	var files: Array = []
	_collect_gd_files("res://src", files)
	var offenders: Array = []
	for path in files:
		if path.begins_with("res://src/tests/") or path in _PROCESS_TRANSFORM_ALLOWLIST:
			continue
		var source: String = _read_text(path)
		if _writes_transform_in_process(source) and source.find("Interp.keep_out(") == -1:
			offenders.append(path)
	assert_eq(offenders, [], "Scripts that move 3D transforms in _process must call Interp.keep_out()")


static func _collect_gd_files(dir_path: String, out: Array) -> void:
	var dir := Directory.new()
	if dir.open(dir_path) != OK:
		return
	dir.list_dir_begin(true, true)
	var entry: String = dir.get_next()
	while entry != "":
		var full: String = dir_path + "/" + entry
		if dir.current_is_dir():
			_collect_gd_files(full, out)
		elif entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()


static func _read_text(path: String) -> String:
	var f := File.new()
	if f.open(path, File.READ) != OK:
		return ""
	var text: String = f.get_as_text()
	f.close()
	return text


static func _writes_transform_in_process(source: String) -> bool:
	var in_process := false
	for raw_line in source.split("\n"):
		var stripped: String = raw_line.strip_edges()
		if not in_process:
			if stripped.begins_with("func _process("):
				in_process = true
			continue
		if raw_line.begins_with("func ") or raw_line.begins_with("static func ") or raw_line.begins_with("class "):
			in_process = false
			continue
		if stripped == "" or stripped.begins_with("#"):
			continue
		var code: String = stripped.split("#")[0]
		if (
			code.find("global_transform") != -1 and code.find("=") != -1
			or code.find(".translation") != -1 and code.find("=") != -1
			or code.find(".global_position") != -1 and code.find("=") != -1
			or code.find("look_at") != -1
			or code.find("rotate_y(") != -1
			or code.find(".rotate(") != -1
		):
			return true
	return false
