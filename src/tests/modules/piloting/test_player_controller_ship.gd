# Tests for PlayerControllerShip docking input.

extends "res://addons/gut/test.gd"

var PlayerControllerScript = load("res://src/modules/piloting/player_controller_ship.gd")


func before_each():
	GameState.reset_state()


func after_each():
	GameState.reset_state()


func test_dock_without_a_station_never_docks_at_the_sector():
	var controller = PlayerControllerScript.new()
	GameState.current_sector_id = "sector_elace"
	watch_signals(EventBus)

	controller._on_dock_button_pressed()

	assert_signal_not_emitted(EventBus, "player_docked", "Docking is only ever at a station.")
	assert_signal_emitted(EventBus, "dock_action_feedback")
	GameState.current_sector_id = ""
	controller.free()


func test_docking_at_a_selected_station_depends_on_distance_to_its_hull():
	var station = StaticBody.new()
	station.set_script(load("res://src/scenes/game_world/station/dockable_station.gd"))
	station.location_id = "station_test"
	station.obstacle_radius = 100.0
	add_child_autofree(station)
	var ship = RigidBody.new()
	add_child_autofree(ship)
	var controller = PlayerControllerScript.new()
	controller.agent_body = ship
	controller._selected_target = station
	watch_signals(EventBus)

	ship.global_transform.origin = Vector3(0, 0, 100.0 + Constants.DOCKING_ACTION_RADIUS + 50.0)
	controller._on_dock_button_pressed()
	assert_signal_not_emitted(EventBus, "player_docked", "Too far from the hull.")

	ship.global_transform.origin = Vector3(0, 0, 100.0 + Constants.DOCKING_ACTION_RADIUS - 50.0)
	controller._on_dock_button_pressed()
	assert_signal_emitted_with_parameters(EventBus, "player_docked", ["station_test"])
	controller.free()


func test_dock_without_target_or_sector_reports_failure():
	var controller = PlayerControllerScript.new()
	watch_signals(EventBus)

	controller._on_dock_button_pressed()

	assert_signal_not_emitted(EventBus, "player_docked")
	assert_signal_emitted(EventBus, "dock_action_feedback")
	controller.free()


func test_each_tool_button_toggles_only_its_own_tool_on_a_valid_target():
	GameState.weapons_safe = false  # A factionless target counts as neutral (see the safety test)
	var Agent = load("res://src/core/agents/agent.gd")
	var Tools = load("res://src/core/agents/components/tool_controller.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	ship.power = 100.0
	var tools = Tools.new()
	ship.add_child(tools)
	var laser = UtilityToolTemplate.new()
	laser.tool_type = "laser"
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	tools.set_tools([laser, harpoon])
	var enemy = Agent.new()
	add_child_autofree(enemy)
	enemy.global_transform.origin = Vector3(0, 0, -300)
	var controller = PlayerControllerScript.new()
	controller.agent_body = ship
	controller._tool_controller = tools
	controller._selected_target = enemy
	watch_signals(EventBus)

	controller._on_tool_button_pressed(0)
	assert_true(tools.is_active(0), "Laser button fires the laser at the selected ship.")
	assert_false(tools.is_active(1))
	controller._on_tool_button_pressed(1)
	assert_false(tools.is_active(1), "Harpoon button refuses a live ship")
	assert_signal_emitted(EventBus, "attack_action_feedback")
	controller._on_tool_button_pressed(0)
	assert_false(tools.is_active(0), "Pressed again: ceases.")
	controller.free()


func test_double_click_approaches_and_the_buttons_toggle_to_a_coast():
	var Agent = load("res://src/core/agents/agent.gd")
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	var nav = NavStub.new()
	nav.name = "NavigationSystem"
	ship.add_child(nav)
	var enemy = Agent.new()
	add_child_autofree(enemy)
	var controller = PlayerControllerScript.new()
	var recorder = autofree(CommandRecorder.new())
	controller.agent_body = ship
	controller.agent_script = recorder
	controller._selected_target = enemy

	controller.handle_target_double_click()
	assert_eq(recorder.last, "approach", "As the Approach button does")
	nav._current_command = {"target_node": enemy}
	nav.type = Nav.CommandType.APPROACH
	controller.handle_target_double_click()
	assert_eq(recorder.last, "approach", "A double click never lets go")
	controller._on_Player_Approach_Pressed()
	assert_eq(recorder.last, "idle", "Pressed again: lets go (still, so it drifts)")
	ship.linear_velocity = Vector3(0, 0, -50)
	nav.type = Nav.CommandType.FLEE
	controller._on_Player_Flee_Pressed()
	assert_eq(recorder.last, "move_direction", "Moving: it keeps going that way")
	nav.type = Nav.CommandType.ORBIT
	nav._current_command = {"target_node": ship}
	controller._on_Player_Orbit_Pressed()
	assert_eq(recorder.last, "orbit", "Another target: a new course")
	controller.free()


# ORBIT, FLEE and APPROACH with nothing selected say so (they did nothing, silently).
func test_course_buttons_with_nothing_selected_say_so():
	var ship = load("res://src/core/agents/agent.gd").new()
	add_child_autofree(ship)
	var controller = PlayerControllerScript.new()
	var recorder = autofree(CommandRecorder.new())
	controller.agent_body = ship
	controller.agent_script = recorder
	watch_signals(EventBus)
	controller._on_Player_Orbit_Pressed()
	assert_signal_emitted_with_parameters(EventBus, "attack_action_feedback", [false, "Select something to orbit"])
	controller._on_Player_Flee_Pressed()
	assert_signal_emitted_with_parameters(EventBus, "attack_action_feedback", [false, "Select something to flee from"])
	controller._on_Player_Approach_Pressed()
	assert_signal_emitted_with_parameters(EventBus, "attack_action_feedback", [false, "Select something to approach"])
	assert_eq(recorder.last, "", "and fly nothing")
	assert_eq(controller.approach_hold(ship), 0.0, "No tools: an approach flies all the way in")
	controller.free()


func test_the_hold_notice_names_the_distance():
	assert_string_starts_with(PlayerControllerScript.hold_notice(601.0), "Holding at weapon range: 601 m off")
	assert_string_starts_with(PlayerControllerScript.hold_notice(1800.0), "Holding at weapon range: 1.8 km off")


class CommandRecorder:
	extends Node
	var last := ""
	func command_charge(_target):
		last = "charge"
	func command_approach(_target, _at_weapons = false):
		last = "approach"
	func command_stop():
		last = "stop"
	func command_idle():
		last = "idle"
	func command_move_direction(_direction):
		last = "move_direction"
	func command_orbit(_target):
		last = "orbit"


class NavStub:
	extends Node
	const CommandType = preload("res://src/core/agents/components/navigation_system.gd").CommandType
	var type := 0
	var _current_command := {}
	func get_current_command_type() -> int:
		return type


func test_approach_rams_while_the_lance_is_armed():
	GameState.weapons_safe = false  # A factionless target counts as neutral (see the safety test)
	var Agent = load("res://src/core/agents/agent.gd")
	var ShipLaws = load("res://src/core/systems/ship_laws.gd")
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	var lance = load("res://src/core/agents/components/lance_controller.gd").new()
	ship.add_child(lance)
	lance.setup(ship, "lance", ShipLaws.lance_stats({"nail_mass": 200.0, "count": 3.0}))
	var nav = NavStub.new()
	nav.name = "NavigationSystem"
	ship.add_child(nav)
	var enemy = Agent.new()
	add_child_autofree(enemy)
	var controller = PlayerControllerScript.new()
	var recorder = autofree(CommandRecorder.new())
	controller.agent_body = ship
	controller.agent_script = recorder
	controller._selected_target = enemy

	controller._on_Player_Approach_Pressed()
	assert_eq(recorder.last, "approach", "Safe lance: approach")
	lance.armed = true
	controller._on_Player_Approach_Pressed()
	assert_eq(recorder.last, "charge", "Armed: the button charges")

	nav._current_command = {"target_node": enemy}
	nav.type = Nav.CommandType.CHARGE
	lance.armed = false
	controller._sync_charge_command()
	assert_eq(recorder.last, "approach", "Made safe while charging: back to approaching")
	nav.type = Nav.CommandType.APPROACH
	lance.armed = true
	controller._sync_charge_command()
	assert_eq(recorder.last, "charge", "Armed while approaching: charging")
	enemy.is_wreck = true
	assert_true(controller.is_charge_ready(enemy), "A derelict is charged at too (to harpoon it)")
	var station := StaticBody.new()
	add_child_autofree(station)
	assert_false(controller.is_charge_ready(station), "A station is approached")
	lance.nails = 0
	assert_false(controller.is_charge_ready(enemy), "No lances left: no charging")

	enemy.is_wreck = false
	nav.type = Nav.CommandType.CHARGE
	recorder.last = "charge"
	nav._current_command = {"target_node": enemy}
	controller._sync_charge_command()
	assert_eq(recorder.last, "idle", "The last lance thrown: the charge is over, it flies on")
	controller.free()
	recorder.free()


func test_the_safety_keeps_weapons_and_charges_off_ships_that_are_not_hostile():
	var Agent = load("res://src/core/agents/agent.gd")
	var ShipLaws = load("res://src/core/systems/ship_laws.gd")
	var Tools = load("res://src/core/agents/components/tool_controller.gd")
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	ship.power = 100.0
	var tools = Tools.new()
	ship.add_child(tools)
	var laser = UtilityToolTemplate.new()
	laser.tool_type = "laser"
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	tools.set_tools([laser, harpoon])
	var lance = load("res://src/core/agents/components/lance_controller.gd").new()
	ship.add_child(lance)
	lance.setup(ship, "lance", ShipLaws.lance_stats({"nail_mass": 200.0, "count": 3.0}))
	lance.armed = true
	var nav = NavStub.new()
	nav.name = "NavigationSystem"
	ship.add_child(nav)
	var ward = Agent.new()  # A ship the player escorts: not hostile
	add_child_autofree(ward)
	ward.global_transform.origin = Vector3(0, 0, -300)
	var controller = PlayerControllerScript.new()
	var recorder = autofree(CommandRecorder.new())
	controller.agent_body = ship
	controller.agent_script = recorder
	controller._tool_controller = tools
	controller._selected_target = ward
	assert_true(GameState.weapons_safe, "On in a new game")

	controller._on_tool_button_pressed(0)
	assert_false(tools.is_active(0), "The laser refuses a ship that is not hostile")
	controller.toggle_tool_for_selected()
	assert_false(tools.is_active(0), "Space too")
	assert_false(controller.is_charge_ready(ward), "No charge at it")
	nav._current_command = {"target_node": ward}
	nav.type = Nav.CommandType.APPROACH
	recorder.last = "approach"
	controller._sync_charge_command()
	assert_eq(recorder.last, "approach", "Arming the lance while closing on an escorted ship does not turn it into a charge")
	ward.is_wreck = true
	assert_false(controller.is_charge_ready(ward), "Safety on, the lance is for asteroids and hostiles only: not a wreck either")
	ward.is_wreck = false

	var enemy = Agent.new()
	add_child_autofree(enemy)
	enemy.global_transform.origin = Vector3(0, 0, -300)
	enemy._grudges[ship.get_instance_id()] = true  # It shot the player: hostile
	controller._selected_target = enemy
	lance.armed = true  # Selecting the ward made it safe (the safety)
	assert_true(controller.is_charge_ready(enemy), "A hostile ship is charged")
	controller._on_tool_button_pressed(0)
	assert_true(tools.is_active(0), "and fired on")
	tools.deactivate(0)

	controller._on_safety_button_pressed()
	assert_false(GameState.weapons_safe, "SAFETY off")
	controller._selected_target = ward
	assert_true(controller.is_charge_ready(ward), "Off: any ship")
	controller._on_tool_button_pressed(0)
	assert_true(tools.is_active(0))
	controller.free()


func test_the_safety_keeps_the_lance_from_arming_at_anything_but_an_asteroid_or_a_hostile():
	var Agent = load("res://src/core/agents/agent.gd")
	var ShipLaws = load("res://src/core/systems/ship_laws.gd")
	var Nav = load("res://src/core/agents/components/navigation_system.gd")
	var ship = Agent.new()
	ship.agent_type = "player"
	add_child_autofree(ship)
	var lance = load("res://src/core/agents/components/lance_controller.gd").new()
	ship.add_child(lance)
	lance.setup(ship, "lance", ShipLaws.lance_stats({"nail_mass": 200.0, "count": 3.0}))
	var nav = NavStub.new()
	nav.name = "NavigationSystem"
	ship.add_child(nav)
	var neutral = Agent.new()
	add_child_autofree(neutral)
	neutral.global_transform.origin = Vector3(0, 0, -60)
	var enemy = Agent.new()
	add_child_autofree(enemy)
	enemy.global_transform.origin = Vector3(0, 0, -300)
	enemy._grudges[ship.get_instance_id()] = true
	var rock = Spatial.new()
	rock.add_to_group("mineable")
	add_child_autofree(rock)
	var controller = PlayerControllerScript.new()
	controller.name = Constants.PLAYER_INPUT_HANDLER_NAME
	controller.agent_body = ship
	controller.agent_script = autofree(CommandRecorder.new())
	ship.add_child(controller)
	assert_true(GameState.weapons_safe)

	controller._selected_target = neutral
	controller._on_lance_button_pressed()
	assert_false(lance.armed, "A neutral selected: the lance will not arm")
	controller._selected_target = null
	controller._on_lance_button_pressed()
	assert_false(lance.armed, "Nothing selected: nor then")
	controller._selected_target = rock
	controller._on_lance_button_pressed()
	assert_true(lance.armed, "An asteroid: armed")
	controller._set_selected_target(enemy)
	assert_true(lance.armed, "A hostile: stays armed")
	controller._set_selected_target(neutral)
	assert_false(lance.armed, "Switched to a neutral: made safe at once")

	lance.armed = true  # Armed anyway (a standing change mid-charge): the seat will not throw
	nav._current_command = {"target_node": neutral}
	nav.type = Nav.CommandType.CHARGE
	ship.navigation_system = nav
	ship.linear_velocity = Vector3(0, 0, -200)
	assert_false(lance.firing_solution(neutral).empty(), "In range and aimed")
	lance._physics_process(0.01)
	assert_false(lance.armed, "Made safe instead of throwing")
	assert_eq(lance.nails, 3, "Nothing thrown")

	controller._on_safety_button_pressed()
	controller._selected_target = neutral
	controller._on_lance_button_pressed()
	assert_true(lance.armed, "SAFETY off: arms at any ship")
	lance.armed = false
	var moon = Spatial.new()  # A moon, a station, a beacon: nothing a lance can strike
	add_child_autofree(moon)
	controller._selected_target = moon
	watch_signals(EventBus)
	controller._on_lance_button_pressed()
	assert_false(lance.armed, "SAFETY off, a moon: not armed (as the laser and harpoon refuse it)")
	assert_signal_emitted_with_parameters(EventBus, "attack_action_feedback", [false, "The lance strikes only ships and rocks"])
	GameState.weapons_safe = true
	ship.remove_child(controller)
	controller.free()


# What each tool says it needs: a cannon or a missile rack fires at live ships only, so it never asks
# for a rock.
func test_each_tool_names_the_targets_it_takes():
	var controller = autofree(PlayerControllerScript.new())
	var needs := {"cannon": "a ship", "missile": "a ship", "laser": "a ship or crusted ore", "harpoon": "a wreck or bared ore"}
	for kind in needs:
		var tool_template = {"tool_type": kind, "tool_name": "Tool"}
		assert_eq(controller._cannot_target_message(tool_template, null), "Tool needs %s selected" % needs[kind], kind)


func test_a_lost_target_stops_the_commands_on_it():
	var Agent = load("res://src/core/agents/agent.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	var nav = NavStub.new()
	nav.name = "NavigationSystem"
	ship.add_child(nav)
	var enemy = Agent.new()
	add_child_autofree(enemy)
	var controller = PlayerControllerScript.new()
	var recorder = autofree(CommandRecorder.new())
	controller.agent_body = ship
	controller.agent_script = recorder
	controller._set_selected_target(enemy)
	nav._current_command = {"target_node": enemy}
	controller._set_selected_target(null)
	assert_eq(recorder.last, "stop", "Lost: no more following it")
	controller.free()
	recorder.free()


func test_a_missile_rack_launches_once_per_press():
	var Tools = load("res://src/core/agents/components/tool_controller.gd")
	var Agent = load("res://src/core/agents/agent.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	var tools = Tools.new()
	ship.add_child(tools)
	var missile = UtilityToolTemplate.new()
	missile.tool_type = "missile"
	var laser = UtilityToolTemplate.new()
	laser.tool_type = "laser"
	tools.set_tools([missile, laser])
	var controller = PlayerControllerScript.new()
	controller.agent_body = ship
	controller._tool_controller = tools
	tools._targets[0] = ship
	tools._targets[1] = ship
	controller._on_projectile_fired(0, null)
	assert_false(tools.is_active(0), "Launched one: the rack is off (missiles are few)")
	controller._on_projectile_fired(1, null)
	assert_true(tools.is_active(1), "Other tools keep at it")
	controller.free()


func test_a_wrecked_target_hands_over_to_the_nearest_hostile_it_sees():
	var Agent = load("res://src/core/agents/agent.gd")
	var ship = Agent.new()
	add_child_autofree(ship)
	var dead = Agent.new()
	var near = Agent.new()
	var far = Agent.new()
	var friend = Agent.new()
	var places = [[dead, 100.0], [near, 300.0], [far, 600.0], [friend, 200.0]]
	for entry in places:
		add_child_autofree(entry[0])
		entry[0].global_transform.origin = Vector3(entry[1], 0, 0)
	for hostile in [dead, near, far]:
		hostile._grudges[ship.get_instance_id()] = true
	var controller = PlayerControllerScript.new()
	controller.agent_body = ship
	controller._selected_target = dead

	assert_eq(controller.nearest_hostile(), dead)
	dead.is_wreck = true
	controller._on_agent_disabled(dead)
	assert_eq(controller._selected_target, near, "The nearest live hostile, not the nearer friend")
	controller._on_agent_disabled(far)
	assert_eq(controller._selected_target, near, "Another ship's end changes nothing")
	near.is_wreck = true
	far.is_wreck = true
	controller._on_agent_disabled(near)
	assert_eq(controller._selected_target, near, "None left: the wreck stays selected")
	controller.free()


func test_wrecked_player_cannot_dock_or_undock():
	var station := StaticBody.new()
	station.add_to_group("dockable_station")
	var st_script := GDScript.new()
	st_script.source_code = "extends StaticBody\nvar location_id := \"station_test\"\nvar faction := \"verdant\"\nfunc get_obstacle_radius() -> float: return 50.0\n"
	st_script.reload()
	station.set_script(st_script)
	add_child_autofree(station)
	var player = load("res://src/core/agents/agent.gd").new()
	player.agent_type = "player"
	add_child_autofree(player)
	var controller = PlayerControllerScript.new()
	player.add_child(controller)
	controller.agent_body = player
	controller.agent_script = player
	controller._selected_target = station
	watch_signals(EventBus)
	player.become_wreck()
	controller.request_dock(station)
	controller._handle_interact_input()
	assert_false(player.is_docked, "Wrecked player cannot dock via controller")
	assert_eq(get_signal_emit_count(EventBus, "player_docked"), 0, "No player_docked emitted when wrecked")
	player.dock_at(station)
	assert_false(player.is_docked, "Agent.dock_at ignores wrecked ship")
