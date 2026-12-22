# Navigation command: close in on a (possibly moving) target and hold at approach distance (with
# "at_weapons", at the range of the weapons on it while any are: ToolController.fighting_range,
# times NAV_APPROACH_WEAPON_SHARE, so it holds inside their reach). For live ships, the command stays
# on once there: the ship keeps pace with the target, and closes in again if it drops more than
# Constants.NAV_APPROACH_RESUME_MARGIN behind (so a pursuit does not end on arrival). For non-ship
# targets (stations, rocks, beacons, wrecks, ore chunks, loose lances), it stops on arrival.

extends Reference

var _nav_sys: Node
var _agent_body: RigidBody
var _movement_system: Node

# State for tracking target motion
var _prev_target_pos: Vector3 = Vector3.ZERO
var _target_velocity: Vector3 = Vector3.ZERO


func initialize(nav_system):
	_nav_sys = nav_system
	_agent_body = nav_system.agent_body
	_movement_system = nav_system.movement_system


# Live ships keep holding range and matching velocity; stations, rocks, wrecks, and pickups stop.
static func is_live_ship(target) -> bool:
	return is_instance_valid(target) and target.has_method("get_faction_color") and not target.get("is_wreck")


# Velocity that closes radially first and only spends the remaining speed budget matching the
# target's tangential velocity as closing eases near safe_distance.
static func approach_velocity(direction: Vector3, closing: float, target_velocity: Vector3, top_speed: float) -> Vector3:
	if top_speed <= 0.0:
		return target_velocity + direction * closing
	var target_radial: float = target_velocity.dot(direction)
	var radial_speed: float = clamp(target_radial + closing, -top_speed, top_speed)
	var tangent: Vector3 = target_velocity - direction * target_radial
	var tangent_len: float = tangent.length()
	var tangent_budget: float = sqrt(max(0.0, top_speed * top_speed - radial_speed * radial_speed))
	var matched_tangent: Vector3 = tangent * min(1.0, tangent_budget / tangent_len) if tangent_len > 0.001 else Vector3.ZERO
	return direction * radial_speed + matched_tangent


func execute(delta: float):
	if not is_instance_valid(_movement_system) or not is_instance_valid(_agent_body):
		return

	var cmd = _nav_sys._current_command
	var target_node = cmd.target_node
	if not is_instance_valid(target_node):
		_nav_sys.set_command_stopping()
		return
		
	var target_pos = target_node.global_transform.origin
	if not cmd.has("target_size"):
		cmd["target_size"] = _nav_sys._get_target_effective_size(target_node)
	var target_size: float = float(cmd["target_size"])
	var own_size: float = _agent_body.get_apparent_radius() if _agent_body.has_method("get_apparent_radius") else 8.0
	var clearance: float = clamp(Constants.NAV_APPROACH_CLEARANCE_MIN + target_size * Constants.NAV_APPROACH_CLEARANCE_SCALE, Constants.NAV_APPROACH_CLEARANCE_MIN, Constants.NAV_APPROACH_CLEARANCE_MAX)
	var safe_distance = own_size + target_size + clearance
	if target_node.is_in_group("loose_lance"):
		safe_distance = min(safe_distance, Constants.LANCE_SCOOP_RANGE * 0.4)
	if cmd.get("at_weapons", false) and is_live_ship(target_node):
		var tools = _agent_body.get_node_or_null("ToolController")
		if tools != null and tools.has_method("fighting_range"):
			safe_distance = max(safe_distance, tools.fighting_range(target_node) * Constants.NAV_APPROACH_WEAPON_SHARE)
	cmd["safe_distance"] = safe_distance

	# Estimate target velocity
	if cmd.get("is_new", true):
		_prev_target_pos = target_pos
		_target_velocity = Vector3.ZERO
		cmd["is_new"] = false
	else:
		if delta > 0.001:
			_target_velocity = (target_pos - _prev_target_pos) / delta
		_prev_target_pos = target_pos

	var vector_to_target = target_pos - _agent_body.global_transform.origin
	var distance = vector_to_target.length()
	var direction = vector_to_target.normalized() if distance > 0.01 else Vector3.ZERO

	# Arrived: stop for non-ship targets; hold and match velocity for live ships.
	var arrival_pad: float = min(Constants.NAV_ARRIVAL_DISTANCE_THRESHOLD, clearance * 0.5)
	var hold_distance: float = safe_distance if target_node.is_in_group("loose_lance") else safe_distance + arrival_pad
	var holding: bool = cmd.get("holding", false)
	if distance < hold_distance or (holding and distance < hold_distance + Constants.NAV_APPROACH_RESUME_MARGIN):
		if not is_live_ship(target_node):
			EventBus.emit_signal("agent_reached_destination", _agent_body)
			_nav_sys.set_command_stopping()
			return
		if not holding:
			EventBus.emit_signal("agent_reached_destination", _agent_body)
			cmd["holding"] = true
		var heading: Vector3 = _target_velocity.normalized() if _target_velocity.length() > Constants.VELOCITY_ALIGN_MIN_SPEED else direction
		if heading != Vector3.ZERO:
			_movement_system.request_rotation_to_pid(heading, delta)
		_movement_system.request_velocity_pid(_target_velocity, delta)
		return
	cmd["holding"] = false
	# Close radially first, matching tangential motion with the remaining speed budget as closing
	# eases near the approach distance ("How a ship is flown": no flip to brake).
	var top_speed: float = _movement_system.top_speed()
	var accel: float = _movement_system.acceleration()
	var target_radial: float = _target_velocity.dot(direction)
	var max_closing: float = top_speed + max(0.0, -target_radial)
	var closing: float = _movement_system.arrival_speed(distance - safe_distance, max_closing, accel)
	var wanted: Vector3 = approach_velocity(direction, closing, _target_velocity, top_speed)
	var heading: Vector3 = wanted.normalized() if wanted.length() > Constants.VELOCITY_ALIGN_MIN_SPEED else direction
	if heading != Vector3.ZERO:
		_movement_system.request_rotation_to_pid(heading, delta)
	_movement_system.request_velocity(wanted)
