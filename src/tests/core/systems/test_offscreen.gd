# Tests for Offscreen: far ships leave the physics and are resolved by rule, near ones fly again;
# docked ships are out of the physics.

extends GutTest

const Offscreen = preload("res://src/core/systems/offscreen.gd")
const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")


class Ship extends "res://src/core/agents/agent.gd":
	func get_top_speed() -> float:
		return 100.0
	func get_damage_per_second() -> float:
		return 20.0


class StubAI extends Node:
	var _havens: Dictionary = {}
	var _home_position: Vector3 = Vector3.ZERO
	var _home_point: Vector3 = Vector3.ZERO
	var retreat: bool = false
	func is_leaving() -> bool:
		return false
	func _due_home() -> bool:
		return false
	func hold_worth_hauling() -> bool:
		return false
	func _should_retreat() -> bool:
		return retreat
	func can_mine() -> bool:
		return false


class TraderAI extends StubAI:
	var market = null
	func is_trader() -> bool:
		return true
	func has_trade_to_make() -> bool:
		return true
	func _pick_market():
		return market


var offscreen: Node = null


func before_each():
	GameState.reset_state()
	offscreen = Offscreen.new()
	offscreen.enabled = false  # Driven by hand
	add_child_autofree(offscreen)


func after_each():
	GlobalRefs.player_agent_body = null
	Settings.reset_to_defaults()
	GameState.reset_state()


func _ship(faction: String, at: Vector3, agent_type: String = "npc") -> RigidBody:
	var body = Ship.new()
	body.agent_type = agent_type
	body.faction = faction
	body.hull = 100.0
	body.hull_max = 100.0
	body.cargo_capacity = 10
	body.translation = at
	var ai := StubAI.new()
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	body.add_child(ai)
	add_child_autofree(body)
	return body


func test_far_ships_leave_the_physics_and_near_ones_fly_again_at_their_speed():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var far = _ship("verdant", Vector3(Constants.OFFSCREEN_RADIUS + 1000.0, 0, 0))
	var near = _ship("verdant", Vector3(1000, 0, 0))
	far.linear_velocity = Vector3(0, 0, 40)
	offscreen.check()
	assert_true(offscreen.is_offscreen(far))
	assert_false(offscreen.is_offscreen(near))
	assert_eq(far.mode, RigidBody.MODE_STATIC)
	assert_false(far.get_node(Constants.AI_CONTROLLER_NODE_NAME).is_physics_processing(), "Its AI rests")
	assert_false(far.visible, "Not drawn: zoomed in on, it would show frozen")
	assert_true(near.visible)
	assert_eq(offscreen.count(), 1)
	far.translation = Vector3(Constants.OFFSCREEN_FULL_RADIUS - 100.0, 0, 0)
	offscreen.check()
	assert_false(offscreen.is_offscreen(far))
	assert_eq(far.mode, RigidBody.MODE_RIGID)
	assert_eq(far.linear_velocity, Vector3(0, 0, 40), "At the speed it had")
	assert_true(far.visible, "Drawn again")


func test_an_off_screen_ship_closes_on_an_enemy_it_detects_and_damages_it_by_rule():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var hunter = _ship("verdant", Vector3(50000, 0, 0))
	var prey = _ship("raiders", Vector3(50000, 0, 1400))  # Within a bare hull's 1500 m signature
	offscreen.check()
	assert_true(offscreen.is_offscreen(hunter))
	offscreen.resolve(1.0)
	assert_almost_eq(prey.hull, 100.0 - 20.0 * Constants.OFFSCREEN_HIT_SHARE, 0.01, "Within engage range: it deals its damage share")


func test_an_off_screen_ship_moves_toward_its_patrol_and_faces_its_way():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(50000, 0, 0))
	ship.get_node(Constants.AI_CONTROLLER_NODE_NAME)._home_position = Vector3(60000, 0, 0)
	offscreen.check()
	var entry: Dictionary = offscreen._entries[ship.get_instance_id()]
	offscreen._move(ship, entry, Vector3(60000, 0, 0), 1.0, 0.0)
	assert_almost_eq(ship.global_transform.origin.x, 50000.0 + 100.0 * Constants.OFFSCREEN_SPEED_SHARE, 0.01, "At its share of top speed")
	assert_almost_eq(entry.velocity.normalized().x, 1.0, 0.001)
	assert_almost_eq((-ship.global_transform.basis.z).x, 1.0, 0.001, "Nose along its way")


func test_docked_ships_are_out_of_the_physics_and_back_in_on_undocking():
	var ship = _ship("verdant", Vector3.ZERO)
	ship.dock_at(null)
	assert_eq(ship.mode, RigidBody.MODE_STATIC)
	ship.undock()
	assert_eq(ship.mode, RigidBody.MODE_RIGID)


func test_a_ship_that_docked_off_screen_stays_hidden_when_restored():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(50000, 0, 0))
	offscreen.check()
	ship.dock_at(null)
	offscreen.restore(ship)
	assert_false(ship.visible, "Inside its station")


class Solid extends Spatial:
	var radius: float = 0.0
	func get_obstacle_radius() -> float:
		return radius


func _solid(at: Vector3, radius: float) -> Spatial:
	var solid := Solid.new()
	solid.radius = radius
	solid.translation = at
	solid.add_to_group("obstacle")
	add_child_autofree(solid)
	NavigationSystem.forget_obstacles(get_tree())  # Gathered once a step: not this one's yet
	return solid


func test_an_off_screen_ship_goes_round_a_planet_in_its_way_never_through_it():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(50000, 0, 0))
	var planet = _solid(Vector3(55000, 0, 0), 2000.0)
	offscreen.check()
	var entry: Dictionary = offscreen._entries[ship.get_instance_id()]
	var goal := Vector3(60000, 0, 0)
	var closest: float = INF
	for _step in range(400):
		offscreen._move(ship, entry, goal, 1.0, 0.0)
		closest = min(closest, ship.global_transform.origin.distance_to(planet.translation))
	assert_gt(closest, 2000.0, "Never inside the planet (closest %.0f m from its centre)" % closest)
	assert_lt(ship.global_transform.origin.distance_to(goal), 10.0, "And there in the end")


func test_an_off_screen_ship_reaches_a_dock_point_inside_its_stations_radius():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(50000, 0, 0))
	_solid(Vector3(51000, 0, 0), 110.0)
	offscreen.check()
	var entry: Dictionary = offscreen._entries[ship.get_instance_id()]
	var dock := Vector3(51000, 70, 0)
	for _step in range(40):
		offscreen._move(ship, entry, dock, 1.0, 0.0)
	assert_lt(ship.global_transform.origin.distance_to(dock), 10.0, "The station round its own dock point is let be")


func test_an_off_screen_trader_flies_its_trade_not_its_patrol_nor_its_nearest_haven():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(50000, 0, 0))
	ship.cargo_capacity = 0  # A full hold: by the home rule it would make for the nearest refuge
	var stub = ship.get_node(Constants.AI_CONTROLLER_NODE_NAME)
	ship.remove_child(stub)
	stub.free()
	var ai := TraderAI.new()
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	ai._havens = {"stations": []}
	ship.add_child(ai)
	var market = load("res://src/scenes/game_world/station/dockable_station.gd").new()
	add_child_autofree(market)
	market.global_transform.origin = Vector3(60000, 0, 0)
	market.undock_offset = Vector3.ZERO
	ai.market = market
	offscreen.check()
	offscreen.resolve(1.0)
	assert_almost_eq(ship.global_transform.origin.x, 50000.0 + 100.0 * Constants.OFFSCREEN_SPEED_SHARE, 0.01, "Toward the station its AI would sell at (_pick_market)")


func test_off_screen_ships_are_worked_out_a_few_a_step_each_once_a_tick():
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ships: Array = []
	for i in range(12):
		ships.append(_ship("verdant", Vector3(50000, 0, i * 3000.0)))
	offscreen.check()
	var moved_at: Dictionary = {}  # Ship -> the step it first moved
	var step: float = 1.0 / 30.0
	var steps: int = int(round(Constants.OFFSCREEN_TICK / step))
	for n in range(steps):
		var before: Array = []
		for ship in ships:
			before.append(ship.translation)
		offscreen._resolve_due(step)
		for i in range(ships.size()):
			if ships[i].translation != before[i] and not moved_at.has(i):
				moved_at[i] = n
	assert_eq(moved_at.size(), ships.size(), "Every ship within a tick")
	var steps_used: Dictionary = {}
	for n in moved_at.values():
		steps_used[n] = true
	assert_gt(steps_used.size(), 3, "Spread over the tick, not all in one step")


func test_dock_and_wreck_keep_physics_disabled_across_restore_and_release_effect_slots():
	var camera := Camera.new()
	add_child_autofree(camera)
	camera.current = true
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(Constants.OFFSCREEN_RADIUS + 1000.0, 0, 0))
	var tools: Node = load("res://src/core/agents/components/tool_controller.gd").new()
	tools.name = "ToolController"
	ship.add_child(tools)
	var smoulder: Spatial = load("res://scenes/prefabs/effects/hull_smoulder.tscn").instance()
	ship.add_child(smoulder)
	var trail: Spatial = load("res://scenes/prefabs/effects/damage_trail.tscn").instance()
	ship.add_child(trail)
	smoulder._process(0.1)
	trail._process(0.1)
	assert_true(smoulder.is_shown(), "Visible smoulder claims a slot")
	assert_true(trail.is_shown(), "Visible damage trail claims a slot")

	offscreen.check()
	assert_true(offscreen.is_offscreen(ship))
	ship.dock_at(null)
	assert_false(ship.is_physics_processing())
	assert_false(tools.is_physics_processing())
	smoulder._process(0.01)
	trail._process(0.01)
	assert_false(smoulder.is_shown(), "Hidden smoulder releases its slot")
	assert_false(trail.is_shown(), "Hidden damage trail releases its slot")
	assert_false(smoulder._sparks.emitting)
	assert_false(smoulder._embers.emitting)
	assert_false(trail._embers.emitting)

	offscreen.restore(ship)
	assert_true(ship.get("is_docked"))
	assert_false(ship.visible)
	assert_false(ship.is_physics_processing(), "Restore keeps docked body physics off")
	assert_false(tools.is_physics_processing(), "Restore keeps docked ToolController off")
	assert_true(ship.get_node(Constants.AI_CONTROLLER_NODE_NAME).is_physics_processing(), "Docked ship keeps AI running to undock")

	ship.undock()
	assert_true(ship.visible)
	assert_true(ship.is_physics_processing())
	assert_true(tools.is_physics_processing())

	ship.become_wreck()
	assert_false(ship.is_physics_processing())
	assert_false(tools.is_physics_processing())


func test_an_off_screen_ship_steers_round_a_star_hazard_without_entering_it():
	var player = _ship("player", Vector3(100000, 0, 0), "player")
	GlobalRefs.player_agent_body = player
	var Hazard = load("res://src/scenes/game_world/sector_layout/hazard.gd")
	var star = Hazard.new()
	star.set_physics_process(false)
	star.core = 10000.0
	star.radius = 25000.0
	star.transform.origin = Vector3.ZERO
	add_child_autofree(star)
	var start := Vector3(15000, 18000, 15000)
	var goal := Vector3(20000, 0, -36000)
	var ship = _ship("syndicate", start)
	offscreen.check()
	assert_true(offscreen.is_offscreen(ship))
	var entry: Dictionary = offscreen._entries[ship.get_instance_id()]
	var min_dist: float = INF
	for _step in range(1200):
		offscreen._move(ship, entry, goal, 1.0, 0.0)
		var d: float = ship.global_transform.origin.distance_to(Vector3.ZERO)
		min_dist = min(min_dist, d)
		if ship.global_transform.origin.distance_to(goal) < 50.0:
			break
	assert_gt(min_dist, star.radius - 0.1, "Never enters the star's radiation radius")
	assert_lt(ship.global_transform.origin.distance_to(goal), 50.0, "Reaches the station cleanly around the star")


func test_an_off_screen_ship_clears_three_overlapping_hazards_of_differing_radii():
	var player = _ship("player", Vector3(120000, 0, 0), "player")
	GlobalRefs.player_agent_body = player
	var Hazard = load("res://src/scenes/game_world/sector_layout/hazard.gd")
	var specs := [
		[Vector3(-10000, 0, 0), 20000.0],
		[Vector3(8000, 0, 0), 12000.0],
		[Vector3(0, 5000, -3000), 8000.0],
	]
	var hazards: Array = []
	for spec in specs:
		var h = Hazard.new()
		h.set_physics_process(false)
		h.core = 1000.0
		h.radius = spec[1]
		h.transform.origin = spec[0]
		add_child_autofree(h)
		hazards.append(h)
	var start := Vector3(0, 0, 30000)
	var goal := Vector3(0, 0, -30000)
	var ship = _ship("syndicate", start)
	offscreen.check()
	var entry: Dictionary = offscreen._entries[ship.get_instance_id()]
	for _step in range(1600):
		offscreen._move(ship, entry, goal, 1.0, 0.0)
		for h in hazards:
			assert_gt(ship.global_transform.origin.distance_to(h.global_transform.origin), h.radius - 0.1, "Stays outside overlapping hazard")
		if ship.global_transform.origin.distance_to(goal) < 50.0:
			break
	assert_lt(ship.global_transform.origin.distance_to(goal), 50.0, "Reaches goal around 3 overlapping hazards")


func test_restore_keeps_hit_surface_disabled_when_far_or_hit_effects_off():
	var CollisionHull = preload("res://src/core/agents/components/collision_hull.gd")
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var ship = _ship("verdant", Vector3(Constants.OFFSCREEN_RADIUS + 1000.0, 0, 0))
	var surface := StaticBody.new()
	surface.name = CollisionHull.HIT_SURFACE_NAME
	surface.collision_layer = Constants.HIT_SURFACE_LAYER
	var shape := CollisionShape.new()
	shape.shape = BoxShape.new()
	surface.add_child(shape)
	ship.add_child(surface)
	ship.set_meta(CollisionHull.HIT_SURFACE_NAME, surface)
	ship._view_band = Constants.VIEW_FAR
	Settings.set_option("hit_effects", "all")
	offscreen.abstract(ship)
	assert_eq(surface.collision_layer, 0, "Disabled while offscreen")
	offscreen.restore(ship)
	assert_eq(surface.collision_layer, 0, "Stays disabled when restored at VIEW_FAR")
	assert_true(shape.disabled)
	ship._view_band = Constants.VIEW_CLOSE
	Settings.set_option("hit_effects", "off")
	offscreen.abstract(ship)
	offscreen.restore(ship)
	assert_eq(surface.collision_layer, 0, "Stays disabled when hit_effects is off")
	Settings.set_option("hit_effects", "player")
	offscreen.abstract(ship)
	offscreen.restore(ship)
	assert_eq(surface.collision_layer, 0, "Stays disabled for NPC when hit_effects is player")
	Settings.set_option("hit_effects", "all")
	offscreen.abstract(ship)
	offscreen.restore(ship)
	assert_eq(surface.collision_layer, Constants.HIT_SURFACE_LAYER, "Enabled when close and hit_effects is all")
	assert_false(shape.disabled)
