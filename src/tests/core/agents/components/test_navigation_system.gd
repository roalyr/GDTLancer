# Tests for NavigationSystem commands on a RigidBody agent.

extends GutTest

var NavigationSystem = load("res://src/core/agents/components/navigation_system.gd")
var MovementSystem = load("res://src/core/agents/components/movement_system.gd")
const SignalCatcher = preload("res://src/tests/helpers/signal_catcher.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")

var agent_body
var nav_system
var mock_movement_system
var signal_catcher
var _saved_weapons_safe: bool = true


# Test helper class that extends RigidBody
class TestAgentBody:
	extends RigidBody
	var interaction_radius: float = 10.0
	var is_wreck: bool = false
	func get_interaction_radius() -> float:
		return interaction_radius
	func get_faction_color() -> Color:
		return Color.white


func before_each():
	_saved_weapons_safe = GameState.weapons_safe
	signal_catcher = SignalCatcher.new()
	EventBus.connect("agent_reached_destination", signal_catcher, "_on_signal_received")

	agent_body = TestAgentBody.new()
	agent_body.name = "TestAgent"
	agent_body.mode = RigidBody.MODE_RIGID
	agent_body.gravity_scale = 0.0

	mock_movement_system = double(MovementSystem).new()
	# Stub methods for the new RigidBody-based API
	stub(mock_movement_system, "_ready").to_return(null)
	stub(mock_movement_system, "request_thrust_forward").to_return(null)
	stub(mock_movement_system, "request_velocity").to_return(null)
	stub(mock_movement_system, "request_velocity_pid").to_return(null)
	stub(mock_movement_system, "request_spin").to_return(null)
	stub(mock_movement_system, "arrival_speed").to_return(100.0)
	stub(mock_movement_system, "top_speed").to_return(170.0)
	stub(mock_movement_system, "acceleration").to_return(90.0)
	stub(mock_movement_system, "request_thrust_brake").to_return(null)
	stub(mock_movement_system, "request_thrust_direction").to_return(null)
	stub(mock_movement_system, "request_rotation_to").to_return(null)
	stub(mock_movement_system, "request_rotation_to_pid").to_return(null)
	stub(mock_movement_system, "request_rotation_damping").to_return(null)
	stub(mock_movement_system, "request_rotation_damping_pid").to_return(null)
	stub(mock_movement_system, "is_aligned_to").to_return(true)
	stub(mock_movement_system, "is_stopped").to_return(false)
	stub(mock_movement_system, "is_rotation_stopped").to_return(false)
	stub(mock_movement_system, "get_current_speed").to_return(0.0)
	stub(mock_movement_system, "get_velocity").to_return(Vector3.ZERO)

	nav_system = NavigationSystem.new()
	nav_system.name = "NavigationSystem"

	agent_body.add_child(mock_movement_system)
	agent_body.add_child(nav_system)

	add_child_autofree(agent_body)

	nav_system._ready()
	nav_system.initialize_navigation({}, mock_movement_system)


func after_each():
	if EventBus.is_connected("agent_reached_destination", signal_catcher, "_on_signal_received"):
		EventBus.disconnect("agent_reached_destination", signal_catcher, "_on_signal_received")

	GameState.weapons_safe = _saved_weapons_safe
	StepCache.set_active(false)
	if is_instance_valid(signal_catcher):
		signal_catcher.free()


func test_initial_state_is_idle():
	signal_catcher.reset()
	assert_eq(
		nav_system._current_command.type,
		nav_system.CommandType.IDLE,
		"Default command should be IDLE."
	)
	# Idle state does nothing (drag handles deceleration)
	nav_system.update_navigation(0.1)
	assert_not_called(mock_movement_system, "request_velocity")
	assert_not_called(mock_movement_system, "request_thrust_forward")


func test_set_command_stopping():
	signal_catcher.reset()
	nav_system.set_command_stopping()
	assert_eq(nav_system._current_command.type, nav_system.CommandType.STOPPING)
	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_damping_pid")


func test_stop_command_emits_reached_destination_signal():
	signal_catcher.reset()
	# Make the movement system report stopped
	stub(mock_movement_system, "is_stopped").to_return(true)
	stub(mock_movement_system, "is_rotation_stopped").to_return(true)

	nav_system.set_command_stopping()
	nav_system.update_navigation(0.1)

	var captured_args = signal_catcher.get_last_args()
	assert_not_null(captured_args, "A signal should have been captured.")
	assert_eq(
		captured_args[0], agent_body, "The first argument of the signal should be the agent_body."
	)


func test_set_command_move_to():
	signal_catcher.reset()
	var target_pos = Vector3(100, 200, 300)
	nav_system.set_command_move_to(target_pos)

	assert_eq(nav_system._current_command.type, nav_system.CommandType.MOVE_TO)
	assert_eq(nav_system._current_command.target_pos, target_pos)

	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_to_pid")


func test_set_command_approach():
	signal_catcher.reset()
	var target_node = TestAgentBody.new()
	agent_body.add_child(target_node)
	# Move the target so the distance isn't zero.
	target_node.global_transform.origin = Vector3(0, 0, -1000)

	nav_system.set_command_approach(target_node)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.APPROACH)
	assert_eq(nav_system._current_command.target_node, target_node)

	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_to_pid")


func test_approach_holds_on_arrival_and_closes_in_again():
	signal_catcher.reset()
	var target_node = TestAgentBody.new()
	add_child_autofree(target_node)
	var clearance: float = clamp(Constants.NAV_APPROACH_CLEARANCE_MIN + 10.0 * Constants.NAV_APPROACH_CLEARANCE_SCALE, Constants.NAV_APPROACH_CLEARANCE_MIN, Constants.NAV_APPROACH_CLEARANCE_MAX)
	var safe: float = 8.0 + 10.0 + clearance
	target_node.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -safe)
	nav_system.set_command_approach(target_node)
	nav_system.update_navigation(0.1)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.APPROACH, "Arriving does not end the command")
	assert_called(mock_movement_system, "request_velocity_pid")
	assert_eq(signal_catcher.get_last_args()[0], agent_body, "Arrival is announced")
	signal_catcher.reset()
	nav_system.update_navigation(0.1)
	assert_null(signal_catcher.get_last_args(), "once.")
	var hold: float = safe + min(Constants.NAV_ARRIVAL_DISTANCE_THRESHOLD, clearance * 0.5)
	target_node.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -(hold + Constants.NAV_APPROACH_RESUME_MARGIN * 0.5))
	nav_system.update_navigation(0.1)
	assert_true(nav_system._current_command.get("holding", false), "A little drift: still holding")
	target_node.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -(hold + Constants.NAV_APPROACH_RESUME_MARGIN * 2.0))
	nav_system.update_navigation(0.1)
	assert_false(nav_system._current_command.get("holding", false), "pulled away: closing in again")
	assert_called(mock_movement_system, "request_velocity")


func test_approach_stops_on_arrival_for_non_ship_targets():
	var clearance: float = clamp(Constants.NAV_APPROACH_CLEARANCE_MIN + 10.0 * Constants.NAV_APPROACH_CLEARANCE_SCALE, Constants.NAV_APPROACH_CLEARANCE_MIN, Constants.NAV_APPROACH_CLEARANCE_MAX)
	var safe: float = 8.0 + 10.0 + clearance

	var static_target = StaticBody.new()
	add_child_autofree(static_target)
	static_target.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -(8.0 + 1.0 + Constants.NAV_APPROACH_CLEARANCE_MIN))
	signal_catcher.reset()
	nav_system.set_command_approach(static_target)
	nav_system.update_navigation(0.1)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.STOPPING, "Static target stops on arrival")
	assert_eq(signal_catcher.get_last_args()[0], agent_body, "Static target emits arrival")

	var wreck_target = TestAgentBody.new()
	wreck_target.is_wreck = true
	add_child_autofree(wreck_target)
	wreck_target.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -safe)
	signal_catcher.reset()
	nav_system.set_command_approach(wreck_target)
	nav_system.update_navigation(0.1)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.STOPPING, "Wreck stops on arrival")
	assert_eq(signal_catcher.get_last_args()[0], agent_body, "Wreck emits arrival")

	var pickup_target = RigidBody.new()
	add_child_autofree(pickup_target)
	pickup_target.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -(8.0 + 1.0 + Constants.NAV_APPROACH_CLEARANCE_MIN))
	signal_catcher.reset()
	nav_system.set_command_approach(pickup_target)
	nav_system.update_navigation(0.1)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.STOPPING, "Ore chunk / loose lance stops on arrival")
	assert_eq(signal_catcher.get_last_args()[0], agent_body, "Pickup emits arrival")

	var live_ship = TestAgentBody.new()
	add_child_autofree(live_ship)
	live_ship.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -safe)
	nav_system.set_command_approach(live_ship)
	nav_system.update_navigation(0.1)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.APPROACH, "Live ship stays in APPROACH")
	assert_true(nav_system._current_command.get("holding", false), "Live ship holds range")


func test_approach_ignores_weapon_hold_for_non_ship_targets():
	var CommandApproach = load("res://src/core/agents/components/navigation_system/command_approach.gd")
	var rock = StaticBody.new()
	add_child_autofree(rock)
	rock.global_transform.origin = agent_body.global_transform.origin + Vector3(0, 0, -25.0)
	assert_false(CommandApproach.is_live_ship(rock), "Rock is not a live ship")
	nav_system.set_command_approach(rock, true)
	nav_system.update_navigation(0.1)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.STOPPING, "Approaches close to rock instead of holding at weapon range")


func test_approach_closes_radially_before_matching_tangential_velocity():
	var CommandApproach = load("res://src/core/agents/components/navigation_system/command_approach.gd")
	var direction := Vector3(0, 0, -1)
	var top_speed: float = 200.0

	# 1. Far outside safe_distance against a fast tangential target: pure radial closing.
	var far_wanted: Vector3 = CommandApproach.approach_velocity(direction, top_speed, Vector3(200.0, 0, 0), top_speed)
	assert_almost_eq(far_wanted.dot(direction), top_speed, 0.01, "Far approach uses full top speed radially")
	assert_almost_eq(far_wanted.x, 0.0, 0.01, "Far approach does not drift tangentially")
	assert_almost_eq(far_wanted.length(), top_speed, 0.01, "Far approach stays within top speed")

	# 2. Inside braking distance against a tangential target: preserves closing, caps tangent to budget.
	var braking_closing: float = 120.0
	var brake_wanted: Vector3 = CommandApproach.approach_velocity(direction, braking_closing, Vector3(200.0, 0, 0), top_speed)
	assert_almost_eq(brake_wanted.dot(direction), braking_closing, 0.01, "Braking approach keeps full radial closing speed")
	assert_almost_eq(brake_wanted.x, sqrt(top_speed * top_speed - braking_closing * braking_closing), 0.01, "Braking approach spends remaining budget tangentially")
	assert_lt(brake_wanted.length(), top_speed + 0.01, "Braking approach stays within top speed")

	# 3. Target moving away and tangentially: spends full top speed radially to catch up.
	var away_wanted: Vector3 = CommandApproach.approach_velocity(direction, 150.0, Vector3(150.0, 0, -100.0), top_speed)
	assert_almost_eq(away_wanted.dot(direction), top_speed, 0.01, "Chasing receding target spends full speed radially")
	assert_almost_eq(away_wanted.x, 0.0, 0.01, "Chasing receding target drops tangent when radial fills budget")

	# 4. Target moving diagonally toward the ship far outside safe_distance: closes at full speed radially.
	var diag_target_vel := Vector3(150.0, 0, 100.0)
	var target_radial: float = diag_target_vel.dot(direction)
	var max_closing: float = top_speed + max(0.0, -target_radial)
	var move = MovementSystem.new()
	add_child_autofree(move)
	var closing: float = move.arrival_speed(2000.0, max_closing, 100.0)
	var diag_wanted: Vector3 = CommandApproach.approach_velocity(direction, closing, diag_target_vel, top_speed)
	assert_almost_eq(diag_wanted.dot(direction), top_speed, 0.01, "Diagonal closing target still gets full radial approach speed")
	assert_almost_eq(diag_wanted.x, 0.0, 0.01, "Diagonal closing target far away does not pull ship tangentially")


func test_orbit_holds_the_distance_it_was_given_around_a_moving_target():
	var Orbit = load("res://src/core/agents/components/navigation_system/command_orbit.gd")
	var cmd = {"distance": 2000.0}
	var radius: float = Orbit.get_orbit_radius(cmd, 2000.0, 30.0)
	assert_eq(radius, 2000.0, "The distance at the command")
	assert_eq(Orbit.get_orbit_radius({"distance": 10.0}, 10.0, 30.0), 30.0 * Constants.NAV_CLOSE_ORBIT_DISTANCE_FACTOR, "but never inside the target's safe distance.")
	# Follow the commanded velocity (as the velocity PID would) around a target flying past.
	var target := Vector3.ZERO
	var target_velocity := Vector3(80, 0, -40)
	var ship := Vector3(2000, 0, 0)
	var normal: Vector3 = Orbit.pick_orbit_normal(Vector3.RIGHT, Vector3(0, 0, -50), false)
	var worst := 0.0
	for step in range(1200):  # 120 s
		var radial: Vector3 = ship - target
		var radial_dir: Vector3 = radial.normalized()
		var tangent: Vector3 = normal.cross(radial_dir).normalized()
		var velocity: Vector3 = target_velocity + Orbit.get_orbit_velocity(radial_dir, tangent, radial.length(), radius, 200.0, 100.0)
		ship += velocity * 0.1
		target += target_velocity * 0.1
		if step > 100:
			worst = max(worst, abs((ship - target).length() - radius))
	assert_lt(worst, 50.0, "The ship stays near 2 km from the target wherever it goes.")


func test_orbit_steers_back_to_its_radius_and_keeps_its_plane():
	var Orbit = load("res://src/core/agents/components/navigation_system/command_orbit.gd")
	var normal: Vector3 = Orbit.pick_orbit_normal(Vector3.RIGHT, Vector3(0, 0, -50), false)
	assert_almost_eq(normal.cross(Vector3.RIGHT).normalized(), Vector3(0, 0, -1), Vector3.ONE * 0.001, "The way the ship already moves round the target")
	var outside: Vector3 = Orbit.get_orbit_velocity(Vector3.RIGHT, Vector3.FORWARD, 3000.0, 2000.0, 200.0, 100.0)
	assert_lt(outside.x, 0.0, "Too far out: heads back in")
	var inside: Vector3 = Orbit.get_orbit_velocity(Vector3.RIGHT, Vector3.FORWARD, 1000.0, 2000.0, 200.0, 100.0)
	assert_gt(inside.x, 0.0, "too close: backs out.")
	var tight: Vector3 = Orbit.get_orbit_velocity(Vector3.RIGHT, Vector3.FORWARD, 50.0, 50.0, 200.0, 100.0)
	assert_lt(tight.length(), 200.0 * Constants.NAV_ORBIT_SPEED_SHARE, "Tight orbits go slower.")


func test_set_command_orbit():
	signal_catcher.reset()
	var target_node = TestAgentBody.new()
	agent_body.add_child(target_node)
	# Move the target so the distance isn't zero.
	target_node.global_transform.origin = Vector3(0, 0, -1000)

	nav_system.set_command_orbit(target_node, 500.0, true)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.ORBIT)

	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_to_pid")


func test_set_command_flee():
	signal_catcher.reset()
	var target_node = TestAgentBody.new()
	agent_body.add_child(target_node)
	# Move the target so there is a direction to flee from.
	target_node.global_transform.origin = Vector3(0, 0, -1000)

	nav_system.set_command_flee(target_node)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.FLEE)

	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_to_pid")
	assert_called(mock_movement_system, "request_velocity")  # Away, by the velocity hold


func test_set_command_align_to():
	signal_catcher.reset()
	var direction = (-agent_body.global_transform.basis.z).normalized()
	agent_body.angular_velocity = Vector3.ZERO
	nav_system.set_command_align_to(direction)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.ALIGN_TO)

	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_to_pid")
	assert_eq(nav_system._current_command.type, nav_system.CommandType.IDLE)


func test_set_command_align_to_with_forward_thrust():
	signal_catcher.reset()
	var direction = Vector3.BACK.normalized()
	nav_system.set_command_align_to(direction, true, 1.0, true)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.ALIGN_TO)
	assert_true(nav_system._current_command.apply_forward_thrust)
	assert_eq(nav_system._current_command.forward_thrust_scale, 1.0)
	assert_true(nav_system._current_command.persist_until_cleared)

	nav_system.update_navigation(0.1)
	assert_called(mock_movement_system, "request_rotation_to_pid")
	assert_called(mock_movement_system, "request_thrust_forward")
	assert_eq(nav_system._current_command.type, nav_system.CommandType.ALIGN_TO)


func test_invalid_target_in_update_switches_to_stopping():
	signal_catcher.reset()
	var target_node = TestAgentBody.new()

	nav_system.set_command_approach(target_node)
	assert_eq(nav_system._current_command.type, nav_system.CommandType.APPROACH)

	target_node.free()
	yield(get_tree(), "idle_frame")

	nav_system.update_navigation(0.1)

	assert_eq(nav_system._current_command.type, nav_system.CommandType.STOPPING)
	assert_called(mock_movement_system, "request_rotation_damping_pid")


func test_avoidance_sidesteps_a_rock_on_the_path():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var rock = [Vector3(5, 0, -300), 40.0]  # Slightly right of a straight path along -Z
	var push: Vector3 = Nav.compute_avoidance(Vector3.ZERO, Vector3(0, 0, -50), 12.0, [rock])
	assert_lt(push.x, 0.0, "Pushes left, away from the rock's side of the path.")
	assert_almost_eq(push.z, 0.0, 0.001, "Sideways only; the command keeps its own speed.")


func test_avoidance_ignores_rocks_behind_far_or_off_the_path():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var velocity = Vector3(0, 0, -50)
	assert_eq(Nav.compute_avoidance(Vector3.ZERO, velocity, 12.0, [[Vector3(0, 0, 300), 40.0]]), Vector3.ZERO, "Behind")
	assert_eq(Nav.compute_avoidance(Vector3.ZERO, velocity, 12.0, [[Vector3(0, 0, -5000), 40.0]]), Vector3.ZERO, "Beyond the look-ahead")
	assert_eq(Nav.compute_avoidance(Vector3.ZERO, velocity, 12.0, [[Vector3(500, 0, -300), 40.0]]), Vector3.ZERO, "Well clear of the path")
	assert_eq(Nav.compute_avoidance(Vector3.ZERO, Vector3(0, 0, -1), 12.0, [[Vector3(0, 0, -30), 40.0]]), Vector3.ZERO, "Drifting too slowly to matter")


func test_avoidance_is_more_urgent_for_closer_rocks():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var velocity = Vector3(0, 0, -50)
	var near: Vector3 = Nav.compute_avoidance(Vector3.ZERO, velocity, 12.0, [[Vector3(10, 0, -100), 40.0]])
	var far: Vector3 = Nav.compute_avoidance(Vector3.ZERO, velocity, 12.0, [[Vector3(10, 0, -350), 40.0]])
	assert_gt(near.length(), far.length())


func test_planets_are_obstacles_the_autopilot_steers_round():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet = load("res://src/scenes/game_world/celestial/celestial_body.gd").new()
	var shape = CollisionShape.new()
	shape.name = "CollisionShape"
	shape.shape = SphereShape.new()
	shape.shape.radius = 1000.0
	planet.add_child(shape)
	add_child_autofree(planet)
	planet.global_transform.origin = Vector3(300, 0, -3000)
	assert_true(planet.is_in_group("obstacle"))
	assert_almost_eq(planet.get_obstacle_radius(), 1000.0, 0.001, "Its size")
	var push: Vector3 = Nav.compute_avoidance(Vector3.ZERO, Vector3(0, 0, -300), 12.0, [[planet.global_transform.origin, planet.get_obstacle_radius(), planet]])
	assert_lt(push.x, 0.0, "A leg heading into it is pushed off to the side")


func test_a_ship_stopped_against_an_obstacle_slides_off_the_way_it_pushes():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet = [Vector3(300, 0, -1010), 1000.0]  # Pressed against its face, a little off its middle
	assert_eq(Nav.compute_avoidance(Vector3.ZERO, Vector3.ZERO, 12.0, [planet]), Vector3.ZERO, "Not pushing anywhere: nothing in the way")
	var push: Vector3 = Nav.compute_avoidance(Vector3.ZERO, Vector3(0, 0, -0.1), 12.0, [planet], Vector3(0, 0, -1000))
	assert_lt(push.x, 0.0, "Pushing into it: sidesteps along its face")



func test_against_a_planet_only_planets_and_moons_count_as_contact():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet := Spatial.new()
	planet.add_to_group("celestial")
	var rock := Spatial.new()
	add_child_autofree(planet)
	add_child_autofree(rock)
	var found: Array = Nav.contacts(Vector3.ZERO, 12.0, [[Vector3(0, 0, -1020), 1000.0, planet], [Vector3(0, -150, 0), 140.0, rock]])
	assert_eq(found.size(), 1, "The planet it touches, not the rock it works by")
	assert_almost_eq(found[0].z, -1.0, 0.001)
	assert_eq(Nav.contacts(Vector3.ZERO, 12.0, [[Vector3(0, 0, -3000), 1000.0, planet]]).size(), 0, "Clear of it")


func test_thrust_off_the_way_it_moves_is_checked_too():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet = [Vector3(0, 0, -1700), 1000.0]
	var moving := Vector3(50, 0, 0)  # Clear along its way
	assert_eq(Nav.compute_avoidance(Vector3.ZERO, moving, 12.0, [planet]), Vector3.ZERO)
	assert_gt(Nav.compute_avoidance(Vector3.ZERO, moving, 12.0, [planet], Vector3(0, 0, -1000)).length(), 0.0, "But it thrusts toward the planet: pushed")


func test_nested_bins_push_as_every_obstacle_looked_at_does():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var obstacles: Array = []
	for i in range(120):
		var at := Vector3(rng.randf_range(-15000, 15000), rng.randf_range(-1500, 1500), rng.randf_range(-15000, 15000))
		if i % 3 == 0:  # Some clumped, as in a field
			at = obstacles[i - 1][0] + Vector3(rng.randf_range(-400, 400), rng.randf_range(-400, 400), rng.randf_range(-400, 400)) if i > 0 else at
		obstacles.append([at, rng.randf_range(20.0, 1200.0) if i % 17 == 0 else rng.randf_range(15.0, 200.0), null])
	for layout in [[2000.0, 3.0, 3], [500.0, 2.0, 4], [8000.0, 4.0, 1]]:
		var tree: Array = Nav.nest(obstacles, layout[0], layout[1], layout[2])
		var pushed := 0
		for _try in range(300):
			var position := Vector3(rng.randf_range(-16000, 16000), rng.randf_range(-2000, 2000), rng.randf_range(-16000, 16000))
			var velocity := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.3, 0.3), rng.randf_range(-1, 1)).normalized() * rng.randf_range(0.0, 350.0)
			var intent := Vector3(rng.randf_range(-1, 1), 0.0, rng.randf_range(-1, 1)) if rng.randf() < 0.5 else Vector3.ZERO
			var own_radius: float = rng.randf_range(5.0, 150.0)
			var every: Vector3 = Nav.compute_avoidance(position, velocity, own_radius, obstacles, intent)
			var binned: Vector3 = Nav._avoidance(position, velocity, own_radius, tree, intent, null)
			assert_almost_eq(binned.distance_to(every), 0.0, 0.0001, "Same push, %s" % str(layout))
			if every != Vector3.ZERO:
				pushed += 1
		assert_gt(pushed, 10, "Some paths do pass obstacles")


func test_the_command_target_is_left_out_of_the_look_ahead():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var station := Spatial.new()
	add_child_autofree(station)
	var obstacles: Array = [[Vector3(0, 0, -300), 100.0, station]]
	var tree: Array = Nav.nest(obstacles, 2000.0, 3.0, 3)
	assert_ne(Nav._avoidance(Vector3.ZERO, Vector3(0, 0, -100), 12.0, tree, Vector3.ZERO, null), Vector3.ZERO, "In the way")
	assert_eq(Nav._avoidance(Vector3.ZERO, Vector3(0, 0, -100), 12.0, tree, Vector3.ZERO, station), Vector3.ZERO, "Flying to it")


func _planet(radius: float, at: Vector3) -> StaticBody:
	var planet = load("res://src/scenes/game_world/celestial/celestial_body.gd").new()
	var shape = CollisionShape.new()
	shape.name = "CollisionShape"
	shape.shape = SphereShape.new()
	shape.shape.radius = radius
	planet.add_child(shape)
	planet.transform.origin = at
	return planet


func test_in_the_game_world_obstacles_are_kept_until_one_comes_or_goes():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var StepCache = load("res://src/core/utils/step_cache.gd")
	StepCache.set_active(true)
	var index: Dictionary = Nav.get_obstacle_index(get_tree())
	var before: int = index.obstacles.size()
	index["marked"] = true
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	assert_true(Nav.get_obstacle_index(get_tree()).has("marked"), "Kept from step to step")
	var planet = _planet(500.0, Vector3(0, 0, -5000))
	add_child(planet)
	index = Nav.get_obstacle_index(get_tree())
	assert_false(index.has("marked"), "One came: gathered again")
	assert_eq(index.obstacles.size(), before + 1)
	assert_eq(index.celestials.back()[2], planet, "Among the planets, for contacts")
	remove_child(planet)
	planet.free()
	index = Nav.get_obstacle_index(get_tree())
	assert_eq(index.obstacles.size(), before, "One went: gathered again")
	StepCache.set_active(false)


func test_a_charge_leads_a_crossing_target_to_where_they_meet():
	var Charge = load("res://src/core/agents/components/navigation_system/command_charge.gd")
	var t: float = Charge.intercept_time(Vector3(0, 0, -1000), Vector3(100, 0, 0), 200.0)
	var meet: Vector3 = Vector3(0, 0, -1000) + Vector3(100, 0, 0) * t
	assert_almost_eq(meet.length(), 200.0 * t, 0.01, "Both get there at once")
	assert_eq(Charge.intercept_time(Vector3(0, 0, -1000), Vector3(0, 0, -300), 200.0), -1.0, "A faster runner is never caught")


func test_steer_round_turns_a_velocity_onto_the_keep_outs_tangent():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var threat := [Vector3(0, 0, -1000), 500.0]
	var steered: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 0, -100), [threat])
	assert_almost_eq(steered.length(), 100.0, 0.01, "Its speed kept")
	assert_almost_eq(rad2deg(steered.angle_to(Vector3(0, 0, -1))), rad2deg(asin(0.5)), 0.1, "On the tangent: asin(clearance / distance) off the centre")
	assert_eq(Nav.steer_round(Vector3.ZERO, Vector3(100, 0, 0), [threat]), Vector3(100, 0, 0), "Clear of it: as it was")
	var inside: Vector3 = Nav.steer_round(Vector3(0, 0, -600), Vector3(0, 0, -50), [threat])
	assert_almost_eq(inside.dot(Vector3(0, 0, -1)), 0.0, 0.01, "Inside it: along its face, no deeper")


func test_navigation_avoids_hazard_spheres_and_blocks_inward_thrust():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var Hazard = load("res://src/scenes/game_world/sector_layout/hazard.gd")
	var hazard = Hazard.new()
	hazard.set_physics_process(false)
	hazard.core = 1000.0
	hazard.radius = 5000.0
	hazard.transform.origin = Vector3(0, 0, -8000)
	add_child_autofree(hazard)
	var out: Array = []
	Nav._hazard_threats(Vector3.ZERO, Vector3(0, 0, -1), 10000.0, 10.0, [hazard], out)
	assert_eq(out.size(), 1, "Detects hazard sphere along path")
	var expected_clearance: float = 5000.0 + 10.0 + Constants.HAZARD_AVOID_MARGIN
	assert_almost_eq(out[0][1], expected_clearance, 0.01, "Clearance includes hazard radius + own radius + margin")
	var steered: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 0, -200), out)
	assert_gt(abs(steered.x) + abs(steered.y), 50.0, "Steers laterally round the hazard sphere")
	var contacts: Array = Nav.hazard_contacts(Vector3(0, 0, -3500), 10.0, [hazard])
	assert_eq(contacts.size(), 1, "Inside hazard clearance: reports inward contact")
	assert_almost_eq(contacts[0], Vector3(0, 0, -1), Vector3.ONE * 0.01, "Contact points toward hazard centre to block inward thrust")


func test_steer_round_escapes_two_overlapping_hazards_of_differing_radii():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var pos := Vector3(0, 0, 20000)
	var t_big := [Vector3(-9000, 0, 0), 15000.0, true]
	var t_small := [Vector3(7000, 0, 0), 10000.0, true]
	var steered: Vector3 = Nav.steer_round(pos, Vector3(0, 0, -200), [t_big, t_small])
	assert_almost_eq(steered.length(), 200.0, 0.01, "Speed preserved")
	var heading: Vector3 = steered.normalized()
	assert_true(Nav._clears_all(pos, heading, [t_big, t_small]), "Clears both overlapping hazards of differing radii")


func test_steer_round_escapes_three_overlapping_hazards_of_differing_radii():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var pos := Vector3(0, 0, 26000)
	var t1 := [Vector3(-12000, 0, 0), 20000.0, true]
	var t2 := [Vector3(10000, 0, 0), 12000.0, true]
	var t3 := [Vector3(0, 6000, -4000), 7000.0, true]
	var steered: Vector3 = Nav.steer_round(pos, Vector3(0, 0, -200), [t1, t2, t3])
	assert_almost_eq(steered.length(), 200.0, 0.01, "Speed preserved")
	var heading: Vector3 = steered.normalized()
	assert_true(Nav._clears_all(pos, heading, [t1, t2, t3]), "Clears all three overlapping hazards of differing radii")


func test_player_hazard_avoidance_follows_safety_toggle():
	var Hazard = load("res://src/scenes/game_world/sector_layout/hazard.gd")
	var hazard = Hazard.new()
	hazard.set_physics_process(false)
	hazard.core = 1000.0
	hazard.radius = 5000.0
	hazard.transform.origin = Vector3(0, 0, -6000)
	add_child_autofree(hazard)
	var player_script := GDScript.new()
	player_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return true\n"
	player_script.reload()
	var player := RigidBody.new()
	player.set_script(player_script)
	add_child_autofree(player)
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "acceleration").to_return(100.0)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	stub(move_mock, "get_wanted_velocity").to_return(Vector3(0, 0, -200))
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	var nav = Nav.new()
	player.add_child(nav)
	nav.agent_body = player
	nav.movement_system = move_mock
	var prev_safe: bool = GameState.weapons_safe
	GameState.weapons_safe = true
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.016)
	assert_eq(nav._hazard_threats_cache.size(), 1, "SAFETY ON: player autopilot avoids hazards")
	GameState.weapons_safe = false
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.016)
	assert_eq(nav._hazard_threats_cache.size(), 0, "SAFETY OFF: player autopilot may enter hazards")
	GameState.weapons_safe = prev_safe


func test_steer_round_handles_extreme_angles_poles_and_antiparallel_traps():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var climb_threat := [[Vector3(0, 10000, 0), 5000.0, true]]
	var climb: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 200, 0), climb_threat)
	assert_almost_eq(climb.length(), 200.0, 0.01, "Vertical climb (+Y pole) keeps speed")
	assert_true(Nav._clears_all(Vector3.ZERO, climb.normalized(), climb_threat), "Vertical climb clears threat without gimbal lock")
	var dive_threat := [[Vector3(0, -10000, 0), 5000.0, true]]
	var dive: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, -200, 0), dive_threat)
	assert_almost_eq(dive.length(), 200.0, 0.01, "Vertical dive (-Y pole) keeps speed")
	assert_true(Nav._clears_all(Vector3.ZERO, dive.normalized(), dive_threat), "Vertical dive clears threat without gimbal lock")
	var trap := [[Vector3(-8000, 0, 0), 10000.0, true], [Vector3(8000, 0, 0), 10000.0, true]]
	var escaped: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(200, 0, 0), trap)
	assert_almost_eq(escaped.length(), 200.0, 0.01, "Anti-parallel overlap keeps speed")
	assert_true(Nav._clears_all(Vector3.ZERO, escaped.normalized(), trap), "Escapes perpendicular to anti-parallel overlap trap")


func test_steer_round_commits_to_preferred_side_across_antipodal_perturbations():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet := [[Vector3(0, 0, -4000), 4800.0]]
	var preferred := Vector3(1, 0, 0)
	var left_perturbed: Vector3 = Nav.steer_round(Vector3(10, 0, 0), Vector3(0, 0, -200), planet, preferred)
	var right_perturbed: Vector3 = Nav.steer_round(Vector3(-10, 0, 0), Vector3(0, 0, -200), planet, preferred)
	assert_gt(left_perturbed.x, 0.0, "Commits to +X preferred side")
	assert_gt(right_perturbed.x, 0.0, "Holds +X commitment across antipodal line instead of oscillating")


func test_surface_contact_adds_outward_lift_even_when_slow():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet = _planet(3000.0, Vector3(0, 0, 0))
	add_child_autofree(planet)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3.ZERO
	add_child_autofree(ship)
	ship.global_transform.origin = Vector3(0, 0, 3010.0)
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "acceleration").to_return(100.0)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	stub(move_mock, "get_wanted_velocity").to_return(Vector3(0, 0, -200))
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.016)
	assert_false(nav._avoid_threats.empty(), "Slow ship inside planet keep-out still detects celestial threat")
	assert_false(nav._avoid_celestial_contacts.empty(), "Surface contact detected at 3010m on 3000m planet")
	var args = get_call_parameters(move_mock, "steer_velocity")
	assert_not_null(args, "Steers velocity off the surface")
	var final_vel: Vector3 = Vector3(0, 0, -200) + args[0]
	assert_gt(final_vel.z, 0.0, "Outward radial lift pushes ship off the planet surface")


func test_flying_away_from_celestial_contact_does_not_apply_outward_lift():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet = _planet(3000.0, Vector3(0, 0, 0))
	add_child_autofree(planet)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3(0, 100, 100)
	add_child_autofree(ship)
	ship.global_transform.origin = Vector3(0, 0, 3015.0)
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "acceleration").to_return(100.0)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	var wanted := Vector3(0, 100, 100)  # dot(inward=(0,0,-1)) = -0.707 < -0.25 (flying away)
	stub(move_mock, "get_wanted_velocity").to_return(wanted)
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.0333)
	assert_false(nav._avoid_celestial_contacts.empty(), "Still within contact margin")
	var args = get_call_parameters(move_mock, "steer_velocity")
	assert_almost_eq(args[0], Vector3.ZERO, Vector3.ONE * 0.01, "Flying away from planet: no outward lift applied")
	assert_eq(Nav.contacts(Vector3(0, 0, 3015.0), 10.0, [[Vector3.ZERO, 3000.0, planet]], planet).size(), 0, "contacts() excludes target_node")


func test_threats_along_ignores_behind_obstacles_outside_clearance_and_matches_tree():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var obs_behind := [Vector3(45, 0, 30), 20.0, null]  # clearance = (20+10)*1.6 = 48; dist = 54.08 > 48, along = -30
	var obs_inside := [Vector3(10, 0, 10), 20.0, null]  # dist = 14.14 < 48, along = -10
	var tree: Array = Nav.nest([obs_behind, obs_inside], 2000.0, 3.0, 3)
	var out_flat: Array = []
	Nav._threats_along(Vector3.ZERO, Vector3(0, 0, -1), 500.0, 10.0, [obs_behind, obs_inside], null, out_flat)
	assert_eq(out_flat.size(), 1, "Excludes behind-the-ship obstacle outside keep-out, keeps one inside")
	assert_eq(out_flat[0][0], obs_inside[0])
	var out_tree: Array = []
	Nav._threats_along(Vector3.ZERO, Vector3(0, 0, -1), 500.0, 10.0, tree, null, out_tree)
	assert_eq(out_tree.size(), 1, "Clustered tree matches flat list")
	assert_eq(out_tree[0][0], obs_inside[0])


func test_move_to_lookahead_does_not_swerve_around_obstacle_behind_destination():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var rock = _planet(100.0, Vector3(0, 0, -600))
	add_child_autofree(rock)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3(0, 0, -200)
	add_child_autofree(ship)
	ship.global_transform.origin = Vector3.ZERO
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	stub(move_mock, "get_wanted_velocity").to_return(Vector3(0, 0, -200))
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	stub(move_mock, "acceleration").to_return(500.0)
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	nav.set_command_move_to(Vector3(0, 0, -300))  # Stop 300m in front of rock at -600 (clearance 176m -> front edge -424m)
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.0333)
	assert_true(nav._avoid_threats.empty(), "Does not swerve around obstacle well behind destination")


func test_steer_round_holds_preferred_side_past_cosine_085_and_in_tier2_tier3():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	# Large planet where shadow half-angle is ~60 deg (cosine 0.5 < 0.85)
	var large_planet := [[Vector3(0, 0, -10000), 8660.0]]
	var preferred := Vector3(1, 0, 0)
	# Heading tilted 40 deg toward -X (cosine ~0.766 < 0.85) still inside 60-deg shadow cone
	var desired_tilted := Vector3(-sin(deg2rad(40.0)), 0, -cos(deg2rad(40.0))) * 200.0
	var kept: Vector3 = Nav.steer_round(Vector3.ZERO, desired_tilted, large_planet, preferred)
	assert_gt(kept.x, 0.0, "Holds +X preferred side inside shadow cone even when cosine < 0.85")
	# Narrow-angle 2-sphere iterative tangent before 90-deg escape
	var narrow_pair := [[Vector3(200, 0, -1000), 450.0], [Vector3(-250, 0, -1200), 450.0]]
	var narrow: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 0, -200), narrow_pair, Vector3(1, 0, 0))
	assert_true(Nav._clears_all(Vector3.ZERO, narrow.normalized(), narrow_pair), "Clears both spheres")
	assert_gt(narrow.normalized().dot(Vector3(0, 0, -1)), 0.5, "Finds forward tangent instead of whipping 90 deg")
	# Symmetric Tier 2 crease respects preferred_side (both spheres block straight ahead)
	var sym_pair := [[Vector3(-9000, 0, 0), 15000.0, true], [Vector3(9000, 0, 0), 15000.0, true]]
	var up_choice: Vector3 = Nav.steer_round(Vector3(0, 0, 20000), Vector3(0, 0, -200), sym_pair, Vector3(0, 1, 0))
	var down_choice: Vector3 = Nav.steer_round(Vector3(0, 0, 20000), Vector3(0, 0, -200), sym_pair, Vector3(0, -1, 0))
	assert_gt(up_choice.y, 0.5, "Tier 2 crease keeps +Y preferred side")
	assert_lt(down_choice.y, -0.5, "Tier 2 crease keeps -Y preferred side")
	# Symmetric Tier 3 trap respects preferred_side
	var sym_triple := [
		[Vector3(-8000, 0, -4000), 9000.0, true],
		[Vector3(8000, 0, -4000), 9000.0, true],
		[Vector3(0, 0, -8000), 8500.0, true]
	]
	var t3_up: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 0, -200), sym_triple, Vector3(0, 1, 0))
	var t3_down: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 0, -200), sym_triple, Vector3(0, -1, 0))
	assert_gt(t3_up.y, 0.3, "Tier 3 search keeps +Y preferred side")
	assert_lt(t3_down.y, -0.3, "Tier 3 search keeps -Y preferred side")


func test_concentric_star_and_hazard_deduplicate_and_hysteresis_prevents_chatter():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var Hazard = load("res://src/scenes/game_world/sector_layout/hazard.gd")
	var star = _planet(2000.0, Vector3(0, 0, -4500))
	add_child_autofree(star)
	var hazard = Hazard.new()
	hazard.set_physics_process(false)
	hazard.core = 2000.0
	hazard.radius = 4000.0
	hazard.transform.origin = Vector3(0, 0, -4500)
	add_child_autofree(hazard)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3(0, 0, -200)
	add_child_autofree(ship)
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	stub(move_mock, "get_wanted_velocity").to_return(Vector3(0, 0, -200))
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	stub(move_mock, "acceleration").to_return(100.0)
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	# Verify concentric star + hazard both detected on refresh and merged cleanly without losing solid core
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.0333)
	assert_eq(nav._avoid_threats.size(), 1, "Solid star threat detected")
	assert_eq(nav._hazard_threats_cache.size(), 1, "Concentric hazard threat detected")
	assert_almost_eq(nav._avoid_threats[0][0], nav._hazard_threats_cache[0][0], Vector3.ONE * 0.01, "Share same origin")
	# Tier 3 boxed-in fallback with merged concentric star [centre, hazard_c, true, solid_c] must still clear solid_c
	var star_c := Vector3(0, 0, -6000)
	var solid_c: float = (2000.0 + 10.0) * Constants.NAV_AVOID_CLEARANCE
	var hazard_c: float = 5000.0 + 10.0 + Constants.HAZARD_AVOID_MARGIN
	var merged_star := [star_c, hazard_c, true, solid_c]
	var ring := [
		merged_star,
		[Vector3(-8000, 0, -2000), 8500.0, true],
		[Vector3(8000, 0, -2000), 8500.0, true],
		[Vector3(0, 8000, -2000), 8500.0, true],
		[Vector3(0, -8000, -2000), 8500.0, true]
	]
	var escaped: Vector3 = Nav.steer_round(Vector3(0, 0, -500), Vector3(0, 0, -200), ring)
	assert_true(Nav._clears_threat(Vector3(0, 0, -500), escaped.normalized(), [star_c, solid_c]), "Tier 3 solid fallback preserves inner solid star core")
	# Test hysteresis retention on a smaller rock: clearance = (40 + 10) * 1.6 = 80m, exit = 92m
	var out: Array = []
	var prev := [[Vector3(85, 0, -300), 80.0]]  # Sideways offset 85m: outside 80m, inside 92m
	Nav._retain_hysteresis_threats(Vector3.ZERO, Vector3(0, 0, -1), 500.0, prev, out)
	assert_eq(out.size(), 1, "Hysteresis retains tangent-skimming threat inside 1.15x clearance")
	var out_far: Array = []
	Nav._retain_hysteresis_threats(Vector3.ZERO, Vector3(0, 0, -1), 500.0, [[Vector3(95, 0, -300), 80.0]], out_far)
	assert_eq(out_far.size(), 0, "Drops threat once past 1.15x clearance")
	var out_away: Array = []
	Nav._retain_hysteresis_threats(Vector3.ZERO, Vector3(0, 0, 1), 500.0, prev, out_away)
	assert_eq(out_away.size(), 0, "Drops immediately when flying away")


func test_command_change_resets_avoidance_while_same_move_to_preserves_tangent():
	nav_system._avoid_tangent = Vector3(1, 0, 0)
	nav_system.set_command_move_to(Vector3(0, 0, -1000))
	assert_eq(nav_system._avoid_tangent, Vector3.ZERO, "New MOVE_TO resets stale tangent")
	nav_system._avoid_tangent = Vector3(1, 0, 0)
	nav_system.set_command_move_to(Vector3(0, 0, -1000))
	assert_eq(nav_system._avoid_tangent, Vector3(1, 0, 0), "Re-issuing same MOVE_TO preserves tangent")
	nav_system.set_command_stopping()
	assert_eq(nav_system._avoid_tangent, Vector3.ZERO, "Switching to STOPPING resets tangent")


func test_redirect_rotation_preserves_heading_turn_feedforward():
	var Movement = load("res://src/core/agents/components/movement_system.gd")
	var ship := RigidBody.new()
	add_child_autofree(ship)
	var move = Movement.new()
	ship.add_child(move)
	yield(get_tree(), "physics_frame")
	var dir0 := Vector3(0, 0, -1)
	var steered0 := Vector3(sin(0.03), 0, -cos(0.03)).normalized()
	move.request_rotation_to_pid(dir0, 0.0333)
	move.redirect_rotation_to(steered0, 0.0333)
	yield(get_tree(), "physics_frame")
	var dir1 := Vector3(0, 0, -1)
	var steered1 := Vector3(sin(0.06), 0, -cos(0.06)).normalized()
	move._heading_turn(dir1)
	var turn: Vector3 = move._heading_turn(steered1)
	assert_gt(turn.length(), 0.1, "Feed-forward tracks redirected steering across consecutive frames")


func test_slewed_avoidance_preserves_heading_turn_feedforward():
	var Movement = load("res://src/core/agents/components/movement_system.gd")
	var ship := RigidBody.new()
	add_child_autofree(ship)
	var move = Movement.new()
	ship.add_child(move)
	yield(get_tree(), "physics_frame")
	var step: float = move._step()
	var slew_step: float = Constants.NAV_AVOID_STEER_RATE * step
	var dir0 := Vector3(0, 0, -1)
	var dir1 := Vector3(sin(slew_step), 0, -cos(slew_step)).normalized()
	move._heading_turn(dir0)
	yield(get_tree(), "physics_frame")
	var turn: Vector3 = move._heading_turn(dir1)
	assert_gt(turn.length(), 0.5, "Full NAV_AVOID_STEER_RATE slew keeps feed-forward below HEADING_JUMP_RATE")


func test_hazard_threats_ignores_hazards_behind_ship_outside_clearance():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var Hazard = load("res://src/scenes/game_world/sector_layout/hazard.gd")
	var star = Hazard.new()
	star.set_physics_process(false)
	star.core = 5000.0
	star.radius = 15000.0
	star.transform.origin = Vector3.ZERO
	add_child_autofree(star)
	var out_behind: Array = []
	# 10 km past star and 12 km off-axis (dist = 15.62 km > 15.31 km clearance), flying +Z away
	Nav._hazard_threats(Vector3(12000, 0, 10000), Vector3(0, 0, 1), 5000.0, 10.0, [star], out_behind)
	assert_eq(out_behind.size(), 0, "Excludes behind-the-ship hazard outside clearance")
	var out_inside: Array = []
	Nav._hazard_threats(Vector3(0, 0, 10000), Vector3(0, 0, 1), 5000.0, 10.0, [star], out_inside)
	assert_eq(out_inside.size(), 1, "Still includes hazard when ship is inside its clearance")


func test_first_frame_slew_and_cruising_min_ttc():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var rock = _planet(200.0, Vector3(0, 0, -1000))  # clearance = 336m, surf_d = 664m -> ~3.3s at 200 m/s
	add_child_autofree(rock)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3(0, 0, -200)
	add_child_autofree(ship)
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "acceleration").to_return(100.0)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	var wanted := Vector3(0, 0, -80)  # Cruising slower than linear_velocity (664/80 = 8.3s > 8s, but 664/200 = 3.3s!)
	stub(move_mock, "get_wanted_velocity").to_return(wanted)
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	nav._avoid_timer = 0.0
	var dt := 0.0333
	nav._apply_obstacle_avoidance(null, dt)
	var args = get_call_parameters(move_mock, "steer_velocity")
	assert_not_null(args, "Cruising ship still deflects when linear_velocity gives short min_ttc")
	var steered: Vector3 = wanted + args[0]
	var turn_deg: float = rad2deg(wanted.normalized().angle_to(steered.normalized()))
	assert_gt(turn_deg, 0.5, "Deflection is non-zero")
	assert_lt(turn_deg, rad2deg(Constants.NAV_AVOID_STEER_RATE * dt) + 0.5, "First frame slews from wanted instead of snapping")


func test_two_sphere_escape_uses_closed_form_two_cone_tangent():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var pos := Vector3(0, 0, 2000)
	var a := [Vector3(-600, 0, 0), 900.0]
	var b := [Vector3(700, 0, -100), 950.0]
	var escape: Vector3 = Nav._two_sphere_escape(pos, Vector3(0, 0, -1), a, b)
	assert_ne(escape, Vector3.ZERO, "Finds closed-form two-cone escape")
	assert_true(Nav._clears_all(pos, escape, [a, b]), "Clears both spheres")
	assert_gt(escape.dot(Vector3(0, 0, -1)), 0.5, "Uses minimal forward pocket instead of jumping 90 deg")


func test_move_to_relaxes_clearance_for_valid_destination_inside_keepout_and_approach_uses_standoff():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var station = _planet(100.0, Vector3(0, 0, -500))
	add_child_autofree(station)
	Nav.forget_obstacles(get_tree())
	var dest := Vector3(0, 0, -360)  # 140m from centre: inside 1.6*(100+10)=176m, outside 110+15=125m
	var out: Array = []
	Nav._threats_along(Vector3.ZERO, Vector3(0, 0, -1), 1000.0, 10.0, [[Vector3(0, 0, -500), 100.0, station]], null, out, dest)
	assert_eq(out.size(), 1)
	assert_lt(float(out[0][1]), 140.0, "Relaxes clearance below destination distance")
	assert_gt(float(out[0][1]), 110.0, "Still preserves physical hull clearance")
	# APPROACH standoff subtracts safe_distance from lookahead
	remove_child(station)
	station.free()
	var rock = _planet(50.0, Vector3(0, 0, -1000))
	add_child_autofree(rock)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3(0, 0, -200)
	add_child_autofree(ship)
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "acceleration").to_return(500.0)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	stub(move_mock, "get_wanted_velocity").to_return(Vector3(0, 0, -200))
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	var target := Spatial.new()
	add_child_autofree(target)
	target.global_transform.origin = Vector3(0, 0, -1100)
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	nav.set_command_approach(target, true)
	nav._current_command["safe_distance"] = 600.0  # Holds at -500, well in front of rock at -1000
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(target, 0.0333)
	assert_true(nav._avoid_threats.empty(), "APPROACH lookahead subtracts safe_distance standoff")


func test_redirect_rotation_suppresses_velocity_align():
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var planet = _planet(500.0, Vector3(0, 0, -1500))
	add_child_autofree(planet)
	Nav.forget_obstacles(get_tree())
	var ship_script := GDScript.new()
	ship_script.source_code = "extends RigidBody\nfunc get_apparent_radius(): return 10.0\nfunc is_player(): return false\n"
	ship_script.reload()
	var ship := RigidBody.new()
	ship.set_script(ship_script)
	ship.linear_velocity = Vector3(0, 0, -200)
	add_child_autofree(ship)
	var move_mock = double("res://src/core/agents/components/movement_system.gd").new()
	stub(move_mock, "_ready").to_return(null)
	stub(move_mock, "acceleration").to_return(100.0)
	stub(move_mock, "steer_velocity").to_return(true)
	stub(move_mock, "redirect_rotation_to").to_return(null)
	stub(move_mock, "cancel_thrust_toward").to_return(null)
	add_child_autofree(move_mock)
	stub(move_mock, "get_wanted_velocity").to_return(Vector3(0, 0, -200))
	stub(move_mock, "get_requested_force").to_return(Vector3.ZERO)
	move_mock.align_to_velocity = true
	var nav = Nav.new()
	ship.add_child(nav)
	nav.agent_body = ship
	nav.movement_system = move_mock
	nav._avoid_timer = 0.0
	nav._apply_obstacle_avoidance(null, 0.0333)
	assert_false(move_mock.align_to_velocity, "Active avoidance redirect suppresses VelocityAlign counter-torque")


func test_clears_threat_sqrt_identity_and_cone_rings_match_trig_reference():
	seed(12345)
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	for _i in range(200):
		var dist: float = rand_range(10.0, 5000.0)
		var clearance: float = rand_range(1.0, dist * 1.1)
		var pos := Vector3.ZERO
		var dir := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5).normalized()
		var threat := [dir * dist, clearance]
		var heading := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5).normalized()
		var got: bool = Nav._clears_threat(pos, heading, threat)
		var cosine: float = heading.dot(dir)
		var expected: bool = true
		if cosine > 0.0:
			expected = (cosine <= 0.001) if dist <= clearance else (cosine <= cos(asin(clamp(clearance / dist, 0.0, 1.0))) + 0.001)
		assert_eq(got, expected, "sqrt(1 - (r/d)^2) matches cos(asin(r/d))")
	var rings: Array = Nav._cone_rings()
	assert_eq(rings.size(), 6, "6 cone rings precomputed")
	for ring in rings:
		assert_eq(ring[1].size(), 8, "8 azimuths per ring")
	for count in [1, 2, 5]:
		var threats: Array = []
		for _j in range(count):
			var centre := Vector3(rand_range(-600, 600), rand_range(-600, 600), rand_range(-1500, -400))
			threats.append([centre, rand_range(150.0, 450.0)])
		var steered: Vector3 = Nav.steer_round(Vector3.ZERO, Vector3(0, 0, -200), threats)
		assert_almost_eq(steered.length(), 200.0, 0.1, "steer_round preserves speed for %d threats" % count)
