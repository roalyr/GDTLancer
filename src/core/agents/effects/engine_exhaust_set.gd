# EngineExhaustSet: drives a ship's engine exhausts (EngineExhaust children, from
# scenes/prefabs/effects/engine_exhaust.tscn) from its thrust, as the legacy project did: the
# plume stretches out behind the nozzle and widens up to a cap as thrust rises, and every
# exhaust shape brightens with it; an idle engine keeps a faint nozzle glow, a wreck none.
# A ship has a main nozzle facing each way (ShipModel.NOZZLE_DIRECTIONS): each exhaust burns by how
# much of the thrust pushes away from it (its own +Z is where its exhaust points; the ship's
# get_engine_thrust(), in ship space), so a ship flying sideways burns its side nozzles. Speed along
# that push makes the plume longer and slimmer (up to ENGINE_PLUME_SPEED_STRETCH at top speed). A
# burning plume is at least ENGINE_PLUME_BURN_LENGTH, whichever way it points: its length says the
# nozzle burns, its brightness how hard (thrust) and how fast it goes that way (fainter when slow,
# ENGINE_PLUME_STANDSTILL_ALPHA). A ship holding a pace sideways, on a little thrust, shows a side
# plume as long as a rear one would be, only fainter; never a flat one. Speed is a share of the
# cruise top speed (the afterburner out), so lighting one never shortens the plume; while it is lit
# the pushing exhausts stretch further (ENGINE_PLUME_AFTERBURNER_STRETCH) and burn brighter. A host without
# get_engine_thrust (a missile) pushes straight ahead at get_engine_activity().
# Sits on the ship scene's "Engines" node; exhausts facing the same way share one set of material
# copies (one per ship and direction), so ships and directions do not change each other's glow.
# Settings "engine_exhausts" off: a ship's exhausts are hidden and not worked out (a missile's stay:
# its plume is how an inbound one is seen).

extends Spatial
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const NOZZLE_GLOW_MATERIAL = preload("res://assets/art/materials_generic/glow_nozzle.tres")

var _groups: Array = []  # [{"push": Vector3 (ship space), "exhausts": [Spatial], "materials": [ShaderMaterial], "thrust", "speed"}]
var _agent: Node = null
var _view_detail: Node = null
var _nozzle_glow_mat: ShaderMaterial = null
var _nozzle_glow_base: float = 0.0
var _nozzle_glow_last: float = -1.0
var _materials_bound: bool = false


func _ready() -> void:
	_agent = _find_agent()
	if is_instance_valid(_agent):
		_view_detail = _agent.get_node_or_null("ViewDetail")
	for engine in get_children():
		if not engine is Spatial:
			continue
		var exhaust: Vector3 = (transform.basis * engine.transform.basis).z.normalized()
		for node in _all_nodes(engine):
			if node is MeshInstance:
				node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		var key: String = "%.2f,%.2f,%.2f" % [exhaust.x, exhaust.y, exhaust.z]
		var group = null
		for existing in _groups:
			if existing.key == key:
				group = existing
				break
		if group == null:
			group = {"key": key, "push": -exhaust, "exhausts": [], "plumes": [], "nozzles": [], "materials": [], "plume_materials": [], "thrust": -2.0, "speed": -1.0, "boost": false}
			_groups.append(group)
		group.exhausts.append(engine)
		var plume_shapes = engine.get_node_or_null("PlumeShapes")
		if plume_shapes != null:
			group.plumes.append(plume_shapes)
		var nozzle_shapes = engine.get_node_or_null("NozzleShapes")
		if nozzle_shapes != null:
			group.nozzles.append(nozzle_shapes)
	Settings.connect("changed", self, "_on_settings_changed")
	_show_setting()


func _bind_materials_if_needed() -> void:
	if _materials_bound:
		return
	_materials_bound = true
	for group in _groups:
		var copies := {}
		for engine in group.exhausts:
			var plume_shapes = engine.get_node_or_null("PlumeShapes")
			for node in _all_nodes(engine):
				if node is MeshInstance and node.material_override is ShaderMaterial:
					if not copies.has(node.material_override):
						var copy: ShaderMaterial = node.material_override.duplicate()
						copies[node.material_override] = copy
						if plume_shapes != null and plume_shapes.is_a_parent_of(node):
							group.plume_materials.append(copy)  # The plume's: faint at low speed
						else:
							group.materials.append(copy)  # The nozzle's
					node.material_override = copies[node.material_override]
	_bind_hull_nozzle_glow()
	for group in _groups:
		_apply(group, 0.0, 0.0, false)


func _bind_hull_nozzle_glow() -> void:
	var root: Node = get_parent()
	if root == null:
		return
	var stack: Array = [root]
	while not stack.empty():
		var node: Node = stack.pop_back()
		if node == self:
			continue
		if node is MeshInstance:
			var ovr = node.material_override
			if _is_nozzle_glow_mat(ovr):
				node.material_override = _ensure_nozzle_glow_copy(ovr)
			if node.mesh != null:
				for s in range(node.mesh.get_surface_count()):
					var smat = node.get_surface_material(s)
					if smat == null:
						smat = node.mesh.surface_get_material(s)
					if _is_nozzle_glow_mat(smat):
						node.set_surface_material(s, _ensure_nozzle_glow_copy(smat))
		for child in node.get_children():
			stack.append(child)
	if _nozzle_glow_mat != null:
		_nozzle_glow_mat.set_shader_param("emission_strength", 0.0)
		_nozzle_glow_last = 0.0


static func _is_nozzle_glow_mat(mat) -> bool:
	if not (mat is ShaderMaterial):
		return false
	return mat == NOZZLE_GLOW_MATERIAL or mat.resource_name.to_lower() == "engine nozzle glow"


func _ensure_nozzle_glow_copy(mat: ShaderMaterial) -> ShaderMaterial:
	if _nozzle_glow_mat == null:
		_nozzle_glow_mat = mat.duplicate()
		var base_val = _nozzle_glow_mat.get_shader_param("emission_strength")
		_nozzle_glow_base = float(base_val) if base_val != null and float(base_val) > 0.0 else 1.6
	return _nozzle_glow_mat


func _on_settings_changed(key: String, _value) -> void:
	if key == "engine_exhausts":
		_show_setting()


# Shown and worked out, or (hidden by Settings "engine_exhausts" on a ship) neither.
func _show_setting() -> void:
	var shown: bool = Settings.exhausts_shown_for(_agent)
	visible = shown
	set_physics_process(shown)
	if shown:
		_bind_materials_if_needed()
		for group in _groups:
			group.thrust = -2.0  # Redrawn at the next frame, whatever changed while hidden
		_nozzle_glow_last = -1.0
	elif _nozzle_glow_mat != null:
		_nozzle_glow_mat.set_shader_param("emission_strength", 0.0)
		_nozzle_glow_last = 0.0


# Timed as the profiler's "exhaust" section (FrameProfiler; free when none runs).
func _physics_process(_delta: float) -> void:
	if not is_visible_in_tree():
		return
	if _view_detail == null and is_instance_valid(_agent):
		_view_detail = _agent.get_node_or_null("ViewDetail")
	if is_instance_valid(_view_detail) and _view_detail.get("_last_fov") != null and float(_view_detail._last_fov) > 0.0 and _view_detail.band >= Constants.VIEW_DOT:
		return
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "exhaust")
	_burn(_delta)
	FrameProfiler.end(tree, "exhaust")


func _burn(_delta: float) -> void:
	var thrust := Vector3.ZERO  # Ship space, length 0 idle .. 1 full burn
	var velocity := Vector3.ZERO  # Ship space, shares of top speed
	var dead := false
	var boost := false  # The afterburner lit
	if is_instance_valid(_agent):
		dead = _agent.get("is_wreck") == true
		var basis: Basis = _agent.global_transform.basis.orthonormalized()
		if _agent.has_method("get_engine_thrust"):
			thrust = _agent.get_engine_thrust()
		else:
			thrust = Vector3.FORWARD * _agent.get_engine_activity()
		var top: float = _agent.get_cruise_top_speed() if _agent.has_method("get_cruise_top_speed") else _agent.get_top_speed()
		velocity = basis.xform_inv(_agent.linear_velocity) / max(top, 1.0)
		boost = _agent.get("afterburner_lit") == true  # A missile has none: bool(null) would stop every frame here
	for group in _groups:
		var push: float = -1.0 if dead else max(0.0, thrust.dot(group.push))
		var speed: float = clamp(velocity.dot(group.push), 0.0, 1.0)
		if abs(push - group.thrust) > 0.005 or abs(speed - group.speed) > Constants.ENGINE_PLUME_SPEED_STEP or boost != group.boost:
			_apply(group, push, speed, boost)
	if _nozzle_glow_mat != null:
		var thrust_share: float = 0.0 if dead else clamp(thrust.length(), 0.0, 1.0)
		var speed_share: float = clamp(velocity.length(), 0.0, 1.0)
		var drive: float = thrust_share * speed_share
		if boost:
			drive *= 1.0 + Constants.ENGINE_GLOW_AFTERBURNER_BOOST * thrust_share
		if abs(drive - _nozzle_glow_last) > 0.005:
			_nozzle_glow_mat.set_shader_param("emission_strength", _nozzle_glow_base * drive)
			_nozzle_glow_last = drive


# One direction's exhausts at `thrust` (0 idle .. 1 full burn; below 0 the engines are dead, a wreck)
# and `speed` (share of cruise top speed along their push); `boost`: the afterburner lit.
func _apply(group: Dictionary, thrust: float, speed: float, boost: bool) -> void:
	group.thrust = thrust
	group.speed = speed
	group.boost = boost
	var dead: bool = thrust < 0.0
	var t: float = clamp(thrust, 0.0, 1.0)
	var length: float = lerp(Constants.ENGINE_PLUME_BURN_LENGTH, Constants.ENGINE_PLUME_MAX_LENGTH, t) * (1.0 + Constants.ENGINE_PLUME_SPEED_STRETCH * speed)
	if boost:
		length *= 1.0 + Constants.ENGINE_PLUME_AFTERBURNER_STRETCH * t  # Only where it pushes
	var width: float = lerp(Constants.ENGINE_PLUME_MIN_WIDTH, Constants.ENGINE_PLUME_MAX_WIDTH, t) * (1.0 - Constants.ENGINE_PLUME_SPEED_SLIM * speed)
	for plume in group.plumes:
		plume.visible = not dead and t > 0.0
		plume.scale = Vector3(width, width, length)
	for nozzle in group.nozzles:
		nozzle.visible = not dead
	var glow: float = 0.0 if dead else lerp(Constants.ENGINE_GLOW_IDLE, 1.0, t * lerp(Constants.ENGINE_GLOW_STANDSTILL_SHARE, 1.0, speed))
	if boost:
		glow *= 1.0 + Constants.ENGINE_GLOW_AFTERBURNER_BOOST * t
	for material in group.materials:
		material.set_shader_param("intensity", glow)
	var plume_glow: float = 0.0 if dead else lerp(Constants.ENGINE_GLOW_IDLE, 1.0, t) * lerp(Constants.ENGINE_PLUME_STANDSTILL_ALPHA, 1.0, speed)  # By thrust; speed: how faint
	if boost:
		plume_glow *= 1.0 + Constants.ENGINE_GLOW_AFTERBURNER_BOOST * t
	for material in group.plume_materials:
		material.set_shader_param("intensity", plume_glow)


# The exhausts' groups by direction, for tests: [{"push": Vector3, "thrust": float, ...}].
func get_groups() -> Array:
	return _groups


func _find_agent() -> Node:
	var node: Node = get_parent()
	while node != null:
		if node.has_method("get_engine_activity"):
			return node
		node = node.get_parent()
	return null


static func _all_nodes(root: Node) -> Array:
	var out: Array = [root]
	for child in root.get_children():
		out += _all_nodes(child)
	return out
