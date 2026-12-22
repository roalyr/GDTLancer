# Navigation command: passes at a (possibly moving) target with a kinetic lance. At a ship, in three
# phases, each held until its event so the ship never dithers between them:
# - Approach: the nose on the lead (where the target will be when it gets there: intercept_time, at
#   its own speed or NAV_CHARGE_MIN_LEAD_SPEED, whichever is more, at most NAV_CHARGE_MAX_LEAD_TIME
#   ahead); within the target's weapon reach (NAV_CHARGE_STRAFE_REACH times it) it thrusts
#   NAV_CHARGE_STRAFE_ANGLE off that line toward its passing side, crossing the target's guns while
#   it closes (a ship flying straight at a turret is the easiest thing it can hit); outside it, straight in.
# - Strike: from strike_range() in (NAV_CHARGE_STRIKE_RANGE times the lance's release range, plus both
#   hulls; the strafe eases out over NAV_CHARGE_STRAFE_EASE m before it) it stops strafing and comes in
#   head-on at the lead, at full thrust, aiming to pass NAV_CHARGE_PASS_CLEARANCE m beside the hull
#   on the side it slips toward; the thrust, not the nose, leans against its sideways slip
#   (NAV_CHARGE_DRIFT_GAIN), so the nose stays on the lead. The lance is thrown on the way
#   (LanceController, within LANCE_RELEASE_RANGE) and the hulls never meet. In the last metres it aims
#   with a stiffer rotation PID (aim_gain).
# - Break-off ("running_up"): once its lance is thrown, or it is past the target (opening within
#   NAV_CHARGE_PASS_DISTANCE: a glance or a miss), or stalled against it, it flies out on a spiral
#   (NAV_CHARGE_BREAK_ANGLE off straight away, toward its passing side), its nose kept on the target,
#   until it has the room to charge again (reengage_range(): to build strike speed from rest plus
#   NAV_CHARGE_TURN_ROOM, at least past the strafe band; at most NAV_CHARGE_MAX_RUN_UP m and
#   NAV_CHARGE_MAX_RUN_UP_TIME s: a target that keeps up with it is charged anyway). A charge starting
#   too close to reach strike speed breaks off first.
# Thrust is the same any way (MovementSystem), so it strafes and backs off with its nose where it
# wants it. Rocks and debris are flown at straight (NavigationSystem.is_straight_charge: no
# sidestepping either): a wreck or an ore chunk head-on at its lead, no strafe and no break-off, on
# through the shove (lances are not thrown at them); a rock: it closes to NAV_CHARGE_ROCK_STANDOFF
# off the surface and holds there, facing it, to throw from. A target running away is chased, never
# run from.

extends Reference

var _nav_sys: Node
var _agent_body: RigidBody
var _movement_system: Node

var _prev_target_pos: Vector3 = Vector3.ZERO
var _target_velocity: Vector3 = Vector3.ZERO


func initialize(nav_system):
	_nav_sys = nav_system
	_agent_body = nav_system.agent_body
	_movement_system = nav_system.movement_system


func execute(delta: float):
	if not is_instance_valid(_movement_system) or not is_instance_valid(_agent_body):
		return
	var cmd = _nav_sys._current_command
	var target_node = cmd.target_node
	if not is_instance_valid(target_node):
		_nav_sys.set_command_stopping()
		return
	var target_pos: Vector3 = target_node.global_transform.origin
	if cmd.get("is_new", true):
		_prev_target_pos = target_pos
		_target_velocity = Vector3.ZERO
		cmd["is_new"] = false
		cmd["running_up"] = false
		cmd["started"] = false
		cmd["run_up_time"] = 0.0
		cmd["faced"] = false
	elif delta > 0.001:
		_target_velocity = (target_pos - _prev_target_pos) / delta
		_prev_target_pos = target_pos

	if not target_node is RigidBody:
		cmd.running_up = false
		_hold_off_rock(target_node, delta)
		return
	var offset: Vector3 = target_pos - _agent_body.global_transform.origin
	var distance: float = offset.length()
	var direction: Vector3 = offset / distance if distance > 0.01 else _movement_system.get_forward()
	var closing: float = (_movement_system.get_velocity() - _target_velocity).dot(direction)
	var is_ship: bool = target_node.get("is_wreck") == false
	if not is_ship:
		cmd.running_up = false
		_straight_at(target_pos, direction, distance, delta)
		return
	var strike_at: float = strike_range(target_node, closing)
	var throws: int = _agent_body.get_lance_throws() if _agent_body.has_method("get_lance_throws") else 0
	if not cmd.started:  # Once, as the charge starts: from how it moves now, can it charge?
		cmd.started = true
		cmd["throws"] = throws
		cmd.running_up = closing < Constants.LAW_LANCE_MIN_SPEED and distance < reengage_range(target_node) - Constants.NAV_CHARGE_TURN_ROOM - Constants.NAV_CHARGE_STRAFE_EASE
	elif cmd.running_up:
		cmd.run_up_time += delta
		if distance >= reengage_range(target_node) or cmd.run_up_time >= Constants.NAV_CHARGE_MAX_RUN_UP_TIME:
			cmd.running_up = false  # Room for a charge, or a target that keeps up: in again
	else:
		if distance <= strike_at:
			cmd.faced = true  # In its strike: from here a pass or a throw ends it
		var thrown: bool = throws > int(cmd.get("throws", throws))
		var passed: bool = cmd.faced and distance < Constants.NAV_CHARGE_PASS_DISTANCE and closing < 0.0
		var stalled: bool = closing < Constants.LAW_LANCE_MIN_SPEED and distance < Constants.NAV_CHARGE_STALL_DISTANCE
		if thrown or passed or stalled:
			cmd.running_up = true
			cmd.faced = false
	if not cmd.running_up:
		cmd.run_up_time = 0.0
	cmd.throws = throws

	var side: Vector3 = _pass_side(cmd, direction)
	var nose: Vector3
	var thrust: Vector3
	if cmd.running_up:
		# Out on a spiral, watching it: back and across, toward its passing side.
		nose = direction
		var out: Vector3 = -direction
		if side != Vector3.ZERO:
			var angle: float = deg2rad(Constants.NAV_CHARGE_BREAK_ANGLE)
			out = (out * cos(angle) + side * sin(angle)).normalized()
		thrust = out
	else:
		# Pass beside the target ship
		var aim_pos: Vector3 = target_pos + side * (_agent_body.get_apparent_radius() + _nav_sys._get_target_effective_size(target_node) + Constants.NAV_CHARGE_PASS_CLEARANCE)
		var aim_offset: Vector3 = aim_pos - _agent_body.global_transform.origin
		var aim_direction: Vector3 = aim_offset.normalized() if aim_offset.length() > 0.01 else direction
		var speed: float = max(max(_movement_system.get_velocity().length(), _movement_system.top_speed() * 0.7), Constants.NAV_CHARGE_MIN_LEAD_SPEED)
		var lead_time: float = intercept_time(aim_offset, _target_velocity, speed)
		if lead_time < 0.0:
			lead_time = distance / max(closing, Constants.NAV_CHARGE_MIN_LEAD_SPEED)  # It cannot catch it at that speed: lead as it closes
		lead_time = min(lead_time, Constants.NAV_CHARGE_MAX_LEAD_TIME)
		var lead: Vector3 = (aim_pos + _target_velocity * lead_time - _agent_body.global_transform.origin).normalized()
		if distance <= strike_at:
			var launch_speed: float = Constants.LANCE_LAUNCH_SPEED * _lance_accel_factor()
			nose = strike_nose(direction, _movement_system.get_velocity(), _target_velocity, launch_speed)
		else:
			nose = lead
		var strafe: float = strafe_share(distance, strike_at, gun_reach_of(target_node))
		cmd["strafe"] = strafe
		var across: Vector3 = side - direction * side.dot(direction)
		thrust = charge_thrust(lead, aim_direction, across, strafe, distance, strike_at, _movement_system.get_velocity(), _target_velocity, _movement_system.top_speed(), _movement_system.acceleration())
	_movement_system.request_rotation_to_pid(nose, delta, 1.0 if cmd.running_up else aim_gain(distance, max(Constants.NAV_CHARGE_PID_GAIN_FROM, strike_at)))
	_movement_system.request_thrust_direction(thrust)



func _lance_accel_factor() -> float:
	var stats = _agent_body.get("fit_stats") if is_instance_valid(_agent_body) else null
	return 1.0 + (float(stats.get("lance_accel", 0.0)) if stats is Dictionary else 0.0)


# m from the target's centre where the strafe stops and the head-on strike begins:
# NAV_CHARGE_STRIKE_RANGE times the lance's release range (or ~0.65 s before release at high closing
# speed), plus both hulls.
func strike_range(target, closing_speed: float = 0.0) -> float:
	var stats = _agent_body.get("fit_stats") if is_instance_valid(_agent_body) else null
	var range_mult: float = 1.0 + (float(stats.get("lance_accel", 0.0)) * Constants.LAW_LANCE_ACCEL_RANGE_MULT if stats is Dictionary else 0.0)
	var hulls: float = _agent_body.get_apparent_radius() + _nav_sys._get_target_effective_size(target)
	var base_strike: float = Constants.NAV_CHARGE_STRIKE_RANGE * Constants.LANCE_RELEASE_RANGE * range_mult + hulls
	var release_at: float = Constants.LANCE_RELEASE_RANGE * range_mult + hulls
	var timed_strike: float = release_at + max(0.0, closing_speed) * 0.65
	return max(base_strike, timed_strike)


# Drift-compensated nose direction matching LanceController.firing_solution() so fast passes line
# up inside the aim cone without pointing off to the pass-by hull offset.
static func strike_nose(direction: Vector3, own_velocity: Vector3, target_velocity: Vector3, launch_speed: float) -> Vector3:
	if launch_speed <= 0.0:
		return direction
	var relative: Vector3 = own_velocity - target_velocity
	var along: float = relative.dot(direction)
	var drift: Vector3 = relative - direction * along
	var drift_len: float = drift.length()
	var max_drift: float = launch_speed * sin(deg2rad(Constants.LANCE_AIM_CONE))
	if drift_len > max_drift and drift_len > 0.001:
		drift = drift * (max_drift / drift_len)
		drift_len = max_drift
	var forward: float = sqrt(max(0.0, launch_speed * launch_speed - drift_len * drift_len))
	var aim: Vector3 = direction * forward - drift
	return aim.normalized() if aim.length_squared() > 0.0001 else direction


# m out a break-off goes before it charges again: the room to build strike speed from rest plus the
# turn, at least past the strafe band, at most NAV_CHARGE_MAX_RUN_UP.
func reengage_range(target) -> float:
	var run_up: float = run_up_distance(_agent_body.get_top_speed(), 0.0, 0.0) + Constants.NAV_CHARGE_TURN_ROOM
	return min(max(run_up, strike_range(target) + Constants.NAV_CHARGE_STRAFE_EASE + Constants.NAV_CHARGE_TURN_ROOM), Constants.NAV_CHARGE_MAX_RUN_UP)


# Direct-fire gun reach of `target` (lasers and cannons only; ignores missiles, harpoons, scanners).
static func gun_reach_of(target) -> float:
	var reach := 0.0
	var tools = target.get_node_or_null("ToolController") if is_instance_valid(target) else null
	if tools == null or not tools.has_method("get_tool_count"):
		return 0.0
	for index in range(tools.get_tool_count()):
		var tool_template = tools.get_tool(index)
		if tool_template == null:
			continue
		if tool_template.tool_type == "laser":
			reach = max(reach, float(tool_template.optimal_range) + float(tool_template.falloff))
		elif tool_template.tool_type == "cannon":
			reach = max(reach, float(tool_template.optimal_range))
	return reach


# Thrust direction for the approach/dodge/strike phases of a ship charge:
# - Under guns (strafe > 0): regulates lateral velocity toward top_speed * sin(angle) while
#   keeping at least 80% of thrust forward (never brakes).
# - Final strike (distance <= strike_at): cancels sideways drift with NAV_CHARGE_STRIKE_DRIFT_GAIN.
# - Far approach: 100% thrust straight along lead.
static func charge_thrust(lead: Vector3, aim_direction: Vector3, across: Vector3, strafe: float, distance: float, strike_at: float, own_velocity: Vector3, target_velocity: Vector3, top_speed: float, accel: float) -> Vector3:
	if strafe > 0.0 and across.length_squared() > 0.0001:
		var angle: float = deg2rad(Constants.NAV_CHARGE_STRAFE_ANGLE) * strafe
		var lat: Vector3 = across - lead * across.dot(lead)
		lat = lat.normalized() if lat.length_squared() > 0.0001 else across.normalized()
		var relative: Vector3 = own_velocity - target_velocity
		var cur_lat: Vector3 = relative - lead * relative.dot(lead)
		var wanted_lat: Vector3 = lat * min(top_speed * sin(angle), Constants.LANCE_LAUNCH_SPEED * 0.65)
		var lat_accel: Vector3 = (wanted_lat - cur_lat) / 0.25 + wanted_lat * Constants.LINEAR_DRAG
		var max_lat_share: float = 0.6 if lat_accel.dot(lat) > 0.0 else 0.85  # Builds dodge with >= 80% forward thrust; cancels excess drift firmly (>= 52% forward, never brakes)
		var lat_share: Vector3 = lat_accel / max(accel, 1.0)
		if lat_share.length() > max_lat_share:
			lat_share = lat_share.normalized() * max_lat_share
		var fwd_share: float = sqrt(max(0.0, 1.0 - lat_share.length_squared()))
		return (lead * fwd_share + lat_share).normalized()
	if distance <= strike_at:
		var relative: Vector3 = own_velocity - target_velocity
		var drift: Vector3 = relative - aim_direction * relative.dot(aim_direction)
		var gain: float = Constants.NAV_CHARGE_STRIKE_DRIFT_GAIN
		return (lead - drift / max(relative.length(), Constants.NAV_CHARGE_MIN_LEAD_SPEED) * gain).normalized()
	return lead


# Share of NAV_CHARGE_STRAFE_ANGLE an approach at `distance` m strafes at: none within `strike_at`
# or outside `reach` times NAV_CHARGE_STRAFE_REACH, smoothly ramping in over NAV_CHARGE_STRAFE_EASE
# from the outer edge and back out into `strike_at`.
static func strafe_share(distance: float, strike_at: float, reach: float) -> float:
	if reach <= 0.0:
		return 0.0
	var outer: float = reach * Constants.NAV_CHARGE_STRAFE_REACH
	if distance > outer:
		return 0.0
	var inner_u: float = clamp((distance - strike_at) / Constants.NAV_CHARGE_STRAFE_EASE, 0.0, 1.0)
	var outer_u: float = clamp((outer - distance) / Constants.NAV_CHARGE_STRAFE_EASE, 0.0, 1.0)
	var share: float = min(inner_u, outer_u)
	return share * share * (3.0 - 2.0 * share)


# s until a ship flying straight at `speed` meets a point `offset` away moving at `velocity` (the
# first time |offset + velocity t| = speed t); -1 if it never can.
static func intercept_time(offset: Vector3, velocity: Vector3, speed: float) -> float:
	var a: float = velocity.length_squared() - speed * speed
	var b: float = 2.0 * offset.dot(velocity)
	var c: float = offset.length_squared()
	if abs(a) < 0.0001:
		return -c / b if b < 0.0 else -1.0
	var disc: float = b * b - 4.0 * a * c
	if disc < 0.0:
		return -1.0
	var root: float = sqrt(disc)
	var t1: float = (-b - root) / (2.0 * a)
	var t2: float = (-b + root) / (2.0 * a)
	var best: float = INF
	for t in [t1, t2]:
		if t > 0.0:
			best = min(best, t)
	return best if best < INF else -1.0


# The side it passes a ship on (unit, across the line to it): the way it already slips relative to
# the target, kept for the pass.
func _pass_side(cmd: Dictionary, direction: Vector3) -> Vector3:
	var side: Vector3 = cmd.get("side", Vector3.ZERO)
	side -= direction * side.dot(direction)
	if side.length_squared() < 0.01:
		var relative: Vector3 = _movement_system.get_velocity() - _target_velocity
		side = relative - direction * relative.dot(direction)
		if side.length_squared() < 1.0:
			var right: Vector3 = _agent_body.global_transform.basis.x
			side = right - direction * right.dot(direction)
	side = side.normalized()
	cmd["side"] = side
	return side


# Debris (a wreck, an ore chunk): straight at its lead, nose and thrust on it, leaning against the
# sideways slip; no break-off, so a shove that does not move it far is followed by another.
func _straight_at(target_pos: Vector3, direction: Vector3, distance: float, delta: float) -> void:
	var speed: float = max(_movement_system.get_velocity().length(), Constants.NAV_CHARGE_MIN_LEAD_SPEED)
	var offset: Vector3 = target_pos - _agent_body.global_transform.origin
	var lead_time: float = intercept_time(offset, _target_velocity, speed)
	if lead_time < 0.0:
		lead_time = distance / speed
	lead_time = min(lead_time, Constants.NAV_CHARGE_MAX_LEAD_TIME)
	var lead: Vector3 = offset + _target_velocity * lead_time
	lead = lead.normalized() if lead.length_squared() > 0.0001 else direction
	var relative: Vector3 = _movement_system.get_velocity() - _target_velocity
	var drift: Vector3 = relative - direction * relative.dot(direction)
	var thrust: Vector3 = (lead - drift / max(relative.length(), Constants.NAV_CHARGE_MIN_LEAD_SPEED) * Constants.NAV_CHARGE_DRIFT_GAIN).normalized()
	_movement_system.request_rotation_to_pid(lead, delta, aim_gain(distance))
	_movement_system.request_thrust_direction(thrust)


# A rock: closes until the lance's tip is NAV_CHARGE_ROCK_STANDOFF off its surface and holds there,
# nose on (the lance is thrown from there; the throw alone is past strike speed). An arrival
# (MovementSystem.arrival_speed), braking earlier than most: NAV_CHARGE_ROCK_BRAKE_SHARE.
func _hold_off_rock(rock: Spatial, delta: float) -> void:
	var offset: Vector3 = rock.global_transform.origin - _agent_body.global_transform.origin
	var distance: float = offset.length()
	if distance < 0.01:
		return
	var direction: Vector3 = offset / distance
	var radius: float = rock.get_apparent_radius() if rock.has_method("get_apparent_radius") else 100.0
	var reach := 0.0  # The lance is thrown from its tip
	for lance in (_agent_body.get_lances() if _agent_body.has_method("get_lances") else []):
		reach = max(reach, lance.get_reach())
	var gap: float = distance - radius - Constants.NAV_CHARGE_ROCK_STANDOFF - reach
	var closing: float = _movement_system.arrival_speed(gap, _movement_system.top_speed(), _movement_system.acceleration(), Constants.NAV_CHARGE_ROCK_BRAKE_SHARE)
	_movement_system.request_rotation_to_pid(direction, delta)
	_movement_system.request_velocity(direction * closing)


# Rotation PID gain at `distance` m from the target: 1 from `from_dist` out, easing up to
# NAV_CHARGE_PID_GAIN at NAV_CHARGE_PID_GAIN_FULL (turn-arounds at 200-500 m keep the usual, calm aim).
static func aim_gain(distance: float, from_dist: float = Constants.NAV_CHARGE_PID_GAIN_FROM) -> float:
	var start: float = max(from_dist, Constants.NAV_CHARGE_PID_GAIN_FULL + 1.0)
	var near: float = clamp((start - distance) / (start - Constants.NAV_CHARGE_PID_GAIN_FULL), 0.0, 1.0)
	return 1.0 + (Constants.NAV_CHARGE_PID_GAIN - 1.0) * near * near * (3.0 - 2.0 * near)  # Smoothstep


# m a ship of `top_speed` needs to reach strike speed (LAW_LANCE_MIN_SPEED less the throw,
# LANCE_LAUNCH_SPEED) of closing speed on a target moving `target_away` m/s away from it, from
# `closing` now (thrust against drag: v approaches top speed as 1 - e^(-LINEAR_DRAG t)). INF if it
# never can.
static func run_up_distance(top_speed: float, closing: float, target_away: float) -> float:
	var needed: float = max(0.0, Constants.LAW_LANCE_MIN_SPEED - Constants.LANCE_LAUNCH_SPEED) + max(0.0, target_away)
	var own_now: float = closing + max(0.0, target_away)
	if own_now >= needed:
		return 0.0
	if top_speed <= needed:
		return INF
	var k: float = Constants.LINEAR_DRAG
	var t: float = -log((top_speed - needed) / (top_speed - own_now)) / k
	return top_speed * t - (top_speed - own_now) * (1.0 - exp(-k * t)) / k
