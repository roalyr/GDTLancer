# Tests for the kinetic lance: its law (ShipLaws.lance_stats, lance_damage), LanceController
# (the throw and its aim, strikes, glances, the shove, lances left in the hull, reload, restock) and
# the charge command's run-up distance.

extends GutTest

const PartCatalog = preload("res://src/tests/helpers/reference_parts.gd")  # Fixed reference genes, not the tunable catalogue

const AgentScript = preload("res://src/core/agents/agent.gd")
const LanceScript = preload("res://src/core/agents/components/lance_controller.gd")
const CommandCharge = preload("res://src/core/agents/components/navigation_system/command_charge.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")


class NavigationStub extends Node:
	signal idled
	const CommandType = preload("res://src/core/agents/components/navigation_system.gd").CommandType
	func set_command_idle():
		emit_signal("idled")
	var target = null
	var type: int = 0
	var _current_command: Dictionary = {}
	func get_command_target():
		return target
	func get_current_command_type() -> int:
		return type

var thrower: RigidBody = null
var target: RigidBody = null
var lance: Spatial = null


func before_each():
	thrower = _make_body(Vector3.ZERO)
	target = _make_body(Vector3(0, 0, -30))
	lance = LanceScript.new()
	thrower.add_child(lance)
	lance.setup(thrower, "test_lance", ShipLaws.lance_stats(PartCatalog.genes("lance", 2)))


func after_each():
	for loose in get_tree().get_nodes_in_group("loose_lance"):
		loose.free()  # Glances and misses leave them in the world


func _make_body(position: Vector3) -> RigidBody:
	var body = AgentScript.new()
	add_child_autofree(body)
	body.global_transform.origin = position
	body.hull_max = 200.0
	body.hull = 200.0
	body.mass = 6000.0
	return body


func test_law():
	var stats: Dictionary = ShipLaws.lance_stats({"nail_mass": 200.0, "count": 3.0})
	assert_eq(stats.count, 3)
	assert_almost_eq(stats.mass, 200.0 * (3 + Constants.LAW_LANCE_SEAT_NAILS), 0.01, "Seat and quiver")
	assert_almost_eq(stats.damage, Constants.LAW_LANCE_DAMAGE[1], 0.01)
	assert_eq(ShipLaws.lance_damage(stats, Constants.LAW_LANCE_MIN_SPEED - 1.0), 0.0, "Too slow: glances off")
	assert_almost_eq(ShipLaws.lance_damage(stats, Constants.LAW_LANCE_REF_SPEED), stats.damage, 0.01)
	assert_almost_eq(ShipLaws.lance_damage(stats, 160.0), stats.damage * 160.0 / Constants.LAW_LANCE_REF_SPEED, 0.01, "Damage grows with speed")
	assert_eq(ShipLaws.lance_hit_chance(stats, 0.0), 1.0, "Square-on: sure")
	var slip: float = ShipLaws.lance_hit_chance(stats, Constants.LAW_LANCE_GLANCE_ANGLE)
	assert_almost_eq(slip, Constants.LAW_LANCE_SLIP_CHANCE, 0.001, "At the glance angle: only the slip chance (a 12 m lance)")
	assert_gt(ShipLaws.lance_hit_chance(stats, 20.0), 0.85, "Shallow off-angle: still likely")
	assert_gt(ShipLaws.lance_hit_chance(stats, 75.0), 0.0, "Past it: may slip in")
	assert_lt(ShipLaws.lance_hit_chance(stats, 75.0), slip)
	assert_eq(ShipLaws.lance_hit_chance(stats, 90.0), 0.0, "Side-on: never")
	var long_lance: Dictionary = ShipLaws.lance_stats({"nail_mass": 1000.0, "count": 3.0})
	assert_gt(ShipLaws.lance_hit_chance(long_lance, 70.0), ShipLaws.lance_hit_chance(stats, 70.0), "A longer lance slips in more often")
	assert_gt(ShipLaws.lance_stats({"nail_mass": 400.0, "count": 3.0}).damage, stats.damage, "A heavier lance hits harder")
	assert_eq(ShipLaws.lance_stats({"nail_mass": 200.0, "count": 3.4}).count, 3, "The count gene rounds")


func test_a_strike_damages_shoves_and_leaves_the_lance_in():
	var speed: float = Constants.LAW_LANCE_REF_SPEED
	thrower.linear_velocity = Vector3(0, 0, -speed)  # Nose on (-Z) at the reference speed
	var damage: float = lance.strike(target, Vector3(0, 0, -20), Vector3(0, 0, 1))
	assert_almost_eq(damage, lance.lance.damage, 0.01)
	assert_almost_eq(target.hull, 200.0 - damage, 0.01)
	assert_almost_eq(thrower.linear_velocity.z, -speed, 0.01, "The ship flies on: only the lance met it")
	assert_almost_eq(target.linear_velocity.z, -speed * lance.lance.nail_mass / target.mass, 0.01, "Shoved by the lance's momentum")
	var stuck := 0
	for child in target.get_children():
		if child.is_in_group(LanceScript.LANCE_GROUP):
			stuck += 1
	assert_eq(stuck, 1, "The lance stays in the hull")
	target.repair_hull()
	yield(get_tree(), "idle_frame")
	for child in target.get_children():
		assert_false(child.is_in_group(LanceScript.LANCE_GROUP), "Repairs take it out")


func test_in_release_range_it_throws_straight_at_the_target_cancelling_its_drift():
	thrower.linear_velocity = Vector3(40, 0, -150)  # Slipping sideways past it
	target.global_transform.origin = Vector3(0, 0, -(lance.get_reach() + 5.0 + Constants.LANCE_RELEASE_RANGE + 20.0))
	assert_true(lance.firing_solution(target).empty(), "Out of release range")
	target.global_transform.origin = Vector3(0, 0, -(lance.get_reach() + Constants.LANCE_RELEASE_RANGE * 0.5))
	var solution: Dictionary = lance.firing_solution(target)
	assert_false(solution.empty())
	var line: Vector3 = (target.global_transform.origin - lance.get_tip()).normalized()
	var relative: Vector3 = solution.velocity - target.linear_velocity
	assert_almost_eq(relative.normalized().dot(line), 1.0, 0.0001, "Relative to the target, the lance flies straight at its middle")
	assert_almost_eq(solution.closing, relative.length(), 0.01)
	assert_gt(solution.closing, 150.0, "The throw adds to the ship's own closing speed")
	thrower.linear_velocity = Vector3(300, 0, -100)
	assert_true(lance.firing_solution(target).empty(), "Slipping by faster than a throw can make up")
	thrower.linear_velocity = Vector3.ZERO
	assert_false(lance.firing_solution(target).empty(), "From a standstill the throw alone is past strike speed")


func test_a_lance_that_glances_off_or_misses_drifts_on_to_be_harpooned():
	thrower.linear_velocity = Vector3(0, 0, -(Constants.LAW_LANCE_MIN_SPEED - 10.0))
	lance.nails -= 1  # Thrown
	assert_eq(lance.strike(target, Vector3(0, 0, -20), Vector3(0, 0, 1), 0.0), 0.0, "Too slow: glances")
	var loose: Array = get_tree().get_nodes_in_group("loose_lance")
	assert_eq(loose.size(), 1, "Adrift")
	assert_gt(loose[0].linear_velocity.z, 0.0, "Off the face, back the way it came")
	assert_eq(loose[0].recoverable_lances_for(thrower), 1, "A harpoon brings it back")
	assert_true(loose[0].recover_lance_into(thrower))
	assert_eq(lance.nails, int(lance.lance.count))
	loose[0].free()
	var missed = lance.drop_lance(Vector3(0, 0, -100), Vector3(0, 0, -250))
	assert_eq(missed.linear_velocity, Vector3(0, 0, -250), "A miss flies on")
	assert_eq(missed.linear_damp, Constants.LANCE_LOOSE_DAMP, "and slows to a stop")
	missed.free()


func test_a_loose_lance_is_scooped_up_by_a_ship_close_and_slow():
	lance.nails -= 1  # Thrown
	var own: Vector3 = thrower.global_transform.origin
	var loose = lance.drop_lance(own + Vector3(0, 0, -(Constants.LANCE_SCOOP_RANGE + 20.0)), Vector3.ZERO)
	thrower.linear_velocity = Vector3.ZERO
	assert_false(loose.can_be_scooped_by(thrower), "Too far")
	loose.global_transform.origin = own + Vector3(0, 0, -(Constants.LANCE_SCOOP_RANGE - 10.0))
	thrower.linear_velocity = Vector3(0, 0, -(Constants.LANCE_SCOOP_SPEED + 30.0))
	assert_false(loose.can_be_scooped_by(thrower), "Too fast: it flies past")
	thrower.linear_velocity = Vector3(0, 0, -5.0)
	assert_true(loose.can_be_scooped_by(thrower), "Close and slow: no harpoon needed")
	loose._physics_process(Constants.LANCE_SCOOP_INTERVAL)
	assert_eq(lance.nails, int(lance.lance.count), "Back in the seat")
	yield(get_tree(), "idle_frame")
	assert_true(get_tree().get_nodes_in_group("loose_lance").empty(), "Gone from space")


# A ship throwing (armed) scoops nothing: in a charge at a rock from close by it would take each lance
# out of the face and throw it again, on and on. Safe, it takes them up.
func test_an_armed_ship_does_not_scoop_its_lances_back():
	lance.nails -= 1  # Thrown
	var loose = lance.drop_lance(thrower.global_transform.origin + Vector3(0, 0, -10.0), Vector3.ZERO)
	thrower.linear_velocity = Vector3.ZERO
	thrower.set_lances_armed(true)
	assert_false(loose.can_be_scooped_by(thrower), "Armed: left where it is")
	loose._physics_process(Constants.LANCE_SCOOP_INTERVAL)
	assert_eq(lance.nails, int(lance.lance.count) - 1, "still thrown")
	thrower.set_lances_armed(false)
	assert_true(loose.can_be_scooped_by(thrower), "Safe: scooped up")
	loose.free()


func test_each_of_the_players_throws_is_their_own():
	thrower.set_lances_armed(true)
	thrower._on_player_lance_launched(target)
	yield(get_tree(), "idle_frame")
	assert_false(lance.armed, "One volley per arming: lances are few")
	var navigation = NavigationStub.new()
	add_child_autofree(navigation)
	navigation.type = NavigationStub.CommandType.CHARGE
	thrower.navigation_system = navigation
	thrower.set_lances_armed(true)
	var idled: Array = []
	navigation.connect("idled", self, "_on_idled", [idled])
	thrower._on_player_lance_launched(target)
	yield(get_tree(), "idle_frame")
	assert_true(lance.armed, "In a charge it stays armed: CHARGE again throws the next")
	assert_eq(idled.size(), 1, "but the throw ends the charge: one volley per press, never pass after pass")
	thrower.navigation_system = null


func _on_idled(idled: Array) -> void:
	idled.append(true)


func test_a_thrown_lance_flies_kicks_the_ship_back_and_strikes():
	thrower.linear_velocity = Vector3(0, 0, -100)
	target.global_transform.origin = Vector3(0, 0, -(lance.get_reach() + 40.0))
	var solution: Dictionary = lance.firing_solution(target)
	watch_signals(lance)
	lance.fire(target, solution)
	assert_eq(lance.nails, int(lance.lance.count) - 1, "One lance thrown")
	assert_false(lance.is_seated(), "The next is sliding in")
	assert_almost_eq(thrower.linear_velocity.z, -100.0 + Constants.LANCE_LAUNCH_SPEED * lance.lance.nail_mass / thrower.mass, 0.01, "Kicked back by the throw")
	assert_signal_emitted(lance, "launched")
	for i in range(30):
		yield(get_tree(), "physics_frame")
	assert_lt(target.hull, 200.0, "It flew to the target and struck")
	lance._physics_process(lance.lance.reload + 0.1)
	assert_true(lance.is_seated(), "Reloaded")


func test_too_slow_or_oblique_glances_off():
	thrower.linear_velocity = Vector3(0, 0, -(Constants.LAW_LANCE_MIN_SPEED - 10.0))
	assert_eq(lance.strike(target, Vector3(0, 0, -20), Vector3(0, 0, 1), 0.0), 0.0)
	assert_eq(target.hull, 200.0)
	thrower.linear_velocity = Vector3(0, 0, -250)
	assert_eq(lance.strike(target, Vector3(8, 0, -30), Vector3(1, 0, 0.2).normalized(), 0.99), 0.0, "Nearly side-on, off the hull's middle: glances off")
	assert_gt(lance.strike(target, Vector3(8, 0, -30), Vector3(1, 0, 0.2).normalized(), 0.0), 0.0, "unless it slips between parts")
	lance.reload_left = 0.0
	thrower.linear_velocity = Vector3(0, 0, -250)
	target.linear_velocity = Vector3.ZERO
	assert_gt(lance.strike(target, Vector3(0, 0, -25), Vector3(1, 0, 0.2).normalized(), 0.5), 0.0, "Driving at the hull's middle: in, whichever face of its box it meets")
	lance.reload_left = 0.0
	thrower.linear_velocity = Vector3(-250, 0, -60)
	target.linear_velocity = Vector3.ZERO
	assert_eq(lance.strike(target, Vector3(0, 0, -25), Vector3(0, 0, 1), 0.99), 0.0, "Moving mostly sideways: a sideswipe glances")


func test_last_lance_then_restock():
	for i in range(3):
		lance.reload_left = 0.0
		lance.fire(target, {"direction": Vector3.FORWARD, "velocity": Vector3(0, 0, -300)})
	assert_eq(lance.nails, 0)
	assert_false(lance.is_seated())
	assert_eq(lance.restock(1), 1, "Restocks at most what it may")
	assert_eq(lance.restock(), 2)
	assert_true(lance.is_seated())


func test_a_lance_adds_to_damage_per_second_while_it_has_lances():
	var movement = load("res://src/core/agents/components/movement_system.gd").new()
	thrower.add_child(movement)
	thrower.movement_system = movement
	movement.linear_thrust = Constants.LAW_LANCE_REF_SPEED * thrower.mass * Constants.LINEAR_DRAG  # Top speed: the reference speed
	var throw: float = lance.lance.damage * (Constants.LAW_LANCE_REF_SPEED + Constants.LANCE_LAUNCH_SPEED) / Constants.LAW_LANCE_REF_SPEED
	assert_almost_eq(thrower.get_damage_per_second(), throw / max(lance.lance.reload, Constants.AI_CHARGE_PASS_TIME), 0.01, "One throw per pass, at top speed plus the launch")
	lance.nails = 0
	assert_eq(thrower.get_damage_per_second(), 0.0, "No lasers, no lances left")


func test_aim_stiffens_as_the_charge_closes():
	assert_eq(CommandCharge.aim_gain(Constants.NAV_CHARGE_PID_GAIN_FROM + 1.0), 1.0, "Usual aim from afar")
	assert_almost_eq(CommandCharge.aim_gain(Constants.NAV_CHARGE_PID_GAIN_FULL), Constants.NAV_CHARGE_PID_GAIN, 0.001)
	var middle: float = CommandCharge.aim_gain((Constants.NAV_CHARGE_PID_GAIN_FROM + Constants.NAV_CHARGE_PID_GAIN_FULL) * 0.5)
	assert_almost_eq(middle, (1.0 + Constants.NAV_CHARGE_PID_GAIN) * 0.5, 0.001, "Eases between")


func test_run_up_distance():
	assert_eq(CommandCharge.run_up_distance(150.0, 0.0, 0.0), 0.0, "The throw alone is past strike speed: no run-up while closing")
	assert_eq(CommandCharge.run_up_distance(150.0, 10.0, 90.0), 0.0, "Gaining on a runner: none either")
	assert_eq(CommandCharge.run_up_distance(150.0, -250.0, 200.0), INF, "Never fast enough for a runner faster than its top speed")


func test_salvage_recovers_lances_that_fit_the_seat():
	thrower.linear_velocity = Vector3(0, 0, -200)
	lance.nails -= 1  # Thrown (fire)
	lance.strike(target, Vector3(0, 0, -20), Vector3(0, 0, 1))
	target.is_wreck = true
	var other = _make_body(Vector3(50, 0, 0))
	var heavy = LanceScript.new()
	other.add_child(heavy)
	heavy.setup(other, "heavy", ShipLaws.lance_stats({"nail_mass": 600.0, "count": 3.0}), 1)
	assert_eq(target.recoverable_lances_for(other), 0, "A lance of another size does not fit that seat")
	assert_eq(target.recoverable_lances_for(thrower), 1)
	assert_true(target.recover_lance_into(thrower))
	assert_eq(lance.nails, 3, "Back in the quiver")
	assert_eq(target.recoverable_lances_for(thrower), 0)
	assert_false(target.recover_lance_into(thrower), "Nothing left to recover (and the quiver is full)")


func test_a_run_up_never_runs_away_for_good():
	var needed_run_up: float = CommandCharge.run_up_distance(200.0, -50.0, 100.0)
	assert_gt(needed_run_up, 0.0, "A runner below top speed needs a positive run-up")
	assert_lt(needed_run_up, INF, "and reaches strike speed in finite distance")
	assert_eq(CommandCharge.run_up_distance(200.0, -50.0, 250.0), INF, "Against a runner faster than top speed, no run-up catches it")


func test_a_charge_is_seen_coming_and_makes_the_charger_an_enemy():
	target.global_transform.origin = Vector3(0, 0, -400)
	thrower.linear_velocity = Vector3(0, 0, -150)
	assert_false(lance.is_charging(target), "Disarmed: no charge")
	lance.armed = true
	assert_true(lance.is_charging(target), "Armed, nose on, closing fast on a line that meets it")
	thrower.linear_velocity = Vector3(0, 0, 30)
	assert_false(lance.is_charging(target), "Not closing")
	thrower.linear_velocity = Vector3(60, 0, -150)
	assert_false(lance.is_charging(target), "Its drift would carry it well wide")
	thrower.linear_velocity = Vector3(0, 0, -150)
	target.global_transform.origin = Vector3(0, 0, -1500)
	assert_false(lance.is_charging(target), "Still too far to tell")
	target.global_transform.origin = Vector3(0, 0, -400)
	var navigation = NavigationStub.new()
	thrower.navigation_system = navigation
	var elsewhere = Spatial.new()
	navigation.target = elsewhere
	assert_false(lance.is_charging(target), "Flying at something else: it only passes")
	navigation.target = target
	assert_true(lance.is_charging(target), "Flying at it")
	thrower.navigation_system = null
	elsewhere.free()
	navigation.free()
	target.faction = "verdant"
	thrower.faction = "verdant_other"
	assert_false(target.is_enemy_of(thrower))
	watch_signals(EventBus)
	lance._announce_charges()
	assert_signal_emitted_with_parameters(EventBus, "agent_charged", [target, thrower])
	assert_true(target.is_enemy_of(thrower), "Charged at: the charger is an enemy now")
	lance._announce_charges()
	assert_signal_emit_count(EventBus, "agent_charged", 1, "Once a pass")


func test_an_off_axis_launcher_twists_the_ship_and_a_pair_cancels():
	var left = LanceScript.new()
	var right = LanceScript.new()
	for launcher in [left, right]:
		thrower.add_child(launcher)
	left.setup(thrower, "left", lance.lance, -1, 0, 2)
	right.setup(thrower, "right", lance.lance, -1, 1, 2)
	assert_lt(left.mount_offset, 0.0)
	assert_gt(right.mount_offset, 0.0)
	var throw := {"direction": Vector3.FORWARD, "velocity": Vector3(0, 0, -300)}
	left.fire(target, throw)
	var twist: float = thrower.angular_velocity.y
	assert_ne(twist, 0.0, "Thrown off the axis: the kick twists the ship")
	right.fire(target, throw)
	assert_almost_eq(thrower.angular_velocity.y, 0.0, 0.0001, "A volley from both sides cancels")
	assert_almost_eq(thrower.linear_velocity.z, 2.0 * Constants.LANCE_LAUNCH_SPEED * lance.lance.nail_mass / thrower.mass, 0.01, "but the kicks add up")


func test_seated_lance_is_visible_at_dedicated_hardpoint_without_quiver():
	assert_true(Constants.LANCE_SHOW_ON_HULL, "Seated lance is shown on the hull")
	var mount := Vector3(1.5, -0.4, -7.2)
	var hardpoint_lance = LanceScript.new()
	thrower.add_child(hardpoint_lance)
	hardpoint_lance.setup(thrower, "hp_lance", lance.lance, -1, 0, 1, mount)
	assert_null(hardpoint_lance.get_node_or_null("Quiver"), "Quiver is internal: no Quiver node")
	assert_not_null(hardpoint_lance._seat_mesh)
	assert_true(hardpoint_lance._seat_mesh.visible, "Seated lance is visible when armed/loaded")
	var length: float = float(hardpoint_lance.lance.length)
	assert_eq(hardpoint_lance._seat_mesh.transform.origin, mount + Vector3(0, 0, -length * 0.5))
	assert_eq(hardpoint_lance.get_tip(), thrower.global_transform.xform(mount + Vector3(0, 0, -length)))
	hardpoint_lance.fire(target, {"direction": Vector3.FORWARD, "velocity": Vector3(0, 0, -300)})
	assert_false(hardpoint_lance._seat_mesh.visible, "Hidden while reloading")
	hardpoint_lance._physics_process(hardpoint_lance.lance.reload + 0.1)
	assert_true(hardpoint_lance._seat_mesh.visible, "Visible again once reloaded")
	while hardpoint_lance.nails > 0:
		hardpoint_lance.reload_left = 0.0
		hardpoint_lance.fire(target, {"direction": Vector3.FORWARD, "velocity": Vector3(0, 0, -300)})
	assert_false(hardpoint_lance._seat_mesh.visible, "Hidden when out of lances")
	hardpoint_lance.restock(1)
	assert_true(hardpoint_lance._seat_mesh.visible, "Visible again after restock")


func test_lance_accelerator_extends_release_range():
	thrower.fit_stats = {"lance_accel": 0.5}
	assert_almost_eq(lance.get_release_range(), Constants.LANCE_RELEASE_RANGE * (1.0 + 0.5 * Constants.LAW_LANCE_ACCEL_RANGE_MULT), 0.01)
	var radius: float = target.get_apparent_radius()
	target.global_transform.origin = Vector3(0, 0, -(lance.get_reach() + radius + Constants.LANCE_RELEASE_RANGE * 2.0))
	assert_false(lance.firing_solution(target).empty(), "Accelerated lance throws from beyond base release range")


func test_loose_lance_spawn_enforces_dedicated_sector_cap():
	var LooseLanceScript = load("res://src/core/agents/components/loose_lance.gd")
	for i in range(Constants.LANCE_LOOSE_MAX + 3):
		var l = LooseLanceScript.new()
		l.setup(MeshInstance.new(), 10.0, 200.0, Vector3(i * 50.0, 0, 0), Vector3.FORWARD, Vector3.ZERO)
		add_child_autofree(l)
		l.wreck_time_ms = 1000 + i
	yield(get_tree(), "idle_frame")
	var remaining: Array = get_tree().get_nodes_in_group("loose_lance")
	assert_eq(remaining.size(), Constants.LANCE_LOOSE_MAX, "Loose lances trimmed to dedicated LANCE_LOOSE_MAX cap on spawn")
