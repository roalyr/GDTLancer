# Tests for CombatAssessment: duel/team advantage, desire clamping, difficulty labels, side_of,
# and fire_on range/distraction accounting.

extends GutTest

const CombatAssessment = preload("res://src/core/systems/combat_assessment.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")


class FakeTools extends Node:
	var max_range: float = 0.0

	func get_tool_count() -> int:
		return 1 if max_range > 0.0 else 0

	func get_tool(_index: int):
		return self

	func get_max_range() -> float:
		return max_range


class FakeAI extends Node:
	var focus = null
	var role: String = ""

	func get_focus():
		return focus

	func player_role() -> String:
		return role


class FakeShip extends Spatial:
	var hull: float = 100.0
	var dps: float = 10.0
	var faction: String = ""
	var is_wreck: bool = false
	var is_docked: bool = false
	var player_flag: bool = false

	func get_damage_per_second() -> float:
		return dps

	func is_player() -> bool:
		return player_flag


func after_each():
	StepCache.set_active(false)


func _ship(p_faction: String, p_hull: float, p_dps: float, pos: Vector3, p_player: bool = false) -> FakeShip:
	var body := FakeShip.new()
	body.faction = p_faction
	body.hull = p_hull
	body.dps = p_dps
	body.player_flag = p_player
	body.translation = pos
	body.add_to_group("agent_body")
	add_child_autofree(body)
	return body


func test_compute_advantage_and_desire_edge_cases():
	assert_eq(CombatAssessment.compute_advantage(100.0, 0.0, 100.0, 10.0), 0.0)
	assert_eq(CombatAssessment.compute_advantage(100.0, 10.0, 100.0, 0.0), 100.0)
	assert_almost_eq(CombatAssessment.compute_advantage(100.0, 10.0, 100.0, 10.0), 1.0, 0.001)
	assert_almost_eq(
		CombatAssessment.compute_desire(100.0, 10.0, 100.0, 10.0, 1.0),
		1.0 * Constants.AI_GAIN_FACTOR_MIN,
		0.001,
		"Tiny gain clamps to AI_GAIN_FACTOR_MIN"
	)
	assert_almost_eq(
		CombatAssessment.compute_desire(100.0, 10.0, 100.0, 10.0, 1e9),
		1.0 * Constants.AI_GAIN_FACTOR_MAX,
		0.001,
		"Huge gain clamps to AI_GAIN_FACTOR_MAX"
	)


func test_difficulty_label_thresholds():
	assert_eq(CombatAssessment.difficulty_label(Constants.DIFFICULTY_EASY_ADVANTAGE), "EASY")
	assert_eq(CombatAssessment.difficulty_label(Constants.DIFFICULTY_EVEN_ADVANTAGE), "EVEN")
	assert_eq(CombatAssessment.difficulty_label(Constants.DIFFICULTY_HARD_ADVANTAGE), "HARD")
	assert_eq(CombatAssessment.difficulty_label(Constants.DIFFICULTY_HARD_ADVANTAGE - 0.01), "DEADLY")


func test_side_of_sums_nearby_same_faction_and_excludes_wrecks_docked_and_far():
	var lead := _ship("verdant", 100.0, 10.0, Vector3.ZERO)
	_ship("verdant", 50.0, 5.0, Vector3(500, 0, 0))
	var wreck := _ship("verdant", 50.0, 5.0, Vector3(200, 0, 0))
	wreck.is_wreck = true
	var docked := _ship("verdant", 50.0, 5.0, Vector3(300, 0, 0))
	docked.is_docked = true
	_ship("violet", 50.0, 5.0, Vector3(100, 0, 0))
	_ship("verdant", 50.0, 5.0, Vector3(Constants.AI_TEAM_RADIUS + 500.0, 0, 0))

	var side: Dictionary = CombatAssessment.side_of(lead)
	assert_eq(side.ships, 2)
	assert_almost_eq(side.hull, 150.0, 0.01)
	assert_almost_eq(side.dps, 15.0, 0.01)

	var player := _ship("player", 100.0, 10.0, Vector3(0, 0, -50000), true)
	var escort := _ship("freeport", 80.0, 8.0, Vector3(0, 0, -50200))
	var ai := FakeAI.new()
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	ai.role = "escort"
	escort.add_child(ai)
	var player_side: Dictionary = CombatAssessment.side_of(player)
	assert_eq(player_side.ships, 2, "Player side includes nearby NPC escort")
	assert_almost_eq(player_side.hull, 180.0, 0.01)


func test_assess_returns_duel_and_team_metrics():
	var own := _ship("verdant", 100.0, 10.0, Vector3.ZERO)
	var target := _ship("raiders", 100.0, 10.0, Vector3(0, 0, -500))
	_ship("raiders", 100.0, 10.0, Vector3(0, 0, -700))

	var result: Dictionary = CombatAssessment.assess(own, target)
	assert_almost_eq(result.duel, 1.0, 0.001)
	assert_almost_eq(result.team, 0.25, 0.001)
	assert_eq(result.duel_label, CombatAssessment.difficulty_label(result.duel))
	assert_eq(result.team_label, CombatAssessment.difficulty_label(result.team))
	assert_eq(result.own_side.ships, 1)
	assert_eq(result.target_side.ships, 2)


func test_fire_on_counts_in_range_allies_and_discounts_distracted_ships():
	var charger := _ship("verdant", 100.0, 10.0, Vector3(0, 0, 1000))
	var target := _ship("raiders", 100.0, 10.0, Vector3.ZERO)
	var third := _ship("violet", 100.0, 10.0, Vector3(500, 0, 0))

	var focused := _ship("raiders", 100.0, 10.0, Vector3(400, 0, 0))
	var focused_tools := FakeTools.new()
	focused_tools.name = "ToolController"
	focused_tools.max_range = 600.0
	focused.add_child(focused_tools)

	var out_of_range := _ship("raiders", 100.0, 10.0, Vector3(800, 0, 0))
	var oor_tools := FakeTools.new()
	oor_tools.name = "ToolController"
	oor_tools.max_range = 500.0
	out_of_range.add_child(oor_tools)

	var distracted := _ship("raiders", 100.0, 10.0, Vector3(-300, 0, 0))
	var dist_tools := FakeTools.new()
	dist_tools.name = "ToolController"
	dist_tools.max_range = 600.0
	distracted.add_child(dist_tools)
	var dist_ai := FakeAI.new()
	dist_ai.name = Constants.AI_CONTROLLER_NODE_NAME
	dist_ai.focus = third
	distracted.add_child(dist_ai)

	var fire: Dictionary = CombatAssessment.fire_on(charger, target)
	assert_eq(fire.distracted, 1)
	assert_almost_eq(fire.dps, 20.0 + 10.0 * Constants.AI_CHARGE_DISTRACTED_SHARE, 0.01)


func test_agent_capability_caches_and_claimed_targets_invalidate_properly():
	var StepCache = preload("res://src/core/utils/step_cache.gd")
	var ToolController = preload("res://src/core/agents/components/tool_controller.gd")
	var Agent = preload("res://src/core/agents/agent.gd")
	var ship = Agent.new()
	ship.faction = "verdant"
	ship.cargo_capacity = 20
	ship.fit_stats = {"sensor_strength": 1.2, "mass": 1000.0}
	var tools = ToolController.new()
	tools.name = "ToolController"
	ship.add_child(tools)
	add_child_autofree(ship)
	var scanner := UtilityToolTemplate.new()
	scanner.template_id = "test_scanner"
	scanner.tool_type = "scanner"
	scanner.cycle_time = 2.0
	var laser := UtilityToolTemplate.new()
	laser.template_id = "test_laser"
	laser.tool_type = "laser"
	laser.damage = 20.0
	laser.cycle_time = 2.0
	tools.set_tools([scanner, laser])
	StepCache.set_active(true)
	assert_almost_eq(ship.get_sensor_strength(), 1.2, 0.001)
	assert_true(tools.activate(0, ship).success)
	assert_true(tools.is_scanner_active(), "Scanner counter increments")
	assert_almost_eq(ship.get_sensor_strength(), 1.2 * Constants.SCANNER_SENSOR_MULT, 0.001)
	tools.deactivate(0, "test")
	assert_false(tools.is_scanner_active(), "Scanner counter decrements")
	assert_almost_eq(ship.get_sensor_strength(), 1.2, 0.001)
	var saved_commodities: Dictionary = TemplateDatabase.assets_commodities.duplicate()
	var ore := CommodityTemplate.new()
	ore.template_id = Constants.MINING_DEPOSIT
	ore.base_value = 90
	TemplateDatabase.assets_commodities[Constants.MINING_DEPOSIT] = ore
	var base_salvage: int = ship.get_salvage_value()
	ship.add_cargo(Constants.MINING_DEPOSIT, 5)
	assert_gt(ship.get_salvage_value(), base_salvage, "Cargo invalidates cached salvage value")
	ship.remove_cargo(Constants.MINING_DEPOSIT, 5)
	assert_eq(ship.get_salvage_value(), base_salvage, "Removing cargo restores salvage value")
	TemplateDatabase.assets_commodities = saved_commodities
	var wreck = _ship("raiders", 100.0, 0.0, Vector3(0, 0, 50))
	tools._targets[1] = wreck
	var claimed: Dictionary = ToolController.claimed_targets(get_tree())
	assert_eq(claimed.get(wreck.get_instance_id()), ship.get_instance_id(), "Claimed target maps to holder")
	tools._targets.erase(1)
	StepCache.set_active(false)


func test_partnership_symmetry_and_fire_on_includes_player_wingman():
	var Partnership = load("res://src/core/systems/partnership.gd")
	var player := _ship("player", 100.0, 10.0, Vector3.ZERO, true)
	var wing := _ship("freeport", 80.0, 15.0, Vector3(200, 0, 0))
	var wing_ai := FakeAI.new()
	wing_ai.name = Constants.AI_CONTROLLER_NODE_NAME
	wing_ai.role = "wing"
	wing.add_child(wing_ai)
	var wing_tools := FakeTools.new()
	wing_tools.name = "ToolController"
	wing_tools.max_range = 1000.0
	wing.add_child(wing_tools)
	var enemy := _ship("raiders", 100.0, 12.0, Vector3(500, 0, 0))
	assert_true(Partnership.are_same_side(player, wing))
	assert_true(Partnership.are_same_side(wing, player))
	assert_false(Partnership.are_same_side(player, enemy))
	var fire: Dictionary = CombatAssessment.fire_on(enemy, player)
	assert_almost_eq(float(fire.dps), 25.0, 0.01, "fire_on includes player's wingman DPS")
