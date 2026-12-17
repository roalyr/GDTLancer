# tests/core/agents/components/test_movement_system.gd

extends GutTest

var MovementSystem = load("res://src/core/agents/components/movement_system.gd")
const Autolevel = preload("res://src/core/agents/components/autolevel.gd")
const VelocityAlign = preload("res://src/core/agents/components/velocity_align.gd")
var agent_body
var movement_system


func before_each():
	# Create a RigidBody as the agent body
	agent_body = RigidBody.new()
	agent_body.name = "TestAgentBody"
	agent_body.mode = RigidBody.MODE_RIGID
	agent_body.gravity_scale = 0.0

	# The movement system must be a child of the body to work
	movement_system = MovementSystem.new()
	movement_system.name = "MovementSystem"
	agent_body.add_child(movement_system)

	# Add to tree so get_parent() works
	add_child_autofree(agent_body)

	# Manually call ready to ensure parent references are set
	movement_system._ready()

	# Initialize with known test parameters
	var move_params = {
		"mass": 100.0,
		"linear_thrust": 5000.0,
		"angular_thrust": 2000.0,
		"alignment_threshold_angle_deg": 30.0
	}
	movement_system.initialize_movement_params(move_params)


func after_each():
	GameState.dev_cheats.erase("speed_x5")


func test_initialization():
	assert_eq(movement_system.linear_thrust, 5000.0)
	assert_eq(movement_system.angular_thrust, 2000.0)
	assert_almost_eq(movement_system._alignment_threshold_rad, deg2rad(30.0), 0.001)
	assert_true(
		is_instance_valid(movement_system.agent_body),
		"It should have a valid reference to its parent agent body."
	)
	assert_eq(agent_body.mass, 100.0, "Mass should be set on the RigidBody.")


func test_request_thrust_forward_accumulates_force():
	movement_system._accumulated_force = Vector3.ZERO
	agent_body.transform = Transform().looking_at(Vector3.FORWARD, Vector3.UP)
	
	movement_system.request_thrust_forward()
	
	assert_true(
		movement_system._accumulated_force.length() > 0.0,
		"Forward thrust should accumulate force."
	)
	assert_true(
		movement_system._accumulated_force.z < 0,
		"Force should be in the forward direction (negative Z)."
	)


func test_request_thrust_brake_opposes_velocity():
	movement_system._accumulated_force = Vector3.ZERO
	agent_body.linear_velocity = Vector3(0, 0, -50)
	
	movement_system.request_thrust_brake()
	
	assert_true(
		movement_system.get_requested_force().z > 0,
		"Brake thrust should oppose current velocity direction."
	)


func test_request_thrust_direction():
	movement_system._accumulated_force = Vector3.ZERO
	
	movement_system.request_thrust_direction(Vector3.RIGHT)
	
	assert_true(
		movement_system._accumulated_force.x > 0,
		"Thrust should be applied in the requested direction."
	)


func test_request_rotation_accumulates_torque():
	movement_system._accumulated_torque = Vector3.ZERO
	agent_body.transform = Transform().looking_at(Vector3.FORWARD, Vector3.UP)
	
	movement_system.request_rotation_to(Vector3.RIGHT)
	
	assert_true(
		movement_system._accumulated_torque.length() > 0.0,
		"Rotation request should accumulate torque."
	)


func test_is_aligned_to():
	agent_body.transform = Transform().looking_at(Vector3.FORWARD, Vector3.UP)
	
	# Should be aligned to forward (within threshold)
	assert_true(
		movement_system.is_aligned_to(Vector3.FORWARD),
		"Should be aligned when looking at target."
	)
	
	# Should not be aligned to right (90 deg > 30 deg threshold)
	assert_false(
		movement_system.is_aligned_to(Vector3.RIGHT),
		"Should not be aligned when target is outside threshold."
	)


func test_is_stopped():
	agent_body.linear_velocity = Vector3.ZERO
	assert_true(movement_system.is_stopped(), "Should report stopped when velocity is zero.")
	
	agent_body.linear_velocity = Vector3(0, 0, -50)
	assert_false(movement_system.is_stopped(), "Should not report stopped when moving.")


class IntegrateBody extends RigidBody:
	var is_wreck: bool = false
	var ms = null
	var last_align_torque: Vector3 = Vector3.ZERO

	func _integrate_forces(state: PhysicsDirectBodyState) -> void:
		if ms != null:
			last_align_torque = ms._velocity_align_torque(state)
			ms.integrate_forces(state)


func _make_integrate_body():
	var body = IntegrateBody.new()
	body.mode = RigidBody.MODE_RIGID
	body.gravity_scale = 0.0
	body.can_sleep = false
	var shape = CollisionShape.new()
	shape.shape = BoxShape.new()
	body.add_child(shape)
	var ms = MovementSystem.new()
	body.ms = ms
	body.add_child(ms)
	add_child_autofree(body)
	ms._ready()
	ms.initialize_movement_params({"mass": 100.0, "linear_thrust": 5000.0, "angular_thrust": 2000.0})
	return [body, ms]


func test_throttle_affects_force():
	var pair = _make_integrate_body()
	var body = pair[0]
	var ms = pair[1]
	yield(get_tree(), "physics_frame")
	body.transform = Transform().looking_at(Vector3.FORWARD, Vector3.UP)
	ms.thrust_throttle = 0.5
	ms.request_thrust_forward()
	yield(get_tree(), "physics_frame")
	assert_almost_eq(ms.last_thrust_fraction, 0.5, 0.01, "Half throttle applies half thrust fraction")
	ms.thrust_throttle = 1.0
	ms.request_thrust_forward()
	yield(get_tree(), "physics_frame")
	assert_almost_eq(ms.last_thrust_fraction, 1.0, 0.01, "Full throttle applies full thrust fraction")

func test_force_at_a_point_off_centre_adds_torque():
	movement_system.add_external_force_at(Vector3(0, 0, 100), agent_body.global_transform.origin + Vector3(5, 0, 0))
	assert_eq(movement_system._external_force, Vector3(0, 0, 100))
	assert_eq(movement_system._external_torque, Vector3(0, -500, 0), "Torque is r x F about the centre of mass.")
	movement_system.add_external_force_at(Vector3(0, 0, 100), agent_body.global_transform.origin)
	assert_eq(movement_system._external_torque, Vector3(0, -500, 0), "A force through the centre adds no torque.")


func test_thrust_into_a_planet_it_is_against_is_dropped():
	movement_system.request_thrust_direction(Vector3(1, 0, -1), 1.0)
	movement_system.cancel_thrust_toward(Vector3(0, 0, -1))
	var left: Vector3 = movement_system.get_requested_force()
	assert_almost_eq(left.z, 0.0, 0.001, "None into it")
	assert_gt(left.x, 0.0, "The sideways part stays: it slides off")
	movement_system.cancel_thrust_toward(Vector3(-1, 0, 0))
	assert_gt(movement_system.get_requested_force().x, 0.0, "Thrust away from one is let be")


# The roll about the nose from `basis`'s up to the level up (signed), as autolevel measures it.
func _roll(basis: Basis) -> float:
	var forward: Vector3 = -basis.z.normalized()
	var level: Vector3 = (Vector3.UP - forward * forward.dot(Vector3.UP)).normalized()
	return atan2(basis.y.cross(level).dot(forward), basis.y.dot(level))


func test_autolevel_rolls_about_the_nose_towards_level():
	var heading := Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, 0.3)  # Turned and pitched a little
	assert_lt(Autolevel.torque(heading, 4000.0, 5e6).length(), 0.01, "Level: nothing (pitch is the pilot's)")
	for angle in [0.5, -0.5, 2.5, -2.5]:
		var rolled: Basis = heading * Basis(Vector3.BACK, angle)  # Rolled about the nose
		var torque: Vector3 = Autolevel.torque(rolled, 4000.0, 5e6)
		var forward: Vector3 = -rolled.z
		assert_almost_eq(abs(torque.normalized().dot(forward)), 1.0, 0.001, "About the nose only: the heading stays")
		var nudged: Basis = Basis(torque.normalized(), 0.01) * rolled
		assert_lt(abs(_roll(nudged)), abs(_roll(rolled)), "Turning with it rolls towards level (%s rad)" % angle)


func test_autolevel_is_a_small_share_of_steering_and_none_nose_up():
	var upside_down: Basis = Basis(Vector3.BACK, PI * 0.9)
	var torque: Vector3 = Autolevel.torque(upside_down, 1e9, 5e6)
	assert_almost_eq(torque.length(), 5e6 * Constants.AUTOLEVEL_TORQUE_SHARE, 1.0, "Capped: steering always wins")
	var nose_up: Basis = Basis(Vector3.RIGHT, PI * 0.5) * Basis(Vector3.BACK, 1.0)
	assert_eq(Autolevel.torque(nose_up, 4000.0, 5e6), Vector3.ZERO, "No level to roll to")
	assert_true(Settings.get_option("autolevel"), "On by default")


# DEV cheat MAXIMUM SPEED X5: the player's thrust, top speed and acceleration, as every command
# reads them, are this many times as much; an NPC's are not.
func test_speed_cheat_raises_the_players_top_speed_only():
	var script = GDScript.new()
	script.source_code = "extends RigidBody\nvar player = false\nfunc is_player():\n\treturn player\n"
	script.reload()
	var body = RigidBody.new()
	body.set_script(script)
	var system = MovementSystem.new()
	body.add_child(system)
	add_child_autofree(body)
	system._ready()
	system.initialize_movement_params({"mass": 100.0, "linear_thrust": 5000.0, "angular_thrust": 2000.0})
	var plain: float = system.top_speed()
	GameState.dev_cheats["speed_x5"] = true
	assert_almost_eq(system.top_speed(), plain, 0.001, "An NPC: unchanged")
	body.player = true
	assert_almost_eq(system.top_speed(), plain * Constants.DEV_SPEED_FACTOR, 0.001, "The player: x5")
	assert_almost_eq(system.acceleration(), 50.0 * Constants.DEV_SPEED_FACTOR, 0.001)
	var force: Vector3 = system._velocity_force(Vector3(0, 0, -1e6), 1.0, Vector3.ZERO, 1.0 / 30.0)
	assert_almost_eq(force.length(), 5000.0 * Constants.DEV_SPEED_FACTOR, 0.01, "Its velocity force reaches the raised thrust")
	GameState.dev_cheats.erase("speed_x5")
	assert_almost_eq(system.top_speed(), plain, 0.001, "Off again: plain")


func test_velocity_align_turns_nose_towards_velocity_without_roll():
	var inv_inertia := Vector3(0.001, 0.001, 0.001)
	var turning_torque := 5e6
	var basis := Basis.IDENTITY  # Nose -Z, Up +Y, Right +X
	assert_eq(
		VelocityAlign.torque(basis, Vector3(Constants.VELOCITY_ALIGN_MIN_SPEED, 0, 0), Vector3.ZERO, inv_inertia, turning_torque),
		Vector3.ZERO,
		"Below or at min speed: no torque"
	)
	var sideways: Vector3 = VelocityAlign.torque(basis, Vector3(100, 0, 0), Vector3.ZERO, inv_inertia, turning_torque)
	assert_lt(sideways.y, 0.0, "Velocity +X from nose -Z: yaw right (-Y)")
	assert_almost_eq(sideways.z, 0.0, 0.001, "No roll component")
	var capped: Vector3 = VelocityAlign.torque(basis, Vector3(100, 0, 0), Vector3.ZERO, Vector3(1e-9, 1e-9, 1e-9), turning_torque)
	assert_almost_eq(capped.length(), turning_torque * Constants.VELOCITY_ALIGN_TORQUE_SHARE, 1.0, "Capped at VELOCITY_ALIGN_TORQUE_SHARE of angular thrust")
	var backwards: Vector3 = VelocityAlign.torque(basis, Vector3(0, 0, 100), Vector3.ZERO, inv_inertia, turning_torque)
	assert_gt(backwards.length(), 0.0, "180 deg backwards: turns via local up")
	var damping: Vector3 = VelocityAlign.torque(basis, Vector3(0, 0, -100), Vector3(0, 0.5, 0), inv_inertia, turning_torque)
	assert_lt(damping.y, 0.0, "Already aligned with pitch/yaw spin: damps the spin")


func test_velocity_align_suppressed_by_facing_flag_or_wreck():
	var pair = _make_integrate_body()
	var body = pair[0]
	var ms = pair[1]
	body.linear_velocity = Vector3(100, 0, 0)
	ms.align_to_velocity = true
	ms.facing = Vector3.ZERO
	body.is_wreck = false
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	assert_gt(body.last_align_torque.length(), 0.0, "Baseline sideways motion produces weathervane torque")

	body.linear_velocity = Vector3(100, 0, 0)
	ms.facing = Vector3.RIGHT
	yield(get_tree(), "physics_frame")
	assert_eq(body.last_align_torque, Vector3.ZERO, "Facing suppresses velocity alignment")

	body.linear_velocity = Vector3(100, 0, 0)
	ms.facing = Vector3.ZERO
	ms.align_to_velocity = false
	yield(get_tree(), "physics_frame")
	assert_eq(body.last_align_torque, Vector3.ZERO, "align_to_velocity = false suppresses velocity alignment")

	body.linear_velocity = Vector3(100, 0, 0)
	ms.align_to_velocity = true
	body.is_wreck = true
	yield(get_tree(), "physics_frame")
	assert_eq(body.last_align_torque, Vector3.ZERO, "Wrecked ships suppress velocity alignment")


func test_a_rock_is_closed_at_top_speed_braking_late():
	var top := 170.0
	assert_eq(movement_system.arrival_speed(2000.0, top, 90.0), top, "Far off: top speed")
	assert_lt(movement_system.arrival_speed(100.0, top, 90.0), top, "Braking as it nears")
	assert_almost_eq(movement_system.arrival_speed(2.0, top, 90.0), 2.0 * movement_system.ARRIVAL_SETTLE_GAIN, 0.01, "settling the last metres")
	assert_lt(movement_system.arrival_speed(-10.0, top, 90.0), 0.0, "Past the point: back")
