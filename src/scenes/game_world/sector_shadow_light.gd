# SectorShadowLight: local DirectionalLight tracking the dominant star near the player/camera.
# Space star OmniLights have omni_range = 300 km, which cannot cast sharp shadows across 17 m ships.
# Instead, this proxy DirectionalLight casts shadows in a tight local radius around the player,
# suppresses the active star's OmniLight by (1 - _blend) to avoid double-lighting, and smoothly
# blends between stars in multi-star sectors (e.g. Lywin) using hysteresis.

extends DirectionalLight

const Interp = preload("res://src/core/utils/interp.gd")

const STAR_OMNI_MIN_RANGE = 50000.0
const SWITCH_HYSTERESIS = 1.15
const BLEND_SPEED = 1.8
const DIR_UPDATE_MIN_ANGLE_RAD = 0.00872665  # ~0.5 deg: lock light basis for stable shadow texel snapping

var _zone: Node = null
var _star_lights: Array = []
var _base_energies: Dictionary = {}  # instance_id -> float
var _active_star: OmniLight = null
var _target_star: OmniLight = null
var _blend: float = 0.0
var _enabled: bool = false
var _applied_dir: Vector3 = Vector3.ZERO


func _ready() -> void:
	Interp.keep_out(self)
	if EventBus:
		EventBus.connect("zone_loaded", self, "_on_zone_loaded")
		EventBus.connect("zone_unloading", self, "_on_zone_unloading")
	apply_settings(str(Settings.get_option("shadows")), str(Settings.get_option("shadow_quality")))


func _on_zone_loaded(zone_node, _zone_path = "", _agent_container = null) -> void:
	_scan_stars(zone_node)


func _on_zone_unloading(_zone_node = null) -> void:
	_restore_all_stars()
	_zone = null
	_star_lights.clear()
	_base_energies.clear()
	_active_star = null
	_target_star = null
	_blend = 0.0
	_applied_dir = Vector3.ZERO
	visible = false


func apply_settings(range_level: String, quality_level: String) -> void:
	var max_dist: float = float(Constants.SHADOW_RANGE_DISTANCES.get(range_level, 0.0))
	_enabled = max_dist > 0.0
	var preset: Dictionary = Constants.SHADOW_QUALITY_PRESETS.get(quality_level, Constants.SHADOW_QUALITY_PRESETS["medium"])
	shadow_enabled = _enabled
	directional_shadow_mode = preset.mode
	directional_shadow_depth_range = DirectionalLight.SHADOW_DEPTH_RANGE_STABLE
	directional_shadow_blend_splits = false
	directional_shadow_bias_split_scale = 0.25
	shadow_reverse_cull_face = true
	directional_shadow_split_1 = float(preset.split_1)
	directional_shadow_split_2 = float(preset.split_2)
	directional_shadow_split_3 = float(preset.split_3)
	directional_shadow_max_distance = max(max_dist, 1.0)
	shadow_bias = float(preset.bias)
	directional_shadow_normal_bias = float(preset.normal_bias)
	if _enabled:
		if GlobalRefs.current_zone != _zone:
			_scan_stars(GlobalRefs.current_zone)
		visible = true
	else:
		visible = false
		_restore_all_stars()
		_active_star = null
		_target_star = null
		_blend = 0.0
		_applied_dir = Vector3.ZERO


func _scan_stars(zone: Node) -> void:
	_restore_all_stars()
	_zone = zone
	_star_lights.clear()
	_base_energies.clear()
	_active_star = null
	_target_star = null
	_blend = 0.0
	_applied_dir = Vector3.ZERO
	if not is_instance_valid(zone):
		return
	_collect_stars(zone)


func _collect_stars(node: Node) -> void:
	if node.name == "StarsphereSlot":
		_disable_shadows_recursive(node)
		return
	if node is OmniLight and node.omni_range >= STAR_OMNI_MIN_RANGE:
		_star_lights.append(node)
		_base_energies[node.get_instance_id()] = node.light_energy
		if node.get_parent() != null:
			_disable_shadows_recursive(node.get_parent())
	for child in node.get_children():
		_collect_stars(child)


func _disable_shadows_recursive(node: Node) -> void:
	if node is GeometryInstance:
		node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_disable_shadows_recursive(child)


func _restore_all_stars() -> void:
	for star in _star_lights:
		if is_instance_valid(star):
			var base_e = _base_energies.get(star.get_instance_id())
			if base_e != null:
				star.light_energy = float(base_e)


func _star_strength(star: OmniLight, pos: Vector3) -> float:
	var base_e: float = float(_base_energies.get(star.get_instance_id(), 1.0))
	var dist: float = pos.distance_to(star.global_transform.origin)
	var att: float = pow(clamp(1.0 - dist / max(star.omni_range, 1.0), 0.0, 1.0), star.omni_attenuation)
	return base_e * att


func _process(delta: float) -> void:
	if not _enabled:
		return
	if GlobalRefs.current_zone != _zone:
		_scan_stars(GlobalRefs.current_zone)
	var alive: Array = []
	for star in _star_lights:
		if is_instance_valid(star):
			alive.append(star)
	_star_lights = alive
	if _star_lights.empty():
		visible = false
		return

	var focus_pos: Vector3 = Vector3.ZERO
	if is_instance_valid(GlobalRefs.player_agent_body) and GlobalRefs.player_agent_body.is_inside_tree():
		focus_pos = Interp.origin(GlobalRefs.player_agent_body)
	elif is_instance_valid(GlobalRefs.main_camera) and GlobalRefs.main_camera.is_inside_tree():
		focus_pos = GlobalRefs.main_camera.global_transform.origin

	var best_star: OmniLight = null
	var best_strength: float = -1.0
	for star in _star_lights:
		var strength: float = _star_strength(star, focus_pos)
		if strength > best_strength:
			best_strength = strength
			best_star = star

	if best_star == null:
		visible = false
		return

	if is_instance_valid(_active_star) and best_star != _active_star:
		var active_strength: float = _star_strength(_active_star, focus_pos)
		if best_strength <= active_strength * SWITCH_HYSTERESIS:
			best_star = _active_star

	if not is_instance_valid(_active_star):
		_active_star = best_star
		_target_star = best_star
		_blend = 1.0
	else:
		_target_star = best_star
		if _active_star != _target_star:
			_blend = max(0.0, _blend - delta * BLEND_SPEED)
			if _blend <= 0.0:
				var old_base = _base_energies.get(_active_star.get_instance_id())
				if old_base != null:
					_active_star.light_energy = float(old_base)
				_active_star = _target_star
				_applied_dir = Vector3.ZERO
		else:
			_blend = min(1.0, _blend + delta * BLEND_SPEED)

	for star in _star_lights:
		if star != _active_star:
			var other_base = _base_energies.get(star.get_instance_id())
			if other_base != null:
				star.light_energy = float(other_base)

	var active_base: float = float(_base_energies.get(_active_star.get_instance_id(), 1.0))
	var eff: float = _star_strength(_active_star, focus_pos)
	_active_star.light_energy = active_base * (1.0 - _blend)
	light_color = _active_star.light_color
	light_energy = eff * _blend
	visible = _blend > 0.001

	var offset: Vector3 = focus_pos - _active_star.global_transform.origin
	var dir: Vector3 = offset.normalized() if offset.length() > 0.001 else Vector3(0.0, -1.0, -1.0).normalized()
	if _applied_dir == Vector3.ZERO or _applied_dir.angle_to(dir) >= DIR_UPDATE_MIN_ANGLE_RAD:
		_applied_dir = dir
		var up: Vector3 = Vector3.UP if abs(dir.y) < 0.99 else Vector3.RIGHT
		look_at_from_position(Vector3.ZERO, dir, up)
