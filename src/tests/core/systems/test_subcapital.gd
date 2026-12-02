extends "res://addons/gut/test.gd"

const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const Genome = preload("res://src/core/evolution/genome.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const ShipControllerAI = preload("res://src/modules/piloting/ship_controller_ai.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")


class FakeShip extends RigidBody:
	var faction: String = ""
	var is_wreck: bool = false
	var ship_template = null
	var dps: float = 0.0

	func get_damage_per_second() -> float:
		return dps


class FakeAI extends Node:
	var trader_flag: bool = false
	var prospector_flag: bool = false

	func is_trader() -> bool:
		return trader_flag

	func is_prospector() -> bool:
		return prospector_flag


func test_subcapital_laws_and_unranked_pilot():
	assert_eq(ShipLaws.weight_class(4.0), "superheavy")
	assert_eq(ShipLaws.weight_class(12.0), "subcapital")
	assert_eq(ShipLaws.weight_class(24.0), "subcapital")
	assert_eq(ShipLaws.slot_size_for(12.0), "large")
	assert_true(PilotLevel.is_unranked_weight("subcapital"))
	assert_false(PilotLevel.is_unranked_weight("superheavy"))
	assert_eq(PilotLevel.judgement_for(-1), 1.0)
	assert_eq(PilotLevel.name_of(-1), "")


func test_faction_roster_excludes_subcapitals_from_ranked_mix():
	var spec := {
		"pilot_shares": {"ace": 1.0},
		"archetype_shares": {"fighter_light": 1.0, "fighter_superheavy": 1.0, "fighter_subcapital": 10.0},
	}
	var mix: Dictionary = FactionRoster.mix(spec)
	assert_false(mix.has("fighter_subcapital"), "Sub-capitals should never roll in ranked haven slots")
	assert_eq(FactionRoster.subcapital_archetypes({"outlaw": true, "archetype_shares": {"fighter_light": 1.0}}), [])


func test_genome_mutate_caps_raider_and_scavenger_below_subcapital():
	var raider_seed: Dictionary = Genome.seed_genome({
		"type": 4, "size": 6.0, "tools": [["cannon", 3], "harpoon"], "modules": [["plating", 3]],
		"behavior": Genome.default_behavior(),
	})
	for _i in range(25):
		var mutant: Dictionary = Genome.mutate(raider_seed, false)
		assert_ne(ShipLaws.weight_class(float(mutant.ship["size"])), Constants.SUBCAPITAL_WEIGHT_CLASS, "Raiders never mutate into subcapital")

	var scav_seed: Dictionary = Genome.seed_genome({
		"type": 4, "size": 6.0, "tools": ["harpoon", "harpoon"], "modules": [["plating", 3]],
		"behavior": Genome.default_behavior(),
	})
	for _i in range(25):
		var mutant: Dictionary = Genome.mutate(scav_seed, false)
		assert_ne(ShipLaws.weight_class(float(mutant.ship["size"])), Constants.SUBCAPITAL_WEIGHT_CLASS, "Scavengers never mutate into subcapital")


func _make_ship(p_faction: String, mass: float, p_dps: float, p_trader: bool, p_prospector: bool, pos: Vector3) -> FakeShip:
	var ship := FakeShip.new()
	ship.faction = p_faction
	ship.dps = p_dps
	ship.translation = pos
	var tpl := ShipTemplate.new()
	tpl.mass = mass
	ship.ship_template = tpl
	var ai := FakeAI.new()
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	ai.trader_flag = p_trader
	ai.prospector_flag = p_prospector
	ship.add_child(ai)
	ship.add_to_group("agent_body")
	if mass >= 7.0 * Constants.LAW_SHIP_REF_MASS:
		ship.add_to_group("subcapital")
	add_child_autofree(ship)
	return ship


func test_role_matched_wing_formation_around_subcapitals():
	var sub_mass: float = 14.0 * Constants.LAW_SHIP_REF_MASS
	var light_mass: float = 0.6 * Constants.LAW_SHIP_REF_MASS

	var v_combat_sub := _make_ship("verdant", sub_mass, 50.0, false, false, Vector3(100, 0, 0))
	var v_trader_sub := _make_ship("verdant", sub_mass, 10.0, true, false, Vector3(200, 0, 0))
	var v_miner_sub := _make_ship("verdant", sub_mass, 10.0, false, true, Vector3(300, 0, 0))
	var x_combat_sub := _make_ship("violet", sub_mass, 50.0, false, false, Vector3(10, 0, 0))

	var follower := _make_ship("verdant", light_mass, 10.0, false, false, Vector3.ZERO)
	var ctrl := ShipControllerAI.new()
	ctrl.agent_script = follower
	ctrl._teamwork = 1.0
	add_child_autofree(ctrl)

	assert_eq(ctrl.find_subcapital_leader(), v_combat_sub, "Combat follower joins same-faction combat sub-capital")
	assert_ne(ctrl.find_subcapital_leader(), x_combat_sub, "Ignores closer enemy sub-capital")

	follower.get_node(Constants.AI_CONTROLLER_NODE_NAME).trader_flag = true
	assert_eq(ctrl.find_subcapital_leader(), v_trader_sub, "Trader follower joins same-faction trader sub-capital")

	follower.get_node(Constants.AI_CONTROLLER_NODE_NAME).trader_flag = false
	follower.get_node(Constants.AI_CONTROLLER_NODE_NAME).prospector_flag = true
	assert_eq(ctrl.find_subcapital_leader(), v_miner_sub, "Miner follower joins same-faction prospector sub-capital")

	ctrl._ward = v_trader_sub
	assert_eq(ctrl.find_subcapital_leader(), null, "Escorts with a ward do not switch to a sub-capital wing")
