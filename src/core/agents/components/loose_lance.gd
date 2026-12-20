# LooseLance: a thrown lance that did not stay in a ship: one that glanced off or missed (drifting,
# slowing to a stop: Constants LANCE_LOOSE_DAMP), or one stuck in a rock it broke ore off (still).
# It passes for a wreck holding just the lance: brackets show it, a harpoon tows it and takes the
# lance back into a seat it fits (LanceController.recover_from), and salvagers short of lances look
# for it; a ship with a seat it fits also scoops it up by coming close and slow (Constants
# LANCE_SCOOP_*: an approach does it), but not while its lance is armed: a ship throwing at a rock
# from close by would scoop each lance out of the face and throw it again, on and on. It touches nothing (no collision): it is pulled out of a rock
# as easily as picked up.
# Recovered, it is gone; AgentSystem clears the oldest past Constants.LANCE_LOOSE_MAX.

extends RigidBody
const Interp = preload("res://src/core/utils/interp.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")

const LANCE_CONTROLLER_PATH = "res://src/core/agents/components/lance_controller.gd"  # Loaded when used: it preloads this
var _lance_controller_script = null

var is_wreck: bool = true
var is_docked: bool = false
var faction: String = ""
var wreck_time_ms: int = 0
var hull_bounds: AABB = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
var _length: float = 10.0
var _scoop_left: float = 0.0
var _interp_prev: Transform = Transform.IDENTITY
var _interp_curr: Transform = Transform.IDENTITY
var _interp_ready: bool = false


# `mesh`: the lance (LanceController._lance_mesh), placed along `axis` with its middle at `centre`;
# `nail_mass`: kg, for the seats it fits.
func setup(mesh: MeshInstance, length: float, nail_mass: float, centre: Vector3, axis: Vector3, velocity: Vector3) -> void:
	name = "LooseLance"
	_length = max(length, 1.0)
	gravity_scale = 0.0
	can_sleep = false
	collision_layer = 0
	collision_mask = 0
	mass = max(nail_mass, 1.0)
	linear_damp = Constants.LANCE_LOOSE_DAMP
	angular_damp = Constants.LANCE_LOOSE_DAMP
	hull_bounds = AABB(-Vector3.ONE * _length * 0.5, Vector3.ONE * _length)
	var lances = load(LANCE_CONTROLLER_PATH)
	mesh.add_to_group(lances.LANCE_GROUP)
	mesh.set_meta("nail_mass", nail_mass)
	add_child(mesh)
	global_transform = Transform(lances._basis_along(axis), centre)
	Interp.placed(self)
	linear_velocity = velocity


func _ready() -> void:
	add_to_group("agent_body")
	add_to_group("wreck")
	add_to_group("loose_lance")
	wreck_time_ms = OS.get_ticks_msec()
	_scoop_left = randf() * Constants.LANCE_SCOOP_INTERVAL
	EventBus.emit_signal("debris_spawned", self)
	trim(get_tree(), Constants.LANCE_LOOSE_MAX)


func _integrate_forces(state: PhysicsDirectBodyState) -> void:
	Interp.track_step(self, state.transform)
	if state.linear_velocity.length_squared() < 0.01 and state.angular_velocity.length_squared() < 0.0001:
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		can_sleep = true
		sleeping = true


func _physics_process(delta: float) -> void:
	_scoop_left -= delta
	if _scoop_left > 0.0 or is_queued_for_deletion():
		return
	_scoop_left = Constants.LANCE_SCOOP_INTERVAL
	for body in StepCache.group(get_tree(), "agent_body"):
		if can_be_scooped_by(body) and recover_lance_into(body):
			var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			if ai != null and ai.has_method("_on_lance_recovered"):
				ai._on_lance_recovered(-1)  # Counted as a harpooned one is
			return


# `ship` is close and slow enough to take it up, with a seat it fits.
func can_be_scooped_by(ship) -> bool:
	if ship == self or not (ship is RigidBody) or ship.get("is_wreck") != false or ship.get("is_docked") or not ship.has_method("get_lances"):
		return false
	if ship.global_transform.origin.distance_squared_to(global_transform.origin) > Constants.LANCE_SCOOP_RANGE * Constants.LANCE_SCOOP_RANGE:
		return false
	if ship.has_method("are_lances_armed") and ship.are_lances_armed():
		return false  # Throwing: it takes them up once the lance is safe
	return (ship.linear_velocity - linear_velocity).length_squared() <= Constants.LANCE_SCOOP_SPEED * Constants.LANCE_SCOOP_SPEED and recoverable_lances_for(ship) > 0


func get_display_name() -> String:
	return Strings.t("target.lance")


func is_player() -> bool:
	return false


func apply_damage(_amount: float, _source: Node = null) -> void:
	pass


func register_hit(from_global: Vector3, _damage: float, _aim_at = null) -> Vector3:
	return get_hull_point_facing(from_global)


func get_hull_point_facing(_from_global: Vector3) -> Vector3:
	return global_transform.origin


func get_random_aim_point() -> Vector3:
	return global_transform.origin


func get_apparent_radius() -> float:
	return _length * 0.5


func get_hull_radius() -> float:
	return _length * 0.5


func get_signature() -> float:
	return max(Constants.SIG_MIN, _length * Constants.SIG_PER_METRE_OF_SIZE)


func get_value() -> float:
	return 0.0


func get_salvage_units() -> int:
	return 0


func take_salvage(_units: int) -> Dictionary:
	return {}


func _lance_controller():
	if _lance_controller_script == null:
		_lance_controller_script = load(LANCE_CONTROLLER_PATH)
	return _lance_controller_script


func recoverable_lances_for(salvager) -> int:
	return _lance_controller().recoverable_from(self, salvager)


# Takes the lance back into `salvager`; the empty body goes.
func recover_lance_into(salvager) -> bool:
	if not _lance_controller().recover_from(self, salvager):
		return false
	call_deferred("despawn")
	return true


func despawn() -> void:
	if is_queued_for_deletion():
		return
	EventBus.emit_signal("agent_despawning", self)
	queue_free()


# Enforces a dedicated sector cap for loose lances, despawning the oldest unheld ones first.
static func trim(tree: SceneTree, cap: int) -> void:
	if tree == null:
		return
	var lances: Array = []
	for node in tree.get_nodes_in_group("loose_lance"):
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			lances.append(node)
	var spare: int = lances.size() - cap
	if spare <= 0:
		return
	var held := {}
	for body in tree.get_nodes_in_group("agent_body"):
		if not is_instance_valid(body) or body.get("is_wreck"):
			continue
		var tools = body.get_node_or_null("ToolController")
		if tools != null:
			for index in range(tools.get_tool_count()):
				if is_instance_valid(tools.get_target(index)):
					held[tools.get_target(index)] = true
	while spare > 0:
		var oldest = null
		for lance in lances:
			if held.has(lance):
				continue
			if oldest == null or lance.wreck_time_ms < oldest.wreck_time_ms:
				oldest = lance
		if oldest == null:
			break
		lances.erase(oldest)
		oldest.despawn()
		spare -= 1
