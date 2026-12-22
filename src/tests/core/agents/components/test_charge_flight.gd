# Tests for a lance charge as flown (command_charge): under the target's guns it strafes, nose on
# the lead; within strike range it comes in head-on and throws; then it breaks off on a spiral, its
# nose kept on the target, and comes back for another pass.

extends GutTest

const CommandCharge = preload("res://src/core/agents/components/navigation_system/command_charge.gd")
const Genome = preload("res://src/core/evolution/genome.gd")
const AgentSystemScript = preload("res://src/core/systems/agent_system.gd")

const LANCER = {"ship": {"type": 1, "size": 0.6, "shares": {"structure": 0.3, "engine": 0.5, "reactor": 0.08, "capacitor": 0.04, "hold": 0.08}},
	"tools": [{"kind": "laser", "type": 1}], "modules": [{"kind": "lance", "type": 1}]}
const GUNSHIP = {"ship": {"type": 2, "size": 1.0, "shares": {"structure": 0.55, "engine": 0.2, "reactor": 0.1, "capacitor": 0.05, "hold": 0.1}},
	"tools": [{"kind": "laser", "type": 2}, {"kind": "laser", "type": 2}], "modules": [{}, {}]}

var _container: Spatial = null
var _saved = []
var _saved_evolved: Dictionary = {}


func before_each():
	_container = Spatial.new()
	add_child_autofree(_container)
	_saved = [GlobalRefs.agent_container, GlobalRefs.asset_system, Engine.time_scale, Engine.iterations_per_second]
	_saved_evolved = TemplateDatabase.evolved.duplicate()
	GlobalRefs.agent_container = _container
	var assets = load("res://src/core/systems/asset_system.gd").new()
	add_child_autofree(assets)
	GlobalRefs.asset_system = assets


func after_each():
	GlobalRefs.agent_container = _saved[0]
	GlobalRefs.asset_system = _saved[1]
	Engine.time_scale = _saved[2]
	Engine.iterations_per_second = _saved[3]
	TemplateDatabase.evolved = _saved_evolved


func _ship(design: Dictionary, id: String, faction: String, at: Vector3) -> RigidBody:
	var genome: Dictionary = design.duplicate(true)
	var slot: String = Genome.slot_size(genome)
	for group in ["tools", "modules"]:
		for i in range(genome[group].size()):
			genome[group][i] = Genome._fitted(genome[group][i], slot)
	var built: Dictionary = Genome.build(genome, id, faction)
	var spawner = AgentSystemScript.new()
	autofree(spawner)
	var body = spawner.spawn_npc_from_template(Constants.NPC_BASE_TEMPLATE_PATH, at, {"faction": faction, "ship_template_id": built.ship_template_id, "fit": built.fit})
	body.get_node(Constants.AI_CONTROLLER_NODE_NAME).set_physics_process(false)  # Flown by the command alone
	return body


func test_strafe_only_under_the_guns_and_never_in_the_strike():
	assert_eq(CommandCharge.strafe_share(1500.0, 250.0, 1000.0), 0.0, "Out of its reach: straight in")
	assert_eq(CommandCharge.strafe_share(900.0, 250.0, 1000.0), 1.0, "Under its guns: the full strafe")
	assert_eq(CommandCharge.strafe_share(240.0, 250.0, 1000.0), 0.0, "In the strike: head-on")
	assert_between(CommandCharge.strafe_share(250.0 + Constants.NAV_CHARGE_STRAFE_EASE * 0.5, 250.0, 1000.0), 0.4, 0.6, "Easing out before it")
	assert_eq(CommandCharge.strafe_share(500.0, 250.0, 0.0), 0.0, "An unarmed target: straight in")


func test_a_charge_strafes_in_strikes_head_on_and_breaks_off_watching():
	Engine.iterations_per_second = 240
	Engine.time_scale = 4.0
	var lancer = _ship(LANCER, "charge_test_lancer", "verdant", Vector3(0, 0, 2500))
	var gunship = _ship(GUNSHIP, "charge_test_gunship", "violet", Vector3.ZERO)
	yield(get_tree(), "idle_frame")
	gunship.axis_lock_linear_x = true  # A sitting target
	gunship.axis_lock_linear_y = true
	gunship.axis_lock_linear_z = true
	lancer.set_lances_armed(true)
	lancer.command_charge(gunship)
	var nav = lancer.navigation_system
	var reach: float = lancer.weapon_reach_of(gunship)
	var nails: int = lancer.get_lance_nails()
	var strafed := 0.0  # Most degrees its velocity was off the line under the guns
	var strike_off := 0.0  # Most degrees off it in the strike, before the throw
	var watched_off := 0.0  # Most degrees its nose was off the target while breaking off
	var broke_off := false
	var came_back := false
	for i in range(240 * 15):  # 15 s of game time at most
		yield(get_tree(), "physics_frame")
		var to: Vector3 = gunship.global_transform.origin - lancer.global_transform.origin
		var distance: float = to.length()
		var velocity: Vector3 = lancer.linear_velocity
		var cmd: Dictionary = nav._current_command
		var off: float = rad2deg(velocity.angle_to(to)) if velocity.length() > 50.0 else 0.0
		if cmd.get("running_up", false):
			broke_off = true
			if distance > 200.0:
				watched_off = max(watched_off, rad2deg((-lancer.global_transform.basis.z).angle_to(to)))
		elif broke_off:
			came_back = true
			break
		elif lancer.get_lance_nails() == nails:
			if distance < reach * 0.8 and distance > 600.0:
				strafed = max(strafed, off)
			if distance < 230.0 and distance > 130.0:
				strike_off = max(strike_off, off)
	assert_gt(strafed, Constants.NAV_CHARGE_STRAFE_ANGLE * 0.6, "Under its guns it came in across them")
	assert_lt(strike_off, 20.0, "In the strike, head-on (passing beside its hull)")
	assert_lt(lancer.get_lance_nails(), nails, "It threw")
	assert_true(broke_off, "and broke off")
	assert_lt(watched_off, 30.0, "its nose kept on the target")
	assert_true(came_back, "then came in again")


func test_rocks_and_debris_are_charged_straight_ships_the_long_way():
	var NavigationSystem = load("res://src/core/agents/components/navigation_system.gd")
	var ship = load("res://src/core/agents/agent.gd").new()
	autofree(ship)
	assert_false(NavigationSystem.is_straight_charge(ship), "A live ship: strafe and break off")
	ship.is_wreck = true
	assert_true(NavigationSystem.is_straight_charge(ship), "A wreck: straight")
	var rock = load("res://scenes/prefabs/celestial/asteroid.tscn").instance()
	autofree(rock)
	assert_true(NavigationSystem.is_straight_charge(rock), "A rock: straight")


# The default ship (the light prospector) charging a rock 2 km off: well past the old 45-80 m/s
# crawl, and it stops at the standoff without hitting it.
func test_a_rock_charge_flies_at_speed_and_stops_short():
	Engine.iterations_per_second = 60
	Engine.time_scale = 4.0
	var ship_id := "preset_ship_archetype_basalt"
	var preset = load(Constants.ARCHETYPE_SHIPS_DIR.plus_file(ship_id + ".tres"))
	TemplateDatabase.register_evolved(preset)
	for part_id in preset.equipped_tools + preset.equipped_modules:
		if TemplateDatabase.get_template(part_id) == null:
			TemplateDatabase.register_evolved(load(Constants.PARTS_DIR.plus_file("%s.tres" % part_id)))
	var spawner = AgentSystemScript.new()
	autofree(spawner)
	var body = spawner.spawn_npc_from_template(Constants.NPC_BASE_TEMPLATE_PATH, Vector3(0, 0, 2000), {"faction": "verdant", "ship_template_id": ship_id, "fit": {"tools": preset.equipped_tools, "modules": preset.equipped_modules}})
	body.get_node(Constants.AI_CONTROLLER_NODE_NAME).set_physics_process(false)
	var rock = load("res://scenes/prefabs/celestial/asteroid.tscn").instance()
	rock.scale = Vector3.ONE * 60.0
	_container.add_child(rock)
	yield(get_tree(), "idle_frame")
	body.set_lances_armed(true)
	body.command_charge(rock)
	var fastest := 0.0
	var closest := INF
	var settled := 0
	for i in range(60 * 40):
		yield(get_tree(), "physics_frame")
		fastest = max(fastest, body.linear_velocity.length())
		closest = min(closest, body.global_transform.origin.distance_to(rock.global_transform.origin) - rock.get_apparent_radius())
		if fastest > body.get_top_speed() * 0.85 and body.linear_velocity.length() < 5.0:
			settled += 1
			if settled >= 30:
				break
		else:
			settled = 0
	assert_gt(fastest, body.get_top_speed() * 0.85, "Near its top speed on the way in")
	assert_gt(closest, body.get_apparent_radius(), "Never into the rock")
	assert_lt(body.linear_velocity.length(), 5.0, "Holding at the standoff")


# A charge at an ore chunk flies straight at it and on through the shove: no break-off.
func test_a_charge_at_debris_never_breaks_off():
	Engine.iterations_per_second = 240
	Engine.time_scale = 4.0
	var lancer = _ship(LANCER, "charge_test_debris", "verdant", Vector3(0, 0, 1500))
	var chunk = load("res://src/scenes/game_world/celestial/ore_chunk.gd").new()
	chunk.setup({Constants.MINING_DEPOSIT: 4}, null, 3.0)
	_container.add_child(chunk)
	yield(get_tree(), "idle_frame")
	lancer.set_lances_armed(true)
	lancer.command_charge(chunk)
	var nav = lancer.navigation_system
	var off := 0.0  # Most degrees its velocity was off the line to the chunk, once moving, until it gets there
	var reached := false
	var after_reached := 0
	for i in range(240 * 4):
		yield(get_tree(), "physics_frame")
		if bool(nav._current_command.get("running_up", false)):
			assert_true(false, "Never breaks off")
			break
		var to: Vector3 = chunk.global_transform.origin - lancer.global_transform.origin
		if to.length() < 100.0:
			reached = true
		if reached:
			after_reached += 1
			if after_reached >= 60:
				break
		elif lancer.linear_velocity.length() > 30.0:
			off = max(off, rad2deg(lancer.linear_velocity.angle_to(to)))
	assert_true(reached, "It got there")
	for loose in get_tree().get_nodes_in_group("loose_lance"):  # A lance lost in the shove lands outside the container
		loose.free()
	assert_lt(off, 15.0, "Straight at it: no strafe, no spiral")


class _FakeTool:
	var tool_type: String = ""
	var optimal_range: float = 0.0
	var falloff: float = 0.0
	func _init(p_type: String, p_opt: float, p_falloff: float = 0.0) -> void:
		tool_type = p_type
		optimal_range = p_opt
		falloff = p_falloff


class _FakeTools extends Node:
	var list: Array = []
	func get_tool_count() -> int:
		return list.size()
	func get_tool(index: int):
		return list[index]


func test_charge_thrust_preserves_forward_speed_and_ignores_missiles():
	var reach: float = 1200.0
	var outer: float = reach * Constants.NAV_CHARGE_STRAFE_REACH
	assert_between(CommandCharge.strafe_share(outer - Constants.NAV_CHARGE_STRAFE_EASE * 0.5, 250.0, reach), 0.4, 0.6, "Smooth ramp-in at outer edge")

	var lead := Vector3(0, 0, -1)
	var across := Vector3(1, 0, 0)
	var top_speed: float = 200.0
	var accel: float = 100.0
	# Far approach against a fast tangential target: pure thrust along lead, no 3x drift deflection.
	var far_thrust: Vector3 = CommandCharge.charge_thrust(lead, lead, across, 0.0, 3000.0, 250.0, Vector3.ZERO, Vector3(200.0, 0, 0), top_speed, accel)
	assert_almost_eq(far_thrust.dot(lead), 1.0, 0.001, "Far approach puts full thrust along lead")

	# Entering strafe band at full forward speed: keeps >= 80% thrust forward and adds lateral dodge.
	var enter_thrust: Vector3 = CommandCharge.charge_thrust(lead, lead, across, 1.0, 800.0, 250.0, Vector3(0, 0, -top_speed), Vector3.ZERO, top_speed, accel)
	assert_gt(enter_thrust.dot(lead), 0.79, "Entering strafe band never brakes forward thrust")
	assert_gt(enter_thrust.dot(across), 0.5, "Entering strafe band accelerates laterally")

	# Steady-state strafe: forward thrust matches cos(angle) and lateral matches sin(angle).
	var strafe_rad: float = deg2rad(Constants.NAV_CHARGE_STRAFE_ANGLE)
	var steady_vel := Vector3(top_speed * sin(strafe_rad), 0, -top_speed * cos(strafe_rad))
	var steady_thrust: Vector3 = CommandCharge.charge_thrust(lead, lead, across, 1.0, 800.0, 250.0, steady_vel, Vector3.ZERO, top_speed, accel)
	assert_almost_eq(steady_thrust.dot(lead), cos(strafe_rad), 0.001, "Steady strafe forward thrust matches cos(strafe angle)")
	assert_almost_eq(steady_thrust.dot(across), sin(strafe_rad), 0.001, "Steady strafe lateral thrust matches sin(strafe angle)")

	# Ease-out: counters excess sideways velocity while keeping >= 80% thrust forward.
	var ease_thrust: Vector3 = CommandCharge.charge_thrust(lead, lead, across, 0.1, 300.0, 250.0, Vector3(80.0, 0, -top_speed), Vector3.ZERO, top_speed, accel)
	assert_lt(ease_thrust.dot(across), 0.0, "Ease-out cancels excess sideways velocity")
	assert_gt(ease_thrust.dot(lead), 0.5, "Ease-out keeps positive forward thrust while cancelling drift")

	# Final strike inside strike_at: cancels sideways drift.
	var strike_thrust: Vector3 = CommandCharge.charge_thrust(lead, lead, across, 0.0, 200.0, 250.0, Vector3(80.0, 0, -top_speed), Vector3.ZERO, top_speed, accel)
	assert_lt(strike_thrust.dot(Vector3(80.0, 0, 0)), 0.0, "Final strike leans against sideways drift")

	# gun_reach_of ignores missiles and harpoons, using laser optimal+falloff and cannon optimal.
	var holder := Node.new()
	add_child_autofree(holder)
	var tools := _FakeTools.new()
	tools.name = "ToolController"
	tools.list = [
		_FakeTool.new("missile", 4000.0, 0.0),
		_FakeTool.new("harpoon", 1800.0, 0.0),
		_FakeTool.new("laser", 900.0, 300.0),
		_FakeTool.new("cannon", 1100.0, 400.0),
	]
	holder.add_child(tools)
	assert_almost_eq(CommandCharge.gun_reach_of(holder), 1200.0, 0.01, "gun_reach_of ignores missiles/harpoons and uses laser optimal+falloff")
	tools.list = [_FakeTool.new("missile", 4000.0, 0.0), _FakeTool.new("harpoon", 1800.0, 0.0)]
	assert_almost_eq(CommandCharge.gun_reach_of(holder), 0.0, 0.01, "Missile-only target has 0 direct-fire gun reach")


func test_high_speed_charge_lines_up_nose_and_caps_strafe_drift():
	var direction := Vector3(0, 0, -1)
	var launch_speed: float = 150.0

	# 1. Zero drift: points straight at target.
	var straight: Vector3 = CommandCharge.strike_nose(direction, Vector3(0, 0, -300.0), Vector3.ZERO, launch_speed)
	assert_almost_eq(straight.dot(direction), 1.0, 0.001, "Zero drift aims straight at target")

	# 2. Moderate sideways drift: matches LanceController.firing_solution() throw vector.
	var drift := Vector3(100.0, 0, 0)
	var expected: Vector3 = (direction * sqrt(launch_speed * launch_speed - 100.0 * 100.0) - drift).normalized()
	var compensated: Vector3 = CommandCharge.strike_nose(direction, Vector3(100.0, 0, -300.0), Vector3.ZERO, launch_speed)
	assert_almost_eq(compensated.dot(expected), 1.0, 0.001, "strike_nose matches firing_solution throw direction")

	# 3. Extreme drift > launch_speed: clamped to aim cone, stays forward and leans against drift.
	var clamped: Vector3 = CommandCharge.strike_nose(direction, Vector3(250.0, 0, -300.0), Vector3.ZERO, launch_speed)
	assert_gt(clamped.dot(direction), 0.45, "Extreme drift stays forward inside aim cone")
	assert_lt(clamped.x, 0.0, "Extreme drift still leans against sideways slip")

	# 4. High-speed strafe caps lateral velocity at LANCE_LAUNCH_SPEED * 0.65 (97.5 m/s).
	var cap: float = Constants.LANCE_LAUNCH_SPEED * 0.65
	var high_thrust: Vector3 = CommandCharge.charge_thrust(direction, direction, Vector3(1, 0, 0), 1.0, 800.0, 400.0, Vector3(cap, 0, -500.0), Vector3.ZERO, 500.0, 250.0)
	assert_gt(high_thrust.dot(direction), 0.98, "High-speed ship at lateral cap puts >98% thrust forward")
	assert_lt(high_thrust.x, 0.2, "High-speed ship does not accelerate laterally past cap")

	# 5. aim_gain ramps up early when strike_at is expanded for high closing speed.
	assert_gt(CommandCharge.aim_gain(350.0, 460.0), 1.0, "aim_gain ramps up early for high-speed strike_at")
