# NavigationSystem: runs the active autopilot command (stop, move, approach, orbit, flee, align, watch, charge, aim) for an agent.

extends Node

const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")
const OBSTACLES_META = "nav_obstacles"

# --- Enums and Constants ---
enum CommandType { IDLE, STOPPING, MOVE_TO, MOVE_DIRECTION, APPROACH, ORBIT, FLEE, ALIGN_TO, WATCH, CHARGE }

# --- References ---
var agent_body: RigidBody = null
var movement_system: Node = null

# --- State ---
var _current_command = {}
var _avoid_timer: float = randf() * Constants.NAV_AVOID_INTERVAL  # Staggers ships' avoidance checks
var _avoid_push := Vector3.ZERO  # Last avoidance push, applied every step until the next check
var _avoid_contacts: Array = []  # Directions to the planets it is up against (contacts), as of the last push
var _avoid_celestial_contacts: Array = []  # Directions to planets/moons within NAV_CONTACT_MARGIN
var _avoid_tangent: Vector3 = Vector3.ZERO  # Committed steer direction around large obstacles to prevent antipodal oscillation
var _avoid_threats: Array = []  # [centre, clearance] of the obstacles in its way, as of the last check (steer_round)
var _hazard_threats_cache: Array = []  # [centre, clearance] of hazard spheres in its way, always steered round
var _combined_threats: Array = []  # Merged _avoid_threats + _hazard_threats_cache, rebuilt only on _avoid_timer tick
var _avoid_celestial_depths: Array = []  # Parallel to _avoid_celestial_contacts: penetration fraction 0..1
var _avoid_steered_dir: Vector3 = Vector3.ZERO  # Smoothed avoidance heading for angular slewing

# --- Child Components ---
var _command_handlers = {}
var _tools: Node = null  # The ship's ToolController, looked up once (it may come after this)

const TARGET_COMMANDS = {CommandType.APPROACH: true, CommandType.ORBIT: true, CommandType.FLEE: true, CommandType.WATCH: true, CommandType.CHARGE: true}
const NO_VELOCITY_ALIGN_COMMANDS = {CommandType.CHARGE: true, CommandType.ALIGN_TO: true, CommandType.WATCH: true, CommandType.STOPPING: true}


# --- Initialization ---
func _ready():
	if not _current_command:
		set_command_idle()


func initialize_navigation(nav_params: Dictionary, move_sys_ref: Node):
	movement_system = move_sys_ref
	agent_body = get_parent()

	if not is_instance_valid(agent_body) or not is_instance_valid(movement_system):
		printerr("NavigationSystem Error: Invalid parent or movement system reference!")
		return

	_initialize_command_handlers()

	if Constants.VERBOSE_RUNTIME_LOGS:
		print("NavigationSystem Initialized.")
	set_command_idle()


func _initialize_command_handlers():
	var command_path = "res://src/core/agents/components/navigation_system/"
	_command_handlers = {
		CommandType.IDLE: load(command_path + "command_idle.gd").new(),
		CommandType.STOPPING: load(command_path + "command_stop.gd").new(),
		CommandType.MOVE_TO: load(command_path + "command_move_to.gd").new(),
		CommandType.MOVE_DIRECTION: load(command_path + "command_move_direction.gd").new(),
		CommandType.APPROACH: load(command_path + "command_approach.gd").new(),
		CommandType.ORBIT: load(command_path + "command_orbit.gd").new(),
		CommandType.FLEE: load(command_path + "command_flee.gd").new(),
		CommandType.ALIGN_TO: load(command_path + "command_align_to.gd").new(),
		CommandType.WATCH: load(command_path + "command_watch.gd").new(),
		CommandType.CHARGE: load(command_path + "command_charge.gd").new(),
	}

	for handler_script in _command_handlers.values():
		if handler_script.has_method("initialize"):
			handler_script.initialize(self)


# --- Public Command Setting Methods ---
func _reset_avoidance_state() -> void:
	_avoid_timer = 0.0
	_avoid_push = Vector3.ZERO
	_avoid_contacts = []
	_avoid_celestial_contacts = []
	_avoid_celestial_depths = []
	_avoid_tangent = Vector3.ZERO
	_avoid_threats = []
	_hazard_threats_cache = []
	_combined_threats = []
	_avoid_steered_dir = Vector3.ZERO


func set_command_idle():
	if get_current_command_type() != CommandType.IDLE:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.IDLE}


func set_command_stopping():
	if get_current_command_type() != CommandType.STOPPING:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.STOPPING}


var cruise_speed: float = INF  # m/s a MOVE_TO thrusts up to (the AI's cruising; INF: flat out)


func set_command_move_to(position: Vector3):
	if get_current_command_type() != CommandType.MOVE_TO or _current_command.get("target_pos", Vector3.INF).distance_squared_to(position) > 1.0:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.MOVE_TO, "target_pos": position}


func set_command_move_direction(direction: Vector3):
	if direction.length_squared() < 0.001:
		set_command_stopping()
		return
	var norm_dir: Vector3 = direction.normalized()
	if get_current_command_type() != CommandType.MOVE_DIRECTION or _current_command.get("target_dir", Vector3.ZERO).dot(norm_dir) < 0.99:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.MOVE_DIRECTION, "target_dir": norm_dir}


# `at_weapons`: while weapons are on the target, hold at their range (ToolController.fighting_range)
# rather than close in (the player's APPROACH; NPCs choose their own range).
func set_command_approach(target: Spatial, at_weapons: bool = false):
	if not is_instance_valid(target):
		set_command_stopping()
		return
	if get_current_command_type() != CommandType.APPROACH or _current_command.get("target_node") != target:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.APPROACH, "target_node": target, "is_new": true, "at_weapons": at_weapons}


func set_command_orbit(target: Spatial, distance: float, clockwise: bool):
	if not is_instance_valid(target):
		set_command_stopping()
		return
	if get_current_command_type() != CommandType.ORBIT or _current_command.get("target_node") != target:
		_reset_avoidance_state()
	_current_command = {
		"type": CommandType.ORBIT,
		"target_node": target,
		"distance": distance,
		"clockwise": clockwise,
		"is_new": true
	}


func set_command_flee(target: Spatial):
	if not is_instance_valid(target):
		set_command_stopping()
		return
	if get_current_command_type() != CommandType.FLEE or _current_command.get("target_node") != target:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.FLEE, "target_node": target}


func set_command_watch(target: Spatial):
	if not is_instance_valid(target):
		set_command_stopping()
		return
	if get_current_command_type() != CommandType.WATCH or _current_command.get("target_node") != target:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.WATCH, "target_node": target}


func set_command_charge(target: Spatial):
	if not is_instance_valid(target):
		set_command_stopping()
		return
	if get_current_command_type() != CommandType.CHARGE or _current_command.get("target_node") != target:
		_reset_avoidance_state()
	_current_command = {"type": CommandType.CHARGE, "target_node": target, "is_new": true}


func set_command_align_to(
	direction: Vector3,
	apply_forward_thrust: bool = false,
	forward_thrust_scale: float = 1.0,
	persist_until_cleared: bool = false
):
	if direction.length_squared() < 0.001:
		set_command_idle()
		return
	var norm_dir: Vector3 = direction.normalized()
	if get_current_command_type() != CommandType.ALIGN_TO or _current_command.get("target_dir", Vector3.ZERO).dot(norm_dir) < 0.99:
		_reset_avoidance_state()
	_current_command = {
		"type": CommandType.ALIGN_TO,
		"target_dir": norm_dir,
		"apply_forward_thrust": apply_forward_thrust,
		"forward_thrust_scale": clamp(forward_thrust_scale, 0.0, 1.0),
		"persist_until_cleared": persist_until_cleared
	}


# The ship or body the current command is about (null for none).
func get_command_target():
	var target = _current_command.get("target_node")
	return target if is_instance_valid(target) else null


func get_current_command_type() -> int:
	return int(_current_command.get("type", CommandType.IDLE))


# --- Main Update Logic (Called from AgentBody._integrate_forces) ---
func update_navigation(delta: float):
	FrameProfiler.begin(get_tree(), "nav")
	_update_navigation(delta)
	FrameProfiler.end(get_tree(), "nav")


func _update_navigation(delta: float):
	if not is_instance_valid(agent_body) or not is_instance_valid(movement_system):
		return

	var cmd_type = _current_command.get("type", CommandType.IDLE)
	var target_node = _current_command.get("target_node", null)

	if TARGET_COMMANDS.has(cmd_type) and (not is_instance_valid(target_node) or target_node.get("is_docked")):
		set_command_stopping()
		cmd_type = CommandType.STOPPING

	# An active cannon holds the nose on its lead; the course below steers a heading of its own. Not
	# while charging: a lance is thrown along the nose (LanceController), so the charge keeps it.
	if not is_instance_valid(_tools):
		_tools = agent_body.get_node_or_null("ToolController")
	var cannon_ok: bool = cmd_type != CommandType.CHARGE and _tools != null and _tools.has_method("cannon_facing")
	movement_system.facing = _tools.cannon_facing() if cannon_ok else Vector3.ZERO
	movement_system.align_to_velocity = movement_system.facing == Vector3.ZERO and not NO_VELOCITY_ALIGN_COMMANDS.has(cmd_type)

	var handler = _command_handlers.get(cmd_type)
	if handler == null:
		handler = _command_handlers[CommandType.IDLE]
	handler.execute(delta)

	var skip_avoidance: bool = cmd_type == CommandType.IDLE or cmd_type == CommandType.MOVE_DIRECTION or cmd_type == CommandType.WATCH or (cmd_type == CommandType.STOPPING and agent_body.linear_velocity.length_squared() < Constants.NAV_AVOID_MIN_SPEED * Constants.NAV_AVOID_MIN_SPEED) or (cmd_type == CommandType.ALIGN_TO and not _current_command.get("apply_forward_thrust", false) and agent_body.linear_velocity.length_squared() < Constants.NAV_AVOID_MIN_SPEED * Constants.NAV_AVOID_MIN_SPEED)
	if not skip_avoidance:
		_apply_obstacle_avoidance(target_node, delta, cmd_type == CommandType.CHARGE and is_straight_charge(target_node))
	movement_system.apply_facing(delta)


# A charge at a rock or at debris (a wreck, an ore chunk) is flown straight at it: no strafe, no
# break-off (command_charge) and no sidestepping the rocks round it; only a live ship is charged the
# long way.
static func is_straight_charge(target) -> bool:
	return is_instance_valid(target) and target.get("is_wreck") != false


# Flies round obstacles (group "obstacle") in the way, except the command's own target (e.g. the
# station being approached); `straight` (a charge at a rock or debris): only keeps from pressing into
# a planet, no sidestep. A command that asks for a velocity has it turned onto the tangent of each
# obstacle's keep-out sphere (its radius and the ship's, times NAV_AVOID_CLEARANCE: steer_round), so
# the hold flies round it with that clearance, not a nudge that fades as it swerves and grazes; one
# that thrusts on its own (a charge at a ship) is pushed aside. What is in the way is worked out every
# Constants.NAV_AVOID_INTERVAL (ships staggered) and used every step in between: it looks seconds
# ahead, so a fresher one would barely differ, and it was the costliest part of a physics step.
func _apply_obstacle_avoidance(target_node, delta: float, straight: bool = false) -> void:
	var wanted = movement_system.get_wanted_velocity() if movement_system.has_method("get_wanted_velocity") else null
	_avoid_timer -= delta
	if _avoid_timer <= 0.0:
		_avoid_timer += Constants.NAV_AVOID_INTERVAL
		var tree: SceneTree = get_tree()
		var index: Dictionary = get_obstacle_index(tree)
		var avoid_hazards: bool = not (agent_body.has_method("is_player") and agent_body.is_player() and not GameState.weapons_safe)
		var hazards: Array = StepCache.group(tree, "hazard") if avoid_hazards else []
		var own_radius: float = agent_body.get_apparent_radius() if agent_body.has_method("get_apparent_radius") else 10.0
		var position: Vector3 = agent_body.global_transform.origin
		if not (wanted is Vector3):
			var requested = movement_system.get_requested_force() if movement_system.has_method("get_requested_force") else null
			var intent: Vector3 = requested if requested is Vector3 else Vector3.ZERO
			_avoid_push = _avoidance(position, agent_body.linear_velocity, own_radius, index.tree, intent, target_node)
		else:
			_avoid_push = Vector3.ZERO
		_avoid_celestial_contacts = []
		_avoid_celestial_depths = []
		_celestial_contacts_and_depths(position, own_radius, index.celestials, target_node, _avoid_celestial_contacts, _avoid_celestial_depths)
		var haz_contacts: Array = hazard_contacts(position, own_radius, hazards) if avoid_hazards and not hazards.empty() else []
		if haz_contacts.empty():
			_avoid_contacts = _avoid_celestial_contacts
		elif _avoid_celestial_contacts.empty():
			_avoid_contacts = haz_contacts
		else:
			_avoid_contacts = _avoid_celestial_contacts + haz_contacts
		var prev_avoid_threats: Array = _avoid_threats
		var prev_hazard_threats: Array = _hazard_threats_cache
		_avoid_threats = []
		_hazard_threats_cache = []
		var vel: Vector3 = agent_body.linear_velocity
		var vel_sq: float = vel.length_squared()
		var wanted_speed: float = wanted.length() if wanted is Vector3 else 0.0
		var vel_speed: float = sqrt(vel_sq) if vel_sq > 0.0 else 0.0
		var speed: float = max(max(vel_speed, wanted_speed), Constants.NAV_AVOID_MIN_SPEED)
		var lookahead: float = speed * Constants.NAV_AVOID_LOOKAHEAD_TIME
		var cmd_type: int = get_current_command_type()
		var dest_point = null
		var dest_dist: float = INF
		if cmd_type == CommandType.MOVE_TO and _current_command.has("target_pos"):
			dest_point = _current_command.target_pos
			dest_dist = position.distance_to(dest_point)
		elif cmd_type == CommandType.APPROACH and is_instance_valid(target_node):
			dest_dist = max(0.0, position.distance_to(target_node.global_transform.origin) - float(_current_command.get("safe_distance", 0.0)))
		var wanted_lookahead: float = min(lookahead, dest_dist)
		var acc_val = movement_system.acceleration() if movement_system.has_method("acceleration") else null
		var acc: float = float(acc_val) if acc_val != null else 50.0
		var brake_dist: float = vel_sq / max(2.0 * acc * 0.6, 1.0)
		var vel_lookahead: float = min(lookahead, max(dest_dist, brake_dist))
		var min_spd_sq: float = Constants.NAV_AVOID_MIN_SPEED * Constants.NAV_AVOID_MIN_SPEED
		var vel_dir := Vector3.ZERO
		var checked_vel := false
		if vel_sq > min_spd_sq:
			vel_dir = vel / vel_speed
			checked_vel = true
			_threats_along(position, vel_dir, vel_lookahead, own_radius, index.tree, target_node, _avoid_threats, dest_point)
			if avoid_hazards:
				_hazard_threats(position, vel_dir, vel_lookahead, own_radius, hazards, _hazard_threats_cache)
		var wanted_dir := Vector3.ZERO
		if wanted is Vector3 and wanted_speed > Constants.NAV_AVOID_MIN_SPEED:
			wanted_dir = wanted / wanted_speed
			if not checked_vel or vel_dir.dot(wanted_dir) < 0.985:
				_threats_along(position, wanted_dir, wanted_lookahead, own_radius, index.tree, target_node, _avoid_threats, dest_point)
				if avoid_hazards:
					_hazard_threats(position, wanted_dir, wanted_lookahead, own_radius, hazards, _hazard_threats_cache)
		for celestial in index.celestials:
			if target_node != null and celestial[2] == target_node:
				continue
			var cel_clearance: float = (celestial[1] + own_radius) * Constants.NAV_AVOID_CLEARANCE
			if position.distance_squared_to(celestial[0]) < cel_clearance * cel_clearance:
				var duplicate := false
				for known in _avoid_threats:
					if known[0] == celestial[0]:
						duplicate = true
						break
				if not duplicate:
					_avoid_threats.append([celestial[0], cel_clearance])
		if avoid_hazards and _hazard_threats_cache.empty():
			_hazard_threats(position, Vector3.FORWARD, 0.0, own_radius, hazards, _hazard_threats_cache)
		if wanted_dir != Vector3.ZERO:
			_retain_hysteresis_threats(position, wanted_dir, wanted_lookahead, prev_avoid_threats, _avoid_threats)
			if avoid_hazards:
				_retain_hysteresis_threats(position, wanted_dir, wanted_lookahead, prev_hazard_threats, _hazard_threats_cache)
		if _hazard_threats_cache.empty():
			_combined_threats = _avoid_threats
		elif _avoid_threats.empty():
			_combined_threats = _hazard_threats_cache
		else:
			var merged_list: Array = _avoid_threats.duplicate()
			for h in _hazard_threats_cache:
				var merged := false
				for i in range(merged_list.size()):
					if merged_list[i][0].distance_squared_to(h[0]) < 1.0:
						var inner_solid: float = float(merged_list[i][3]) if merged_list[i].size() >= 4 else (float(merged_list[i][1]) if (merged_list[i].size() < 3 or not bool(merged_list[i][2])) else 0.0)
						if float(h[1]) > float(merged_list[i][1]):
							merged_list[i] = [h[0], h[1], true, inner_solid] if inner_solid > 0.0 else h
						merged = true
						break
				if not merged:
					merged_list.append(h)
			_combined_threats = merged_list
	var threats: Array = _hazard_threats_cache if straight else _combined_threats
	if threats.empty() and _avoid_celestial_contacts.empty() and _avoid_contacts.empty() and _avoid_steered_dir == Vector3.ZERO and _avoid_push == Vector3.ZERO:
		_avoid_tangent = Vector3.ZERO
		return
	if wanted is Vector3:
		var steered: Vector3 = wanted
		var inside_any := false
		var min_ttc: float = INF
		if threats.empty():
			_avoid_tangent = Vector3.ZERO
		else:
			var origin_pos: Vector3 = agent_body.global_transform.origin
			var preferred: Vector3 = _avoid_tangent if _avoid_tangent.length_squared() > 0.01 else agent_body.linear_velocity
			steered = steer_round(origin_pos, wanted, threats, preferred)
			if steered.distance_squared_to(wanted) > 0.01 and steered.length_squared() > 0.01:
				_avoid_tangent = steered.normalized()
			else:
				_avoid_tangent = Vector3.ZERO
			var eff_speed: float = max(max(wanted.length(), agent_body.linear_velocity.length()), Constants.NAV_AVOID_MIN_SPEED)
			for t in threats:
				var surf_d: float = origin_pos.distance_to(t[0]) - float(t[1])
				if surf_d <= 0.0:
					inside_any = true
					min_ttc = 0.0
					break
				min_ttc = min(min_ttc, surf_d / eff_speed)
			if not inside_any and steered.length_squared() > 0.01 and wanted.length_squared() > 0.01:
				var blend_start: float = Constants.NAV_AVOID_LOOKAHEAD_TIME
				var blend_full: float = max(blend_start - Constants.NAV_AVOID_BLEND_TIME, 0.5)
				if min_ttc > blend_full:
					var t_u: float = clamp((blend_start - min_ttc) / max(blend_start - blend_full, 0.1), 0.0, 1.0)
					t_u = t_u * t_u * (3.0 - 2.0 * t_u)
					steered = _slerp_dir(wanted.normalized(), steered.normalized(), t_u) * wanted.length()
		if not _avoid_celestial_contacts.empty():
			var steered_dir: Vector3 = steered.normalized() if steered.length_squared() > 0.01 else Vector3.ZERO
			var lift := Vector3.ZERO
			for i in range(_avoid_celestial_contacts.size()):
				var inward: Vector3 = _avoid_celestial_contacts[i]
				var depth: float = float(_avoid_celestial_depths[i]) if i < _avoid_celestial_depths.size() else 1.0
				if steered_dir != Vector3.ZERO:
					var into: float = steered_dir.dot(inward)
					if into <= -0.25:
						continue
					var gate: float = clamp((into + 0.25) / 0.25, 0.0, 1.0)
					lift -= inward * (depth * gate)
				else:
					lift -= inward * depth
			if lift.length_squared() > 0.0001:
				var lift_scale: float = min(lift.length(), 1.0) * 0.6
				var base_dir: Vector3 = steered_dir if steered_dir != Vector3.ZERO else lift.normalized()
				var spd: float = max(steered.length(), Constants.NAV_AVOID_MIN_SPEED)
				steered = (base_dir + lift.normalized() * lift_scale).normalized() * spd
		var deflected: bool = steered.distance_squared_to(wanted) > 0.01
		var slewing_back := false
		if steered.length_squared() > 0.01:
			var target_dir: Vector3 = steered.normalized()
			if deflected and _avoid_steered_dir.length_squared() <= 0.01 and wanted.length_squared() > 0.01:
				_avoid_steered_dir = wanted.normalized()
			if _avoid_steered_dir.length_squared() > 0.01 and not inside_any and min_ttc > 1.5:
				var max_angle: float = Constants.NAV_AVOID_STEER_RATE * delta
				var ang: float = _avoid_steered_dir.angle_to(target_dir)
				if ang > max_angle:
					target_dir = _slerp_dir(_avoid_steered_dir, target_dir, max_angle / ang)
					steered = target_dir * steered.length()
			if deflected:
				_avoid_steered_dir = target_dir
			elif _avoid_steered_dir.length_squared() > 0.01:
				if wanted.length_squared() > 0.01 and target_dir.angle_to(wanted.normalized()) < 0.01:
					_avoid_steered_dir = Vector3.ZERO
				else:
					_avoid_steered_dir = target_dir
					slewing_back = true
		elif threats.empty() and _avoid_celestial_contacts.empty():
			_avoid_steered_dir = Vector3.ZERO
		if not threats.empty() or not _avoid_celestial_contacts.empty() or slewing_back:
			movement_system.steer_velocity(steered - wanted)
			if steered.distance_squared_to(wanted) > 0.01 and steered.length_squared() > 0.01 and get_current_command_type() != CommandType.CHARGE and movement_system.has_method("redirect_rotation_to"):
				movement_system.align_to_velocity = false
				movement_system.redirect_rotation_to(steered, delta)
	elif not straight and _avoid_push != Vector3.ZERO:
		movement_system.request_thrust_direction(_avoid_push, min(1.0, _avoid_push.length()) * Constants.NAV_AVOID_THRUST)  # A command's own thrust (a charge): pushed aside
	if not _avoid_contacts.empty() and movement_system.has_method("cancel_thrust_toward"):
		for inward in _avoid_contacts:
			movement_system.cancel_thrust_toward(inward)  # Against a planet or hazard: no pressing on into it


# Every obstacle as [centre, radius, node]. Obstacles never move (rocks, stations, planets and moons
# are static bodies), so in the game world the list stands until one enters or leaves (each calls
# forget_obstacles); elsewhere (unit tests, which place and move them between steps) it is gathered
# once per physics step. Shared by every ship that steers.
static func get_obstacles(tree: SceneTree) -> Array:
	return get_obstacle_index(tree).obstacles


# Drops the gathered obstacles: an obstacle entering or leaving the tree calls it, and tests that
# make or move one faster than steps go by.
static func forget_obstacles(tree: SceneTree) -> void:
	if tree != null and tree.has_meta(OBSTACLES_META):
		tree.remove_meta(OBSTACLES_META)


# The obstacles three ways: "obstacles" (every one, [centre, radius, node]), "celestials" (the
# planets and moons among them, for contacts()) and "tree", the same obstacles binned
# NAV_OBSTACLE_LEVELS times (cubes of NAV_OBSTACLE_CELL, then each level's bins in cubes
# NAV_OBSTACLE_REGION times as big) into nested clusters (cluster()): a path that passes a
# cluster's sphere by more than its clearance passes all within, so most are never looked at.
static func get_obstacle_index(tree: SceneTree) -> Dictionary:
	var step: int = -1 if StepCache.in_world() else Engine.get_physics_frames()
	if tree.has_meta(OBSTACLES_META):
		var cached: Array = tree.get_meta(OBSTACLES_META)
		if cached[0] == step:
			return cached[1]
	var obstacles: Array = []
	var celestials: Array = []
	for obstacle in tree.get_nodes_in_group("obstacle"):
		if obstacle is Spatial and obstacle.has_method("get_obstacle_radius"):
			var entry: Array = [obstacle.global_transform.origin, obstacle.get_obstacle_radius(), obstacle]
			obstacles.append(entry)
			if obstacle.is_in_group("celestial"):
				celestials.append(entry)
	var index := {"obstacles": obstacles, "celestials": celestials, "tree": nest(obstacles, Constants.NAV_OBSTACLE_CELL, Constants.NAV_OBSTACLE_REGION, Constants.NAV_OBSTACLE_LEVELS)}
	tree.set_meta(OBSTACLES_META, [step, index])
	return index


# `obstacles` clustered `levels` times, in cubes of `cell` m growing `growth` times a level.
static func nest(obstacles: Array, cell: float, growth: float, levels: int) -> Array:
	var items: Array = obstacles
	for _level in range(levels):
		items = cluster(items, cell)
		cell *= growth
	return items


# `items` (obstacles [centre, radius, node] and clusters) binned in cubes of `cell` m. A bin of
# several becomes a cluster [centre, reach (from its centre to the furthest centre of an obstacle
# within), largest obstacle radius within, members]; a bin of one stays as it is.
static func cluster(items: Array, cell: float) -> Array:
	var bins := {}
	for item in items:
		var key: Vector3 = (item[0] / cell).floor()
		if not bins.has(key):
			bins[key] = []
		bins[key].append(item)
	var clusters: Array = []
	for members in bins.values():
		if members.size() == 1:
			clusters.append(members[0])
			continue
		var centre := Vector3.ZERO
		for member in members:
			centre += member[0]
		centre /= members.size()
		var reach := 0.0
		var largest := 0.0
		for member in members:
			var nested: bool = member.size() > 3
			reach = max(reach, centre.distance_to(member[0]) + (member[1] if nested else 0.0))
			largest = max(largest, member[2] if nested else member[1])
		clusters.append([centre, reach, largest, members])
	return clusters


# Sideways push away from every obstacle ([centre, radius]) whose clearance sphere the straight
# path ahead would cross within the look-ahead; each scaled by how close and how soon. ZERO if clear.
# The path ahead is the way it moves and, when its command pushes another way (`intent`: the thrust
# asked for), that way too: the stronger push wins, so a ship sliding slowly along a planet it is
# thrusting into turns off it rather than pressing on. Slower than NAV_AVOID_MIN_SPEED, only `intent`.
static func compute_avoidance(position: Vector3, velocity: Vector3, own_radius: float, obstacles: Array, intent: Vector3 = Vector3.ZERO) -> Vector3:
	return _avoidance(position, velocity, own_radius, obstacles, intent, null)


# compute_avoidance over obstacles and clusters of them (get_obstacle_index's "tree"), leaving out
# the obstacle `exclude` (the command's own target, e.g. the station being approached) and any
# obstacle surrounding `dest_point` when provided.
static func avoidance_for_point(position: Vector3, velocity: Vector3, own_radius: float, items: Array, dest_point: Vector3, exclude = null) -> Vector3:
	return _avoidance(position, velocity, own_radius, items, Vector3.ZERO, exclude, dest_point)


static func _avoidance(position: Vector3, velocity: Vector3, own_radius: float, items: Array, intent: Vector3, exclude, dest_point = null) -> Vector3:
	var push := Vector3.ZERO
	var speed: float = velocity.length()
	if speed >= Constants.NAV_AVOID_MIN_SPEED:
		push = _push_along(position, velocity / speed, speed * Constants.NAV_AVOID_LOOKAHEAD_TIME, own_radius, items, exclude, dest_point)
	if intent.length_squared() > 0.001 and (speed < Constants.NAV_AVOID_MIN_SPEED or intent.normalized().dot(velocity / speed) < Constants.NAV_AVOID_INTENT_DOT):
		var pushing: Vector3 = _push_along(position, intent.normalized(), max(speed, Constants.NAV_AVOID_MIN_SPEED) * Constants.NAV_AVOID_LOOKAHEAD_TIME, own_radius, items, exclude, dest_point)
		if pushing.length_squared() > push.length_squared():
			push = pushing
	return push


# True when the segment `from..to` passes within 2 m of any asteroid in `items` (cluster tree).
static func segment_near_asteroid(from: Vector3, to: Vector3, items: Array) -> bool:
	var seg: Vector3 = to - from
	var seg_len_sq: float = seg.length_squared()
	if seg_len_sq < 1e-8:
		return false
	var seg_len: float = sqrt(seg_len_sq)
	return _segment_near_asteroid(from, seg / seg_len, seg_len, items)


static func _segment_near_asteroid(from: Vector3, dir: Vector3, seg_len: float, items: Array) -> bool:
	for item in items:
		if item.size() > 3:
			var to_c: Vector3 = item[0] - from
			var t: float = clamp(to_c.dot(dir), 0.0, seg_len)
			var keep: float = item[1] + item[2] + 2.0
			if (to_c - dir * t).length_squared() <= keep * keep and _segment_near_asteroid(from, dir, seg_len, item[3]):
				return true
		elif is_instance_valid(item[2]) and item[2].is_in_group("asteroid"):
			var to_c: Vector3 = item[0] - from
			var t: float = clamp(to_c.dot(dir), 0.0, seg_len)
			var keep: float = item[1] + 2.0
			if (to_c - dir * t).length_squared() <= keep * keep:
				return true
	return false


# `velocity` turned, its speed kept, so its path clears all `threats` ([centre, clearance] or
# [centre, clearance, is_hazard]):
#   Tier 1 (0-1 threat): fast single-pass tangent steer.
#   Tier 2 (2 threats):  tangent steer, then closed-form crease escape if trapped between spheres.
#   Tier 3 (3+ threats): surface-sorted tangent steer, then cone candidate search; if boxed in
#                        by both solids and hazards, prioritizes clearing solid obstacles first.
static func steer_round(position: Vector3, velocity: Vector3, threats: Array, preferred_side: Vector3 = Vector3.ZERO) -> Vector3:
	var speed: float = velocity.length()
	if speed < 0.01 or threats.empty():
		return velocity
	var desired: Vector3 = velocity / speed
	if threats.size() == 1:
		return _single_pass_steer(position, desired, threats, preferred_side) * speed
	var sorted: Array
	if threats.size() == 2:
		var d0: float = position.distance_to(threats[0][0]) - float(threats[0][1])
		var d1: float = position.distance_to(threats[1][0]) - float(threats[1][1])
		sorted = [threats[0], threats[1]] if d0 <= d1 else [threats[1], threats[0]]
	else:
		var keyed: Array = []
		for t in threats:
			keyed.append([position.distance_to(t[0]) - float(t[1]), t])
		if _SURFACE_SORT.cmp == null:
			_SURFACE_SORT.cmp = _SurfaceFirst.new(position)
		keyed.sort_custom(_SURFACE_SORT.cmp, "less_keyed")
		sorted = []
		for entry in keyed:
			sorted.append(entry[1])
	var heading: Vector3 = _single_pass_steer(position, desired, sorted, preferred_side)
	if _clears_all(position, heading, sorted):
		return heading * speed
	var has_pref: bool = preferred_side.length_squared() > 1e-4
	var pref_dir: Vector3 = preferred_side.normalized() if has_pref else Vector3.ZERO
	var iter_cands: Array = [_single_pass_steer(position, heading, sorted, preferred_side)]
	if sorted.size() == 2:
		var rev_first: Vector3 = _single_pass_steer(position, desired, [sorted[1], sorted[0]], preferred_side)
		iter_cands.append(rev_first)
		iter_cands.append(_single_pass_steer(position, rev_first, [sorted[1], sorted[0]], preferred_side))
	var best_iter := Vector3.ZERO
	var best_iter_score := -INF
	for cand in iter_cands:
		if _clears_all(position, cand, sorted):
			var score: float = cand.dot(desired) + (0.15 * cand.dot(pref_dir) if has_pref else 0.0)
			if score > best_iter_score:
				best_iter = cand
				best_iter_score = score
	if best_iter != Vector3.ZERO:
		return best_iter * speed
	if sorted.size() == 2:
		var escape: Vector3 = _two_sphere_escape(position, desired, sorted[0], sorted[1], preferred_side)
		if escape != Vector3.ZERO:
			return escape * speed
	var best: Vector3 = _best_clear_candidate(position, desired, sorted, preferred_side)
	if best != Vector3.ZERO:
		return best * speed
	var solids: Array = []
	var any_hazard := false
	for t in sorted:
		if t.size() < 3 or not bool(t[2]):
			solids.append(t)
		else:
			any_hazard = true
			if t.size() >= 4 and float(t[3]) > 0.0:
				solids.append([t[0], float(t[3])])
	if not solids.empty() and any_hazard:
		var solid_best: Vector3 = _best_clear_candidate(position, desired, solids, preferred_side)
		if solid_best != Vector3.ZERO:
			return solid_best * speed
	return _outward_fallback(position, desired, sorted) * speed


static func _single_pass_steer(position: Vector3, heading: Vector3, threats: Array, preferred_side: Vector3 = Vector3.ZERO) -> Vector3:
	for threat in threats:
		var to_centre: Vector3 = threat[0] - position
		var distance: float = to_centre.length()
		if distance < 0.01:
			continue
		var inward: Vector3 = to_centre / distance
		var cosine: float = heading.dot(inward)
		if cosine <= 0.0:
			continue  # Heading away from it
		var inside: bool = distance <= threat[1]
		var edge: float = 0.0
		var angle_to_centre: float = 0.0
		if not inside:
			edge = asin(clamp(threat[1] / distance, 0.0, 1.0))  # The tangent's angle off its centre
			angle_to_centre = acos(clamp(cosine, -1.0, 1.0))
			if angle_to_centre >= edge:
				continue
		var raw_side: Vector3 = heading - inward * cosine
		var pref_proj: Vector3 = preferred_side - inward * preferred_side.dot(inward)
		var side: Vector3
		var hold_pref: bool = pref_proj.length_squared() > 1e-6 and (
			raw_side.length_squared() < 0.04
			or ((inside or angle_to_centre < edge * 0.85) and raw_side.normalized().dot(pref_proj.normalized()) < 0.0)
		)
		if hold_pref:
			side = pref_proj.normalized()
		else:
			side = raw_side.normalized() if raw_side.length_squared() > 1e-8 else _any_perpendicular(inward)
		if inside:
			heading = side  # Inside its keep-out: along its face, no deeper
			continue
		heading = (inward * cos(edge) + side * sin(edge)).normalized()
	return heading


static func _clears_threat(position: Vector3, heading: Vector3, threat: Array) -> bool:
	var to_centre: Vector3 = threat[0] - position
	var distance: float = to_centre.length()
	if distance < 0.01:
		return true
	var inward: Vector3 = to_centre / distance
	var cosine: float = heading.dot(inward)
	if cosine <= 0.0:
		return true
	if distance <= threat[1]:
		return cosine <= 0.001
	var ratio: float = clamp(float(threat[1]) / distance, 0.0, 1.0)
	return cosine <= sqrt(max(0.0, 1.0 - ratio * ratio)) + 0.001


static func _clears_all(position: Vector3, heading: Vector3, threats: Array) -> bool:
	for threat in threats:
		if not _clears_threat(position, heading, threat):
			return false
	return true


static func _two_sphere_escape(position: Vector3, desired: Vector3, a: Array, b: Array, preferred_side: Vector3 = Vector3.ZERO) -> Vector3:
	var to_a: Vector3 = a[0] - position
	var to_b: Vector3 = b[0] - position
	var dist_a: float = to_a.length()
	var dist_b: float = to_b.length()
	var in_a: Vector3 = to_a / dist_a if dist_a > 0.01 else Vector3.FORWARD
	var in_b: Vector3 = to_b / dist_b if dist_b > 0.01 else Vector3.BACK
	var candidates: Array = []
	var axis: Vector3 = in_a.cross(in_b)
	var d_ab: float = in_a.dot(in_b)
	var denom: float = 1.0 - d_ab * d_ab
	if denom > 1e-6 and axis.length_squared() > 0.0001:
		var c_a: float = 0.0 if dist_a <= float(a[1]) else sqrt(max(0.0, 1.0 - pow(float(a[1]) / dist_a, 2.0)))
		var c_b: float = 0.0 if dist_b <= float(b[1]) else sqrt(max(0.0, 1.0 - pow(float(b[1]) / dist_b, 2.0)))
		var h0: Vector3 = ((c_a - c_b * d_ab) * in_a + (c_b - c_a * d_ab) * in_b) / denom
		var rem: float = 1.0 - h0.length_squared()
		if rem >= 0.0:
			var axis_u: Vector3 = axis.normalized()
			var s: float = sqrt(rem)
			candidates.append((h0 + axis_u * s).normalized())
			candidates.append((h0 - axis_u * s).normalized())
	if axis.length_squared() > 0.0001:
		axis = axis.normalized()
		candidates.append(axis)
		candidates.append(-axis)
	var away: Vector3 = -(in_a + in_b)
	if away.length_squared() > 0.0001:
		candidates.append(away.normalized())
	var has_pref: bool = preferred_side.length_squared() > 1e-4
	var pref_dir: Vector3 = preferred_side.normalized() if has_pref else Vector3.ZERO
	var best := Vector3.ZERO
	var best_score := -INF
	for cand in candidates:
		if _clears_all(position, cand, [a, b]):
			var score: float = cand.dot(desired) + (0.15 * cand.dot(pref_dir) if has_pref else 0.0)
			if score > best_score:
				best = cand
				best_score = score
	return best


static func _best_clear_candidate(position: Vector3, desired: Vector3, threats: Array, preferred_side: Vector3 = Vector3.ZERO) -> Vector3:
	var has_pref: bool = preferred_side.length_squared() > 1e-4
	var pref_dir: Vector3 = preferred_side.normalized() if has_pref else Vector3.ZERO
	var u: Vector3 = Vector3.ZERO
	if has_pref:
		var proj: Vector3 = pref_dir - desired * pref_dir.dot(desired)
		if proj.length_squared() > 1e-6:
			u = proj.normalized()
	if u == Vector3.ZERO:
		u = _any_perpendicular(desired)
	var v: Vector3 = desired.cross(u).normalized()
	var best := Vector3.ZERO
	var best_score := -INF
	var outward := _outward_fallback(position, desired, threats)
	if _clears_all(position, outward, threats):
		best = outward
		best_score = outward.dot(desired) + (0.15 * outward.dot(pref_dir) if has_pref else 0.0)
	for ring in _cone_rings():
		var ca: float = ring[0]
		if best != Vector3.ZERO and ca + (0.15 if has_pref else 0.0) <= best_score:
			break
		var dirs: Array = ring[1]
		for d in dirs:
			var cand: Vector3 = (desired * ca + u * d[0] + v * d[1]).normalized()
			var score: float = cand.dot(desired) + (0.15 * cand.dot(pref_dir) if has_pref else 0.0)
			if score > best_score and _clears_all(position, cand, threats):
				best = cand
				best_score = score
	if best == Vector3.ZERO and _clears_all(position, -desired, threats):
		return -desired
	return best


static func _outward_fallback(position: Vector3, desired: Vector3, threats: Array) -> Vector3:
	var push := Vector3.ZERO
	for threat in threats:
		var away: Vector3 = position - threat[0]
		var dist: float = away.length()
		var weight: float = max(float(threat[1]) - dist, 1.0) / max(dist, 1.0)
		push += (away.normalized() if dist > 0.01 else -desired) * weight
	return push.normalized() if push.length_squared() > 0.0001 else -desired


const _CONE_CACHE := {"rings": null}


static func _cone_rings() -> Array:
	if _CONE_CACHE.rings != null:
		return _CONE_CACHE.rings
	var rings: Array = []
	for angle_deg in [15.0, 30.0, 45.0, 60.0, 90.0, 120.0]:
		var rad: float = deg2rad(angle_deg)
		var ca: float = cos(rad)
		var sa: float = sin(rad)
		var dirs: Array = []
		for k in range(8):
			var phi: float = TAU * float(k) / 8.0
			dirs.append([sa * cos(phi), sa * sin(phi)])
		rings.append([ca, dirs])
	_CONE_CACHE.rings = rings
	return rings


const _SURFACE_SORT := {"cmp": null}


class _SurfaceFirst:
	var from: Vector3
	func _init(at: Vector3) -> void:
		from = at
	func less(a, b) -> bool:
		return (from.distance_to(a[0]) - float(a[1])) < (from.distance_to(b[0]) - float(b[1]))
	func less_keyed(a, b) -> bool:
		return a[0] < b[0]


# Adds to `out` [centre, clearance] of the obstacles among `items` (and clusters) whose keep-out a
# path from `position` along `heading` crosses within `reach` m, as _push_along finds them.
static func _threats_along(position: Vector3, heading: Vector3, reach: float, own_radius: float, items: Array, exclude, out: Array, dest_point = null) -> void:
	for item in items:
		if item.size() > 3:  # A cluster: as _push_along
			var widest: float = (item[2] + own_radius) * Constants.NAV_AVOID_CLEARANCE
			var to_cluster: Vector3 = item[0] - position
			var nearest: float = clamp(to_cluster.dot(heading), 0.0, reach + widest)
			var keep: float = item[1] + widest
			if (to_cluster - heading * nearest).length_squared() < keep * keep:
				_threats_along(position, heading, reach, own_radius, item[3], exclude, out, dest_point)
			continue
		if exclude != null and item[2] == exclude:
			continue
		var to_centre: Vector3 = item[0] - position
		var clearance: float = (item[1] + own_radius) * Constants.NAV_AVOID_CLEARANCE
		if dest_point is Vector3:
			var dest_d: float = dest_point.distance_to(item[0])
			if dest_d < clearance:
				clearance = max(float(item[1]) + own_radius + Constants.NAV_APPROACH_CLEARANCE_MIN, min(clearance, dest_d - Constants.NAV_ARRIVAL_DISTANCE_THRESHOLD))
		var along: float = to_centre.dot(heading)
		if along > reach + clearance:
			continue
		if along < 0.0:
			if to_centre.length_squared() >= clearance * clearance:
				continue
		elif (to_centre - heading * along).length_squared() >= clearance * clearance:
			continue
		for known in out:
			if known[0] == item[0]:
				clearance = -1.0
		if clearance > 0.0:
			out.append([item[0], clearance])


static func _retain_hysteresis_threats(position: Vector3, heading: Vector3, reach: float, prev_list: Array, out: Array) -> void:
	if heading.length_squared() < 0.01 or prev_list.empty():
		return
	for prev in prev_list:
		var duplicate := false
		for known in out:
			if known[0] == prev[0]:
				duplicate = true
				break
		if duplicate:
			continue
		var to_c: Vector3 = prev[0] - position
		var along: float = to_c.dot(heading)
		if along <= 0.0:
			continue
		var exit_c: float = float(prev[1]) * Constants.NAV_AVOID_HYSTERESIS
		var inside_exit: bool = to_c.length_squared() < exit_c * exit_c
		if inside_exit or (along <= reach + exit_c and (to_c - heading * along).length_squared() < exit_c * exit_c):
			out.append(prev)


static func _slerp_dir(from_dir: Vector3, to_dir: Vector3, weight: float) -> Vector3:
	var w: float = clamp(weight, 0.0, 1.0)
	var d: float = clamp(from_dir.dot(to_dir), -1.0, 1.0)
	if d > 0.9999:
		return (from_dir + (to_dir - from_dir) * w).normalized()
	if d < -0.9999:
		var axis: Vector3 = _any_perpendicular(from_dir)
		return from_dir.rotated(axis, PI * w).normalized()
	var theta: float = acos(d) * w
	var ortho: Vector3 = (to_dir - from_dir * d).normalized()
	return (from_dir * cos(theta) + ortho * sin(theta)).normalized()


# The push off `items` (obstacles and clusters) of a path from `position` along `heading`, `reach` m
# ahead (the look-ahead at its speed).
static func _push_along(position: Vector3, heading: Vector3, reach: float, own_radius: float, items: Array, exclude, dest_point = null) -> Vector3:
	var push := Vector3.ZERO
	var has_dest: bool = dest_point is Vector3
	for item in items:
		if item.size() > 3:  # A cluster
			# An obstacle counts only within its clearance of the path's first reach + clearance
			# metres, and every one within is within the cluster's reach of its centre: a centre
			# further than both from that stretch rules them all out.
			var widest: float = (item[2] + own_radius) * Constants.NAV_AVOID_CLEARANCE
			var to_cluster: Vector3 = item[0] - position
			var nearest: float = clamp(to_cluster.dot(heading), 0.0, reach + widest)
			var keep: float = item[1] + widest
			if (to_cluster - heading * nearest).length_squared() < keep * keep:
				push += _push_along(position, heading, reach, own_radius, item[3], exclude, dest_point)
			continue
		if exclude != null and item[2] == exclude:
			continue
		if has_dest:
			var dest_keep: float = item[1] + own_radius
			if dest_point.distance_squared_to(item[0]) <= dest_keep * dest_keep:
				continue
		var to_centre: Vector3 = item[0] - position
		var clearance: float = (item[1] + own_radius) * Constants.NAV_AVOID_CLEARANCE
		var along: float = to_centre.dot(heading)
		if along < 0.0 or along > reach + clearance:
			continue
		var offset: Vector3 = to_centre - heading * along  # From the path to the centre, sideways
		var miss: float = offset.length()
		if miss >= clearance:
			continue
		var away: Vector3 = -offset / miss if miss > 0.01 else _any_perpendicular(heading)
		var urgency: float = (1.0 - miss / clearance) * (1.0 - clamp(along / (reach + clearance), 0.0, 1.0))
		push += away * urgency
	return push


# Adds to `out` [centre, clearance] of hazard spheres whose keep-out (radius + own_radius +
# HAZARD_AVOID_MARGIN) a path from `position` along `heading` crosses within `reach` m, or that
# `position` is already inside.
static func _hazard_threats(position: Vector3, heading: Vector3, reach: float, own_radius: float, hazards: Array, out: Array) -> void:
	for hazard in hazards:
		if not (is_instance_valid(hazard) and hazard is Spatial):
			continue
		var radius_val = hazard.get("radius")
		if radius_val == null or float(radius_val) <= 0.0:
			continue
		var centre: Vector3 = hazard.global_transform.origin
		var clearance: float = float(radius_val) + own_radius + Constants.HAZARD_AVOID_MARGIN
		var to_centre: Vector3 = centre - position
		var along: float = to_centre.dot(heading)
		var inside: bool = to_centre.length_squared() < clearance * clearance
		if not inside and (along < 0.0 or along > reach + clearance or (to_centre - heading * along).length_squared() >= clearance * clearance):
			continue
		var duplicate := false
		for known in out:
			if known[0] == centre:
				duplicate = true
				break
		if not duplicate:
			out.append([centre, clearance, true])


# Directions (unit) to hazard centres whose keep-out sphere `position` is inside.
static func hazard_contacts(position: Vector3, own_radius: float, hazards: Array) -> Array:
	var found: Array = []
	for hazard in hazards:
		if not (is_instance_valid(hazard) and hazard is Spatial):
			continue
		var radius_val = hazard.get("radius")
		if radius_val == null or float(radius_val) <= 0.0:
			continue
		var to_centre: Vector3 = hazard.global_transform.origin - position
		var clearance: float = float(radius_val) + own_radius + Constants.HAZARD_AVOID_MARGIN
		if to_centre.length() < clearance and to_centre.length_squared() > 0.01:
			found.append(to_centre.normalized())
	return found


# Directions (unit) to the planets and moons a ship at `position` is up against (within
# NAV_CONTACT_MARGIN of touching). Rocks and stations are left out: ships work right by those.
static func contacts(position: Vector3, own_radius: float, obstacles: Array, exclude = null) -> Array:
	var found: Array = []
	for obstacle in obstacles:
		if exclude != null and obstacle[2] == exclude:
			continue
		if not (is_instance_valid(obstacle[2]) and obstacle[2].is_in_group("celestial")):
			continue
		var to_centre: Vector3 = obstacle[0] - position
		var keep: float = obstacle[1] + own_radius + Constants.NAV_CONTACT_MARGIN
		var dist_sq: float = to_centre.length_squared()
		if dist_sq < keep * keep and dist_sq > 0.01:
			found.append(to_centre.normalized())
	return found


static func _celestial_contacts_and_depths(position: Vector3, own_radius: float, obstacles: Array, exclude, out_contacts: Array, out_depths: Array) -> void:
	for obstacle in obstacles:
		if exclude != null and obstacle[2] == exclude:
			continue
		if not (is_instance_valid(obstacle[2]) and obstacle[2].is_in_group("celestial")):
			continue
		var to_centre: Vector3 = obstacle[0] - position
		var keep: float = obstacle[1] + own_radius + Constants.NAV_CONTACT_MARGIN
		var dist_sq: float = to_centre.length_squared()
		if dist_sq < keep * keep and dist_sq > 0.01:
			var dist: float = sqrt(dist_sq)
			out_contacts.append(to_centre / dist)
			out_depths.append(clamp((keep - dist) / max(Constants.NAV_CONTACT_MARGIN, 1.0), 0.0, 1.0))


static func _contact_depths(position: Vector3, own_radius: float, obstacles: Array, exclude = null) -> Array:
	var found: Array = []
	for obstacle in obstacles:
		if exclude != null and obstacle[2] == exclude:
			continue
		if not (is_instance_valid(obstacle[2]) and obstacle[2].is_in_group("celestial")):
			continue
		var to_centre: Vector3 = obstacle[0] - position
		var keep: float = obstacle[1] + own_radius + Constants.NAV_CONTACT_MARGIN
		var dist_sq: float = to_centre.length_squared()
		if dist_sq < keep * keep and dist_sq > 0.01:
			found.append(clamp((keep - sqrt(dist_sq)) / max(Constants.NAV_CONTACT_MARGIN, 1.0), 0.0, 1.0))
	return found


static func _any_perpendicular(direction: Vector3) -> Vector3:
	var ref: Vector3 = Vector3.UP if abs(direction.y) < 0.9 else Vector3.RIGHT
	return direction.cross(ref).normalized()


# --- Helper Functions ---
func _get_target_effective_size(target_node: Spatial) -> float:
	var calculated_size = 1.0
	var default_radius = 10.0

	if not is_instance_valid(target_node):
		return default_radius

	if target_node.has_method("get_interaction_radius"):
		var explicit_radius = target_node.get_interaction_radius()
		if (explicit_radius is float or explicit_radius is int) and explicit_radius > 0:
			return max(float(explicit_radius), 1.0)

	var model_node = target_node.get_node_or_null("Model")
	if is_instance_valid(model_node) and model_node is Spatial:
		var combined_aabb: AABB = AABB()
		var first_visual_found = false
		for child in model_node.get_children():
			if child is VisualInstance:
				var child_global_aabb = child.get_transformed_aabb()
				if not first_visual_found:
					combined_aabb = child_global_aabb
					first_visual_found = true
				else:
					combined_aabb = combined_aabb.merge(child_global_aabb)

		if first_visual_found:
			var longest_axis_size = combined_aabb.get_longest_axis_size()
			calculated_size = longest_axis_size / 2.0
			if calculated_size > 0.01:
				return max(calculated_size, 1.0)

	var node_scale = target_node.global_transform.basis.get_scale()
	calculated_size = max(node_scale.x, max(node_scale.y, node_scale.z)) / 2.0
	if calculated_size <= 0.01:
		return default_radius

	return max(calculated_size, 1.0)