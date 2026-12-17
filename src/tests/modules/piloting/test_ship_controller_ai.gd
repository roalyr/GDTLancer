# Tests for ShipControllerAI: detection-limited target choice among enemies, the predator rule
# (engage, keep fighting or break off from expected gain against expected risk), grudges,
# salvaging wrecks and leaving with a full hold. The test hostile is Violet, at war with Verdant.

extends GutTest

const PartCatalog = preload("res://src/tests/helpers/reference_parts.gd")  # Fixed reference genes, not the tunable catalogue

const CombatAssessment = preload("res://src/core/systems/combat_assessment.gd")

const AgentScript = preload("res://src/core/agents/agent.gd")
const OreChunkScript = preload("res://src/scenes/game_world/celestial/ore_chunk.gd")
const AIScript = preload("res://src/modules/piloting/ship_controller_ai.gd")
const ToolControllerScript = preload("res://src/core/agents/components/tool_controller.gd")
const LanceScript = preload("res://src/core/agents/components/lance_controller.gd")
const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const Radio = preload("res://src/core/systems/radio.gd")

var hostile: RigidBody = null
var ai: Node = null
var _saved_commodities: Dictionary = {}
var _saved_verdant_enemies: Array = []
var _saved_violet_enemies: Array = []


func before_each():
	_saved_verdant_enemies = TemplateDatabase.factions.get("verdant", {}).get("enemies", []).duplicate()
	_saved_violet_enemies = TemplateDatabase.factions.get("violet", {}).get("enemies", []).duplicate()
	if TemplateDatabase.factions.has("verdant") and not ("violet" in TemplateDatabase.factions.verdant.enemies):
		TemplateDatabase.factions.verdant.enemies.append("violet")
	if TemplateDatabase.factions.has("violet") and not ("verdant" in TemplateDatabase.factions.violet.enemies):
		TemplateDatabase.factions.violet.enemies.append("verdant")
	_saved_commodities = TemplateDatabase.assets_commodities
	var scrap = CommodityTemplate.new()
	scrap.base_value = 10
	TemplateDatabase.assets_commodities = {"test_scrap": scrap}
	hostile = _make_ship(Vector3.ZERO, "violet", 50.0)
	ai = AIScript.new()
	hostile.add_child(ai)


func after_each():
	TemplateDatabase.assets_commodities = _saved_commodities
	if TemplateDatabase.factions.has("verdant"):
		TemplateDatabase.factions.verdant.enemies = _saved_verdant_enemies
	if TemplateDatabase.factions.has("violet"):
		TemplateDatabase.factions.violet.enemies = _saved_violet_enemies


# A ship with one 6-damage-per-second laser, 1.5 km signature and 200 WP of salvage.
func _make_ship(position: Vector3, faction: String, hull: float) -> RigidBody:
	var body = AgentScript.new()
	var ship = ShipTemplate.new()
	ship.signature = 1500.0
	ship.salvage_yield = {"test_scrap": 20}
	body.ship_template = ship
	body.wallet = 1e6  # Comfortable: not desperate
	add_child_autofree(body)
	body.global_transform.origin = position
	body.faction = faction
	body.hull_max = hull
	body.hull = hull
	var laser = UtilityToolTemplate.new()
	laser.damage = 6.0
	laser.cycle_time = 1.0
	var tools = ToolControllerScript.new()
	tools.name = "ToolController"
	body.add_child(tools)
	tools.set_tools([laser])
	return body


func test_desire_weighs_advantage_by_gain():
	assert_almost_eq(AIScript.compute_desire(50, 6, 50, 6, Constants.AI_GAIN_REFERENCE), 1.0, 0.001, "An even fight for a reference prize is just worth it.")
	assert_lt(AIScript.compute_desire(50, 6, 1000, 6, Constants.AI_GAIN_REFERENCE), Constants.AI_DISENGAGE_DESIRE, "A much tougher target is not.")
	assert_gt(AIScript.compute_desire(50, 6, 25, 6, Constants.AI_GAIN_REFERENCE), 1.5, "A weaker one is.")
	assert_eq(AIScript.compute_desire(50, 0, 25, 6, 1000), 0.0, "No weapons, no fight.")
	assert_gt(AIScript.compute_desire(50, 6, 50, 6, Constants.AI_GAIN_REFERENCE * 3), AIScript.compute_desire(50, 6, 50, 6, Constants.AI_GAIN_REFERENCE), "A richer prize is worth more risk.")


func test_scan_picks_the_most_desirable_detected_target():
	var tough = _make_ship(Vector3(0, 0, -300), "raiders", 1000.0)  # Not the weak one's side: judged alone
	var weak = _make_ship(Vector3(0, 0, -1200), "verdant", 25.0)
	_make_ship(Vector3(0, 0, -100), "violet", 10.0)  # Own side: ignored
	var unseen = _make_ship(Vector3(0, 0, -5000), "verdant", 5.0)  # Beyond its signature: undetected
	assert_eq(ai.scan_for_target(), weak, "Picks the weak ship, ignores the tough one and the unseen one.")
	weak.become_wreck()
	assert_null(ai.scan_for_target(), "Nothing left worth fighting that it can see.")
	assert_false(hostile.detects(unseen))
	assert_true(hostile.detects(tough))


func test_breaks_off_when_the_fight_turns():
	var prey = _make_ship(Vector3(0, 0, -500), "verdant", 50.0)
	ai.initialize({"patrol_center": Vector3.ZERO})
	ai._target_agent = prey
	ai._current_state = AIScript.AIState.IDLE
	ai._change_state(AIScript.AIState.COMBAT)
	ai._scan_timer = 0.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Even fight: keeps fighting.")
	hostile.hull = 10.0
	hostile.power_max = 100.0
	hostile.power = 100.0
	ai._scan_timer = 0.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE, "It takes a moment to decide")
	assert_eq(ai.get_activity_label(), "HESITATING", "and the player can read that")
	assert_true(ai.has_pending_decision())
	ai._process_hesitate()
	assert_true(hostile.get_node("ToolController").is_active(0), "while still fighting")
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.FLEE, "then breaks off: the fight is no longer worth it.")


func test_shot_by_a_tougher_ship_it_runs_shot_by_a_weaker_one_it_turns():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var tough = _make_ship(Vector3(0, 0, -800), "verdant", 1000.0)
	hostile.apply_damage(1.0, tough)
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.FLEE)

	ai._change_state(AIScript.AIState.PATROL)
	hostile.hull = 50.0
	var sniper = _make_ship(Vector3(0, 0, -9000), "", 20.0)
	assert_false(hostile.detects(sniper), "Too far to be seen.")
	assert_false(hostile.is_enemy_of(sniper), "No war with this one")
	hostile.apply_damage(1.0, sniper)
	ai._tick_decision(100.0)
	assert_true(hostile.is_enemy_of(sniper), "until it opened fire.")
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Worth chasing even unseen: it knows where the shot came from.")
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Provoked: stays on the attacker without seeing it.")


func test_fleeing_it_shoots_back_at_its_pursuer():
	var tough = _make_ship(Vector3(0, 0, -300), "verdant", 1000.0)
	hostile.power_max = 100.0
	hostile.power = 100.0
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"return_fire": 1.0}})
	ai._target_agent = tough
	ai._change_state(AIScript.AIState.FLEE)
	ai._process_flee()
	assert_eq(ai.get_state(), AIScript.AIState.FLEE)
	assert_true(hostile.get_node("ToolController").is_active(0), "Running, but firing back.")


func test_charged_at_by_a_neutral_ship_it_turns_on_it():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var charger = _make_ship(Vector3(0, 0, -800), "", 20.0)
	assert_false(hostile.is_enemy_of(charger), "No war with this one")
	EventBus.emit_signal("agent_charged", hostile, charger)
	assert_true(hostile.is_enemy_of(charger), "until it charged with a lance")
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "A weaker ship charging: it turns on it, as if shot")


func test_damage_from_nothing_alive_does_not_provoke():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.apply_damage(1.0, null)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL)


func test_hostile_starts_patrolling_and_wreck_disables():
	ai.initialize({"patrol_center": Vector3.ZERO})
	assert_eq(ai.get_state(), AIScript.AIState.PATROL)
	hostile.become_wreck()
	assert_eq(ai.get_state(), AIScript.AIState.DISABLED)


# --- Signature ---

func test_signature_grows_with_engines_firing_and_leaks_and_shrinks_as_a_wreck():
	var quiet: float = hostile.get_signature()
	assert_eq(quiet, 1500.0, "At rest: the hull's base.")
	hostile._engine_loudness = 1.0
	assert_almost_eq(hostile.get_signature(), quiet + Constants.SIG_ENGINE_FULL, 0.01)
	hostile._engine_loudness = 0.0
	hostile.get_node("ToolController")._last_cycle_ms = OS.get_ticks_msec()
	assert_almost_eq(hostile.get_signature(), quiet + Constants.SIG_TOOL_FIRING, 50.0, "Just fired.")
	hostile.get_node("ToolController")._last_cycle_ms = -1000000
	hostile.become_wreck()
	assert_almost_eq(hostile.get_signature(), quiet * Constants.SIG_WRECK_FACTOR, 0.01)


func test_detection_is_signature_times_sensor_strength():
	var other = _make_ship(Vector3(0, 0, -2000), "verdant", 50.0)
	assert_false(hostile.detects(other), "2 km away, 1.5 km signature, sensors x1.")
	hostile.fit_stats = {"sensor_strength": 1.5, "signature": 1500.0}
	assert_true(hostile.detects(other), "Better sensors reach it.")


func test_tools_act_only_on_detected_targets():
	var other = _make_ship(Vector3(0, 0, -400), "verdant", 50.0)
	var tools = hostile.get_node("ToolController")
	assert_true(tools.can_target(tools.get_tool(0), other))
	other.global_transform.origin = Vector3(0, 0, -900)  # Still within laser reach, but
	other.ship_template.signature = 500.0  # quiet enough to be unseen
	assert_false(tools.can_target(tools.get_tool(0), other))


# --- Player parity: the same assessment, as words ---

func test_player_reads_difficulty_with_the_same_rule():
	var weak = _make_ship(Vector3(0, 0, -500), "verdant", 10.0)
	var even = _make_ship(Vector3(0, 0, -500), "verdant", 50.0)
	var tough = _make_ship(Vector3(0, 0, -500), "verdant", 1000.0)
	assert_eq(CombatAssessment.difficulty_label(CombatAssessment.advantage_between(hostile, weak)), "EASY")
	assert_eq(CombatAssessment.difficulty_label(CombatAssessment.advantage_between(hostile, even)), "EVEN")
	assert_eq(CombatAssessment.difficulty_label(CombatAssessment.advantage_between(hostile, tough)), "DEADLY")


# The engines' share of the signature goes as the exhaust's glow: the thrust, scaled by the speed
# along it (SIG_ENGINE_STANDSTILL_SHARE at none). Holding still on full thrust is quieter than
# speeding up on it.
func test_engine_signature_grows_with_speed_along_the_thrust():
	var movement = hostile.get_node_or_null("MovementSystem")
	if movement == null:
		movement = load("res://src/core/agents/components/movement_system.gd").new()
		movement.name = "MovementSystem"
		hostile.add_child(movement)
		hostile.movement_system = movement
	movement.linear_thrust = 100000.0
	movement.last_thrust_fraction = 1.0
	movement.last_thrust_vector = Vector3.FORWARD
	hostile.linear_velocity = Vector3.ZERO
	for _i in range(200):
		hostile._physics_process(0.05)
	var still: float = hostile.get_engine_loudness()
	assert_almost_eq(still, Constants.SIG_ENGINE_STANDSTILL_SHARE, 0.02, "Full thrust, no speed: the standstill share")
	hostile.linear_velocity = Vector3.FORWARD * hostile.get_top_speed()
	for _i in range(200):
		hostile._physics_process(0.05)
	assert_almost_eq(hostile.get_engine_loudness(), 1.0, 0.02, "At top speed along it: all of it")
	hostile.linear_velocity = Vector3.BACK * hostile.get_top_speed()
	for _i in range(200):
		hostile._physics_process(0.05)
	assert_almost_eq(hostile.get_engine_loudness(), Constants.SIG_ENGINE_STANDSTILL_SHARE, 0.02, "Braking (moving against it): quiet as standing")
	movement.last_thrust_fraction = 0.0
	hostile.linear_velocity = Vector3.ZERO


func test_signature_meter_reads_as_a_word():
	var MainHUD = load("res://src/core/ui/main_hud/main_hud.gd")
	assert_true(MainHUD.describe_signature(hostile).ends_with("QUIET"), "At rest.")
	hostile._engine_loudness = 1.0
	hostile.get_node("ToolController")._last_cycle_ms = OS.get_ticks_msec()
	assert_true(MainHUD.describe_signature(hostile).ends_with("BLAZING"), "Full burn and firing: " + MainHUD.describe_signature(hostile))


# --- Hesitation ---

func test_veterans_decide_faster_and_close_calls_take_longer():
	seed(1)
	ai.skill = 0.0
	var novice: float = ai.decision_delay(3.0, 1.0)
	ai.skill = 1.0
	var veteran: float = ai.decision_delay(3.0, 1.0)
	assert_gt(novice, veteran * 3.0, "A veteran makes up its mind much sooner.")
	var clear_total := 0.0
	var close_total := 0.0
	for _i in range(20):
		clear_total += ai.decision_delay(3.0, 1.0)
		close_total += ai.decision_delay(1.05, 1.0)
	assert_gt(close_total, clear_total * 1.5, "A coin-flip situation takes longer than an obvious one.")


func test_a_decision_is_dropped_if_the_situation_changed_meanwhile():
	ai.initialize({"patrol_center": Vector3.ZERO, "skill": 0.0})
	var prey = _make_ship(Vector3(0, 0, -500), "verdant", 20.0)
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_true(ai.has_pending_decision(), "Spots easy prey and starts deciding:")
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE, "hesitates")
	assert_eq(ai.get_focus(), prey, "about that ship.")
	prey.hull = 1000.0  # Turns out to be much tougher before it commits
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Thinks better of it and patrols on.")


func test_being_shot_while_deciding_turns_the_decision_into_a_response():
	seed(11)  # Decision times are jittered: two can differ by more than the margin below
	ai.initialize({"patrol_center": Vector3.ZERO})
	var shooter = _make_ship(Vector3(0, 0, -500), "player", 50.0)
	hostile.apply_damage(1.0, shooter)
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE)
	var thinking: float = ai._pending.timer
	ai._consider("engage", shooter, 0.9, Constants.AI_ENGAGE_DESIRE)  # The patrol scan spots it too
	assert_eq(ai._pending.kind, "respond", "A scan does not replace deciding how to answer fire")
	var prey = _make_ship(Vector3(0, 0, -300), "verdant", 5.0)
	ai._consider("engage", prey, 3.0, Constants.AI_ENGAGE_DESIRE)
	assert_eq(ai._pending.target, shooter, "nor does easier prey.")
	ai._pending = {}
	ai._resume()
	ai._consider("engage", shooter, 0.9, Constants.AI_ENGAGE_DESIRE)
	hostile.apply_damage(1.0, shooter)
	assert_eq(ai._pending.kind, "respond", "Shot while weighing an attack: now it is answering fire")
	assert_true(ai._pending.timer <= thinking * 2.0, "without starting over.")
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Answers fire whenever the fight is worth keeping up.")


func test_hesitating_salvager_goes_back_to_its_wreck():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var wreck = _make_ship(Vector3(0, 0, -200), "verdant", 50.0)
	wreck.become_wreck()
	ai._target_agent = wreck
	ai._change_state(AIScript.AIState.SALVAGE)
	var prey = _make_ship(Vector3(0, 0, -600), "verdant", 20.0)
	ai._consider("engage", prey, 1.5, Constants.AI_ENGAGE_DESIRE)
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE)
	prey.hull = 1000.0
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.SALVAGE, "Not worth it after all: back to the wreck")
	assert_eq(ai.get_focus(), wreck)


# --- Factions and grudges ---

func test_neutrals_are_left_alone_until_they_shoot():
	var bystander = _make_ship(Vector3(0, 0, -300), "player", 10.0)
	assert_null(ai.scan_for_target(), "A weak neutral is not prey.")
	hostile.apply_damage(1.0, bystander)
	assert_eq(ai.scan_for_target(), bystander, "Shot by it: now it is.")
	assert_false(bystander.is_enemy_of(hostile), "The grudge is one-sided.")


func test_stray_fire_from_own_side_is_forgiven():
	var wingman = _make_ship(Vector3(0, 0, -300), "violet", 50.0)
	hostile.apply_damage(1.0, wingman)
	assert_false(hostile.is_enemy_of(wingman))


# --- Salvage and leaving ---

func test_burns_a_chunks_crust_off_waits_for_the_slag_to_cool_then_harpoons_it():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	var chunk = OreChunkScript.new()
	chunk.setup({"test_scrap": 3}, null, 2.0)
	add_child_autofree(chunk)
	chunk.global_transform.origin = Vector3(0, 0, -100)
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	var tools = hostile.get_node("ToolController")
	tools.set_tools([tools.get_tool(0), harpoon])
	ai._target_agent = chunk
	ai._change_state(AIScript.AIState.SALVAGE)
	ai._scan_timer = 10.0
	ai._process_salvage()
	assert_true(tools.is_active(0), "Laser on the crust")
	assert_false(tools.is_active(1), "No harpoon yet")
	chunk.cut(Constants.MINING_CRUST_HP)
	ai._process_salvage()
	assert_false(tools.is_active(0), "Bared: laser off")
	assert_false(tools.is_active(1), "Waits for the slag to cool")
	assert_eq(ai.get_state(), AIScript.AIState.SALVAGE)
	chunk._process(Constants.MINING_COOL_TIME + 1.0)
	ai._process_salvage()
	assert_true(tools.is_active(1), "Cooled: harpoon on it")


func test_cooling_chunk_closes_to_harpoon_range():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	var chunk = OreChunkScript.new()
	chunk.setup({"test_scrap": 3}, null, 2.0)
	add_child_autofree(chunk)
	chunk.global_transform.origin = Vector3(0, 0, -900)
	var laser = hostile.get_node("ToolController").get_tool(0)
	laser.optimal_range = 1200.0
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	var tools = hostile.get_node("ToolController")
	tools.set_tools([laser, harpoon])
	ai._target_agent = chunk
	ai._change_state(AIScript.AIState.SALVAGE)
	ai._scan_timer = 10.0
	ai._process_salvage()
	assert_true(ai._orbiting, "Stopped within laser reach while burning crust")
	chunk.cut(Constants.MINING_CRUST_HP)
	ai._process_salvage()
	assert_false(ai._orbiting, "Bared cooling chunk beyond harpoon range: approaches instead of waiting at laser range")


func test_rock_blocking_chunk_makes_miner_reposition():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	var blocker := RigidBody.new()
	blocker.mode = RigidBody.MODE_STATIC
	blocker.collision_layer = Constants.SHOT_BLOCK_MASK
	blocker.add_to_group("asteroid")
	var shape := CollisionShape.new()
	var sphere := SphereShape.new()
	sphere.radius = 25.0
	shape.shape = sphere
	blocker.add_child(shape)
	add_child_autofree(blocker)
	blocker.global_transform.origin = Vector3(0, 0, -60)
	var chunk = OreChunkScript.new()
	chunk.setup({"test_scrap": 3}, null, 2.0)
	add_child_autofree(chunk)
	chunk.global_transform.origin = Vector3(0, 0, -140)
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	var tools = hostile.get_node("ToolController")
	tools.set_tools([tools.get_tool(0), harpoon])
	ai._target_agent = chunk
	ai._change_state(AIScript.AIState.SALVAGE)
	ai._scan_timer = 10.0
	yield(get_tree(), "physics_frame")
	ai._process_salvage()
	assert_false(tools.is_active(0), "Blocked by asteroid: deactivates laser instead of firing into rock")
	assert_true(ai._salvage_repositioning, "Blocked by asteroid: repositions")


class ReeledInTether extends Node:
	var retracting := false
	var launching := false
	var snapped := false
	func is_reeled_in() -> bool:
		return true
	func start_retract() -> void:
		retracting = true


func test_a_harpoon_with_the_hold_full_keeps_towing_and_says_so_once():
	hostile.cargo_capacity = 2
	hostile.add_cargo("test_scrap", 2)
	var chunk = OreChunkScript.new()
	chunk.setup({"test_scrap": 3}, null, 2.0)
	add_child_autofree(chunk)
	chunk.global_transform.origin = Vector3(0, 0, -20)
	chunk.crust = 0.0
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	var tools = hostile.get_node("ToolController")
	tools.set_tools([harpoon])
	assert_true(tools.activate(0, chunk).get("success", false))
	var tether := ReeledInTether.new()
	add_child_autofree(tether)
	tools._tethers[0] = tether
	watch_signals(tools)
	for i in range(3):
		tools._cycle_timers[0] = 0.0
		tools._process_harpoon(0, chunk)
	assert_signal_emit_count(tools, "hold_full", 1, "Said once a tow")
	assert_true(tools.is_active(0), "Still towing")
	assert_eq(chunk.get_salvage_units(), 3, "Nothing stripped")
	hostile.cargo_capacity = 10
	for i in range(3):
		tools._cycle_timers[0] = 0.0
		tools._process_harpoon(0, chunk)
	assert_signal_emitted_with_parameters(tools, "tool_deactivated", [0, "stripped"])


func test_a_lancer_out_of_lances_collects_a_loose_one_before_fighting():
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"engage": 0.0}})
	var lance = LanceScript.new()
	hostile.add_child(lance)
	lance.setup(hostile, "test_lance", ShipLaws.lance_stats(PartCatalog.genes("lance", 2)))
	lance.nails = 0
	var loose = lance.drop_lance(Vector3(0, 0, -200), Vector3.ZERO)
	var enemy = _make_ship(Vector3(0, 0, -300), "verdant", 1.0)
	ai._change_state(AIScript.AIState.PATROL)
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_eq(ai.get_state(), AIScript.AIState.SALVAGE, "Out of lances: the loose one first")
	assert_eq(ai._target_agent, loose)
	assert_true(ai._collecting_lances(loose), "No fights picked on the way")
	lance.nails = 1
	assert_null(ai._lance_to_collect(), "With lances left it goes about its business")
	loose.free()
	enemy.free()


func test_a_prospector_at_work_leaves_far_enemies_be_and_runs_when_attacked():
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"prospect": 1.0, "engage": 0.3}})
	var far = _make_ship(Vector3(0, 0, -5000), "verdant", 10.0)
	var near = _make_ship(Vector3(0, 0, -50), "verdant", 10.0)
	ai._current_state = AIScript.AIState.MINE
	assert_true(ai.is_mining_work())
	assert_true(ai._busy_mining_past(far), "Out of its laser's reach: left be")
	assert_false(ai._busy_mining_past(near), "In reach: it may take it on")
	ai._react_to_attack(near)
	assert_eq(ai.get_state(), AIScript.AIState.FLEE, "Attacked at work: it runs home rather than fight")
	ai._current_state = AIScript.AIState.PATROL
	assert_false(ai.is_mining_work(), "Not at work: it fights as ever")
	ai._react_to_attack(near)
	assert_ne(ai.get_state(), AIScript.AIState.FLEE)


func test_takes_a_hold_home_once_it_is_worth_its_haul_share_of_the_ship():
	ai.initialize({"patrol_center": Vector3.ZERO, "home_point": Vector3(0, 0, 200), "behavior": {"haul": 0.25}})
	hostile.cargo_capacity = 100
	hostile.ship_template.base_value = 1000
	hostile.add_cargo("test_scrap", 24)  # 10 WP a unit
	assert_false(ai.hold_worth_hauling(), "Under a quarter of the ship: not worth the trip yet")
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_ne(ai.get_state(), AIScript.AIState.DEPART)
	hostile.add_cargo("test_scrap", 1)
	assert_true(ai.hold_worth_hauling())
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_eq(ai.get_state(), AIScript.AIState.DEPART, "Worth a quarter of the ship: takes it home with room to spare")


func test_a_prospector_hauls_once_its_hold_is_its_haul_share_full():
	assert_false(AIScript.haul_due(true, 0.49, 500.0, 1000000.0, 0.5), "Under half full: keeps mining")
	assert_true(AIScript.haul_due(true, 0.5, 500.0, 1000000.0, 0.5), "Half full: home, however little the ship's worth it")
	assert_false(AIScript.haul_due(true, 0.9, 0.0, 1000.0, 0.5), "Nothing worth selling: nothing to haul")
	assert_false(AIScript.haul_due(false, 1.0, 240.0, 1000.0, 0.25), "Anyone else weighs the ship's worth")
	assert_true(AIScript.haul_due(false, 0.1, 250.0, 1000.0, 0.25))


func test_strips_the_nearest_free_wreck_and_leaves_when_full():
	ai.initialize({"patrol_center": Vector3.ZERO, "home_point": Vector3(0, 0, 200)})
	hostile.cargo_capacity = 10
	var wreck = _make_ship(Vector3(0, 0, -200), "verdant", 50.0)
	wreck.become_wreck()
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	hostile.get_node("ToolController").set_tools([hostile.get_node("ToolController").get_tool(0), harpoon])
	assert_eq(ai.scan_for_wreck(), wreck)
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_eq(ai.get_state(), AIScript.AIState.SALVAGE)
	assert_eq(ai.get_activity_label(), "SALVAGING")
	hostile.get_node("ToolController").set_tools([hostile.get_node("ToolController").get_tool(0), harpoon, harpoon])
	ai._process_salvage()
	assert_true(hostile.get_node("ToolController").is_active(1), "Harpoon on the wreck,")
	assert_true(hostile.get_node("ToolController").is_active(2), "and the second one too: each strips on its own.")
	hostile.add_cargo("test_scrap", 10)
	ai._process_salvage()
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Hold full: lets go")
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_eq(ai.get_state(), AIScript.AIState.DEPART, "and heads home.")
	assert_eq(ai.get_activity_label(), "DEPARTING")
	hostile.global_transform.origin = Vector3(0, 0, 150)
	ai._process_depart()
	yield(get_tree(), "idle_frame")
	assert_false(is_instance_valid(hostile), "Gone with the loot.")



func test_fires_every_weapon_that_reaches():
	var prey = _make_ship(Vector3(0, 0, -300), "verdant", 50.0)
	var tools = hostile.get_node("ToolController")
	tools.set_tools([tools.get_tool(0), tools.get_tool(0)])
	hostile.power_max = 100.0
	hostile.power = 100.0
	ai.initialize({"patrol_center": Vector3.ZERO})
	ai._start_combat(prey, false)
	ai._process_combat()
	assert_true(tools.is_active(0) and tools.is_active(1), "Both lasers on the target.")


# --- Arena NPCs ---

func _haven_station(position: Vector3) -> Spatial:
	var station = load("res://src/scenes/game_world/station/dockable_station.gd").new()
	add_child_autofree(station)
	station.global_transform.origin = position
	station.undock_offset = Vector3.ZERO
	NavigationSystem.forget_obstacles(get_tree())  # Obstacles are gathered once a physics step: an earlier test's list may still stand
	return station


func test_haven_npcs_ignore_ships_outside_the_play_area():
	ai.initialize({"patrol_center": Vector3.ZERO, "havens": {"zone_id": "t", "centre": Vector3(0, 0, 60500.0), "radius": 60000.0, "stations": []}})
	var weak = _make_ship(Vector3(0, 0, -1200), "verdant", 25.0)
	assert_null(ai.scan_for_target(), "The weak ship is out of the play area")
	ai._havens.centre = Vector3.ZERO
	assert_eq(ai.scan_for_target(), weak)


func test_arena_npc_flees_to_its_station_and_docks_there_then_undocks():
	var near = _haven_station(Vector3(0, 0, 2000))
	var far = _haven_station(Vector3(0, 0, -6000))
	var threat = _make_ship(Vector3(0, 0, -800), "verdant", 500.0)
	ai.initialize({"patrol_center": Vector3.ZERO, "havens": {"zone_id": "t", "centre": Vector3.ZERO, "radius": 60000.0, "stations": [near, far]}})
	ai._target_agent = threat
	ai._change_state(AIScript.AIState.FLEE)
	assert_eq(ai._station, near, "Runs to the station away from the threat")
	hostile.global_transform.origin = near.get_undock_position()
	ai._process_flee()
	assert_eq(ai.get_state(), AIScript.AIState.DOCKED)
	assert_true(hostile.is_docked)
	threat.global_transform.origin = Vector3(0, 0, -6000)  # Gone: clear to undock
	ai._process_docked(Constants.HAVEN_DOCK_TIME + 0.1)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL)
	assert_false(hostile.is_docked)


func test_retreat_gene_runs_home_whatever_the_odds():
	var station = _haven_station(Vector3(0, 0, 3000))
	var prey = _make_ship(Vector3(0, 0, -500), "verdant", 5.0)
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"retreat_hull": 0.5}, "havens": {"zone_id": "t", "centre": Vector3.ZERO, "radius": 60000.0, "stations": [station]}})
	ai._target_agent = prey
	ai._current_state = AIScript.AIState.IDLE
	ai._change_state(AIScript.AIState.COMBAT)
	hostile.hull = hostile.hull_max * 0.4
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.FLEE, "Under half hull: runs, though the prey is easy")


# --- Runners: chase, let go, shoot back or not ---

const MovementScript = preload("res://src/core/agents/components/movement_system.gd")


# Gives `body` a top speed (m/s; mass 1) and a velocity away from the hostile.
func _set_speed(body: RigidBody, top_speed: float, running: bool) -> void:
	var movement = MovementScript.new()
	body.add_child(movement)
	body.movement_system = movement
	body.mass = 1.0
	body.ship_template.signature = 50000.0  # Seen however far it runs
	movement.linear_thrust = top_speed * Constants.LINEAR_DRAG
	if running:
		body.linear_velocity = (body.global_transform.origin - hostile.global_transform.origin).normalized() * top_speed


func _fighting(target) -> void:
	ai._target_agent = target
	ai._current_state = AIScript.AIState.IDLE
	ai._change_state(AIScript.AIState.COMBAT)


func test_a_runner_that_does_not_shoot_back_holds_fire():
	var tough = _make_ship(Vector3(0, 0, -300), "verdant", 1000.0)
	hostile.power_max = 100.0
	hostile.power = 100.0
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"return_fire": 0.0}})
	ai._target_agent = tough
	ai._change_state(AIScript.AIState.FLEE)
	ai._process_flee()
	assert_false(hostile.get_node("ToolController").is_active(0), "Running without shooting back")


func test_gives_up_a_runner_it_cannot_catch_before_it_is_safe():
	var reach: float = hostile.get_node("ToolController").get_tool(0).get_max_range()
	var station = _haven_station(Vector3(0, 0, -(reach + 3000.0)))
	var prey = _make_ship(Vector3(0, 0, -(reach + 500.0)), "verdant", 5.0)
	_set_speed(hostile, 200.0, false)
	_set_speed(prey, 100.0, true)
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"mercy": 0.0},
		"havens": {"zone_id": "t", "centre": Vector3.ZERO, "radius": 60000.0, "stations": [], "refuges": {"verdant": [station]}}})
	_fighting(prey)
	assert_true(ai.is_running_from_me(prey))
	assert_almost_eq(ai.chase_margin(prey), (2500.0 / 100.0) / (500.0 / 100.0), 0.01, "Caught in 5 s, safe in 25 s")
	ai._scan_timer = 0.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Catchable: keeps after it")
	station.global_transform.origin = prey.global_transform.origin + Vector3(0, 0, -200.0)
	ai._scan_timer = 0.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE, "Nearly home: weighs giving up")
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "and gives up")
	assert_true(ai.is_sparing(prey))
	assert_null(ai.scan_for_target(), "and leaves it be for a while")
	assert_almost_eq(ai.chase_margin(prey), 0.4, 0.01, "Safe in 2 s, caught in 5 s")
	assert_true(ai.chase_margin(prey) * 3.0 >= 1.0, "A dogged pursuer (pursuit gene 3) would have gone on")


func test_mercy_lets_go_only_a_runner_that_holds_fire():
	var reach: float = hostile.get_node("ToolController").get_tool(0).get_max_range()
	var prey = _make_ship(Vector3(0, 0, -(reach + 500.0)), "verdant", 5.0)
	_set_speed(hostile, 200.0, false)
	_set_speed(prey, 100.0, true)
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"mercy": 1.0}})
	_fighting(prey)
	hostile.apply_damage(1.0, prey)  # It shoots back as it runs
	ai._scan_timer = 0.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Shooting back: no mercy")
	ai._think(Constants.AI_RETURN_FIRE_WINDOW + 0.1)  # Holds fire a while
	ai._scan_timer = 0.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE)
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Let go")
	hostile.apply_damage(1.0, prey)
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "until it shoots again")
	assert_false(ai.is_sparing(prey))


func test_waits_docked_while_an_enemy_watches_its_station():
	var station = _haven_station(Vector3(0, 0, 3000))
	var camper = _make_ship(Vector3(0, 0, 3000 + Constants.HAVEN_UNDOCK_CLEAR_RADIUS - 200.0), "verdant", 50.0)  # Undock offset 0 in tests
	ai.initialize({"patrol_center": Vector3.ZERO, "docked_at": station, "havens": {"zone_id": "t", "centre": Vector3.ZERO, "radius": 60000.0, "stations": [station]}})
	assert_eq(ai.get_state(), AIScript.AIState.DOCKED)
	ai._process_docked(Constants.HAVEN_DOCK_TIME + 1.0)
	assert_eq(ai.get_state(), AIScript.AIState.DOCKED, "An enemy outside: stays in")
	ai._process_docked(Constants.HAVEN_DOCK_MAX_WAIT + Constants.HAVEN_SPAWN_UNDOCK_SPREAD)  # Spawned docked: up to the spread longer
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "but not for ever")
	ai._dock(station, false)
	camper.global_transform.origin = Vector3(0, 0, 3000 + Constants.HAVEN_UNDOCK_CLEAR_RADIUS + 200.0)
	ai._process_docked(Constants.HAVEN_DOCK_TIME + Constants.HAVEN_SPAWN_UNDOCK_SPREAD + 1.0)  # Docked as if spawned: up to the spread longer
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Clear outside: undocks on time")


func test_ships_come_out_round_the_station_not_on_one_spot():
	seed(42)
	var station = _haven_station(Vector3(0, 0, 3000))
	var ring: float = station.obstacle_radius + Constants.STATION_UNDOCK_CLEARANCE
	var points: Array = []
	for _i in range(6):
		var point: Vector3 = station.get_undock_slot()
		var flat := Vector3(point.x, 0, point.z - 3000)
		assert_almost_eq(flat.length(), ring, 0.01, "On the ring past its far corner")
		assert_true(abs(point.y) <= ring * Constants.STATION_UNDOCK_RING_HEIGHT + 0.01, "near its level")
		points.append(point)
	assert_true(points[0].distance_to(points[1]) > 1.0 or points[0].distance_to(points[2]) > 1.0, "Each at its own place")
	ai.initialize({"patrol_center": Vector3.ZERO, "docked_at": station, "havens": {"zone_id": "t", "centre": Vector3.ZERO, "radius": 60000.0, "stations": [station]}})
	assert_almost_eq(hostile.global_transform.origin.distance_to(Vector3(0, 0, 3000)), ring, ring * Constants.STATION_UNDOCK_RING_HEIGHT * 1.1 + 0.01, "A ship spawned docked waits on the ring")
	assert_true(ai._dock_timer >= Constants.HAVEN_DOCK_TIME and ai._dock_timer <= Constants.HAVEN_DOCK_TIME + Constants.HAVEN_SPAWN_UNDOCK_SPREAD, "and leaves within the spread")


func test_a_patrol_point_inside_a_stations_keep_out_counts_as_reached_at_its_edge():
	var station = _haven_station(Vector3(0, 0, 3000))
	var keep_out: float = (station.obstacle_radius + hostile.get_apparent_radius()) * Constants.NAV_AVOID_CLEARANCE
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.global_transform.origin = Vector3(0, 0, 3000 - keep_out - 10.0)
	assert_true(ai._reached(Vector3(0, 0, 3000), Constants.AI_PATROL_ARRIVAL_DISTANCE), "Its middle (a beacon there): reached at the keep-out, where the avoidance holds it")
	assert_false(ai._reached(Vector3(0, 0, 3000 - keep_out - 500.0), Constants.AI_PATROL_ARRIVAL_DISTANCE), "A point in the open: only within the arrival distance")
	hostile.global_transform.origin = Vector3(0, 0, 0)
	assert_false(ai._reached(Vector3(0, 0, 3000), Constants.AI_PATROL_ARRIVAL_DISTANCE), "Far off: not yet")


# --- Desperation ---

func test_a_broke_pilot_takes_worse_odds_and_spares_less():
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"mercy": 0.8, "pursuit": 1.0, "return_fire": 0.2}})
	hostile.wallet = hostile.get_value() * Constants.AI_DESPERATION_COMFORT * 2.0
	assert_eq(hostile.get_desperation(), 0.0, "Rich: not desperate")
	assert_almost_eq(ai._engage_level(), Constants.AI_ENGAGE_DESIRE, 0.001)
	assert_almost_eq(ai._mercy_level(), 0.8, 0.001)
	hostile.wallet = 0.0
	assert_eq(hostile.get_desperation(), 1.0, "Broke")
	assert_almost_eq(ai._engage_level(), Constants.AI_ENGAGE_DESIRE * (1.0 - Constants.AI_DESPERATION_NERVE), 0.001, "fights at worse odds")
	assert_eq(ai._mercy_level(), 0.0, "spares nobody")
	assert_almost_eq(ai._pursuit_level(), 2.0, 0.001, "chases harder")
	assert_almost_eq(ai._return_fire_level(), 1.0, 0.001, "always shoots back")


# --- Charging ---

func _give_lance(body: RigidBody) -> Spatial:
	var lance = load("res://src/core/agents/components/lance_controller.gd").new()
	body.add_child(lance)
	lance.setup(body, "test_lance", load("res://src/core/systems/ship_laws.gd").lance_stats(PartCatalog.genes("lance", 2)))
	return lance


func test_rams_with_a_lance_while_firing_and_arms_it_only_then():
	var prey = _make_ship(Vector3(0, 0, -500), "verdant", 20.0)
	var lance = _give_lance(hostile)
	_set_speed(hostile, 200.0, false)  # A charge from 500 m pays: a few seconds under its laser
	hostile.power_max = 100.0
	hostile.power = 100.0
	ai.initialize({"patrol_center": Vector3.ZERO})
	assert_false(lance.armed, "Safe until it charges")
	_fighting(prey)
	ai._process_combat()
	assert_true(ai.can_charge())
	assert_eq(ai.get_activity_label(), "CHARGING", "The player can see it coming")
	assert_true(lance.armed)
	assert_true(hostile.get_node("ToolController").is_active(0), "Lasers fire as it charges")
	lance.nails = 0
	ai._process_combat()
	assert_eq(ai.get_activity_label(), "FIGHTING", "Out of lances: a laser fight")
	assert_false(lance.armed)
	ai._change_state(AIScript.AIState.PATROL)
	assert_false(lance.armed, "Never armed out of a fight")


func test_it_does_not_charge_into_guns_that_would_take_its_hull_and_a_lone_lancer_hangs_back():
	var fortress = _make_ship(Vector3(0, 0, -500), "verdant", 1000.0)
	fortress.get_node("ToolController").get_tool(0).damage = 60.0  # 60 damage a second
	var lance = _give_lance(hostile)
	_set_speed(hostile, 200.0, false)
	hostile.power_max = 100.0
	hostile.power = 100.0
	ai.initialize({"patrol_center": Vector3.ZERO})
	var outlook: Dictionary = hostile.charge_outlook(fortress)
	assert_gt(outlook.cost, hostile.hull, "Its guns would take the whole hull on the way in")
	assert_false(ai.charge_worth(fortress))
	_fighting(fortress)
	ai._scan_timer = 10.0  # Not weighing whether to break off this tick
	ai._process_combat()
	assert_false(lance.armed, "No charge")
	assert_true(hostile.get_node("ToolController").is_active(0), "Its laser fights on")
	hostile.get_node("ToolController").set_tools([])  # Only the lance now
	ai._repath_timer = 0.0
	ai._scan_timer = 10.0
	ai._process_combat()
	assert_false(lance.armed)
	assert_gt(ai._repath_timer, 0.0, "Hangs back out of its reach (a move, then a while before the next)")
	fortress.hull = 30.0  # Worn down by friends: one throw finishes it, and its guns would not finish this one
	fortress.get_node("ToolController").get_tool(0).damage = 6.0
	assert_true(ai.charge_worth(fortress), "Now it pays")


func test_too_slow_to_catch_anything_it_does_not_charge():
	var prey = _make_ship(Vector3(0, 0, -500), "verdant", 20.0)
	var lance = _give_lance(hostile)
	_set_speed(hostile, Constants.LANCE_CATCH_SPEED * 0.9, false)
	ai.initialize({"patrol_center": Vector3.ZERO})
	_fighting(prey)
	ai._process_combat()
	assert_false(ai.can_charge())
	assert_false(lance.armed)


func test_a_lancer_short_of_lances_goes_for_wrecks_with_its_lances_first_even_when_full():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	hostile.add_cargo("test_scrap", 10)
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	hostile.get_node("ToolController").set_tools([hostile.get_node("ToolController").get_tool(0), harpoon])
	var lance = _give_lance(hostile)
	var near = _make_ship(Vector3(0, 0, -300), "verdant", 50.0)
	near.become_wreck()
	near.salvage = {"test_scrap": 5}
	var far = _make_ship(Vector3(0, 0, -800), "verdant", 50.0)
	far.become_wreck()
	var stuck = MeshInstance.new()
	stuck.add_to_group("stuck_lance")
	stuck.set_meta("nail_mass", float(lance.lance.nail_mass))
	far.add_child(stuck)
	assert_eq(ai.scan_for_wreck(), null, "Quiver full and hold full: nothing worth salvaging")
	lance.nails -= 1
	assert_eq(ai.scan_for_wreck(), far, "Its lance, further off, comes first")


func test_ship_without_harpoon_ignores_wrecks_except_loose_lances():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	var wreck = _make_ship(Vector3(0, 0, -200), "verdant", 50.0)
	wreck.become_wreck()
	wreck.salvage = {"test_scrap": 5}
	assert_null(ai.scan_for_wreck(), "Without harpoon: ignores normal wreck with salvage")
	var lance = _give_lance(hostile)
	lance.nails -= 1
	var loose = load("res://src/core/agents/components/loose_lance.gd").new()
	loose.setup(MeshInstance.new(), 5.0, float(lance.lance.nail_mass), Vector3(0, 0, -250), Vector3.FORWARD, Vector3.ZERO)
	add_child_autofree(loose)
	assert_eq(ai.scan_for_wreck(), loose, "Without harpoon: still scoops loose lance")


func test_does_not_charge_a_runner_it_cannot_outpace_by_strike_speed():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var runner = _make_ship(Vector3(0, 0, -800), "verdant", 50.0)
	runner.linear_velocity = Vector3(0, 0, -50)  # Running (test ships have no engines: neither is faster)
	assert_true(ai.outruns_charge(runner), "Same top speed: it could never close at strike speed")
	runner.linear_velocity = Vector3.ZERO
	assert_false(ai.outruns_charge(runner), "Standing: chargeable")


func test_friends_near_a_ship_count_on_its_side():
	var prey = _make_ship(Vector3(0, 0, -800), "verdant", 25.0)
	var alone: float = ai.desire_against(prey)
	var escort = _make_ship(Vector3(0, 0, -1300), "verdant", 100.0)
	assert_lt(ai.desire_against(prey), alone, "Its escort makes it a harder fight")
	var hurt: float = ai.desire_against(prey)
	_make_ship(Vector3(300, 0, 0), "violet", 100.0)
	assert_gt(ai.desire_against(prey), hurt, "and its own wingman an easier one")
	var side: Dictionary = CombatAssessment.side_of(hostile)
	assert_eq(side.ships, 2, "A wingman near it counts on its side")
	assert_almost_eq(side.hull, 150.0, 0.01)
	escort.global_transform.origin = Vector3(0, 0, -800 - Constants.AI_TEAM_RADIUS - 100.0)
	assert_eq(CombatAssessment.side_of(prey).ships, 1, "A friend too far away does not")


func test_duel_and_team_metrics_are_independent():
	var prey = _make_ship(Vector3(0, 0, -800), "verdant", 50.0)
	var base_assessment: Dictionary = ai.assess_target(prey)
	assert_almost_eq(base_assessment.duel, base_assessment.team, 0.001)
	assert_almost_eq(base_assessment.duel_desire, base_assessment.team_desire, 0.001)
	_make_ship(Vector3(0, 0, -1000), "verdant", 200.0)
	var with_enemy_ally: Dictionary = ai.assess_target(prey)
	assert_almost_eq(with_enemy_ally.duel, base_assessment.duel, 0.001, "1v1 advantage ignores target's allies")
	assert_almost_eq(with_enemy_ally.duel_desire, base_assessment.duel_desire, 0.001, "1v1 desire ignores target's allies")
	assert_lt(with_enemy_ally.team, base_assessment.team, "Team advantage drops when target has an ally")
	assert_lt(with_enemy_ally.team_desire, base_assessment.team_desire, "Team desire drops when target has an ally")
	_make_ship(Vector3(300, 0, 0), "violet", 400.0)
	var with_own_ally: Dictionary = ai.assess_target(prey)
	assert_almost_eq(with_own_ally.duel, base_assessment.duel, 0.001, "1v1 advantage ignores own allies too")
	assert_gt(with_own_ally.team, with_enemy_ally.team, "Team advantage rises with own ally")


func test_goes_to_help_a_friend_under_fire():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var friend = _make_ship(Vector3(0, 0, -1500), "violet", 50.0)
	var attacker = _make_ship(Vector3(0, 0, -2500), "verdant", 30.0)
	friend.apply_damage(1.0, attacker)
	assert_eq(ai.get_state(), AIScript.AIState.HESITATE, "Weighs going to help")
	assert_eq(ai._pending.kind, "assist")
	assert_eq(ai.get_focus(), attacker, "against the attacker")
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Goes, its friend on its side")
	assert_eq(ai.get_focus(), attacker)


func test_does_not_leave_its_own_fight_to_help_or_help_from_afar():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var far_friend = _make_ship(Vector3(0, 0, Constants.AI_ASSIST_RADIUS + 500.0), "violet", 50.0)
	var attacker = _make_ship(Vector3(0, 0, Constants.AI_ASSIST_RADIUS + 1500.0), "verdant", 30.0)
	far_friend.apply_damage(1.0, attacker)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Too far to help")
	var near_friend = _make_ship(Vector3(0, 0, -1000), "violet", 50.0)
	var foe = _make_ship(Vector3(0, 0, -600), "verdant", 20.0)
	ai._start_combat(foe, false)
	near_friend.apply_damage(1.0, attacker)
	assert_eq(ai.get_focus(), foe, "Busy with its own fight")


func test_followers_join_their_leaders_fight():
	Evolution.new_run()
	var havens := {"zone_id": "t", "centre": Vector3.ZERO, "radius": 60000.0, "stations": []}
	ai.initialize({"patrol_center": Vector3.ZERO, "havens": havens})
	var follower: Dictionary = Evolution.begin_life("violet", "t")
	var chief: Dictionary = Evolution.begin_life("violet", "t")
	Evolution.live[chief.uid].kills = 1
	hostile.evo_uid = follower.uid
	var leader = _make_ship(Vector3(0, 0, -1200), "violet", 50.0)
	leader.evo_uid = chief.uid
	Evolution.attach_body(chief.uid, leader)
	var leader_ai = AIScript.new()
	leader_ai.name = Constants.AI_CONTROLLER_NODE_NAME
	leader.add_child(leader_ai)
	leader_ai.initialize({"patrol_center": Vector3.ZERO, "havens": havens})
	assert_eq(ai.get_leader(), leader, "Its group's leader")
	assert_null(leader_ai.get_leader(), "The leader follows no one")
	var foe = _make_ship(Vector3(0, 0, -2700), "verdant", 30.0)
	assert_false(hostile.detects(foe), "Too far for the follower to see")
	leader_ai._start_combat(foe, false)
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_eq(ai._pending.get("kind"), "assist", "It goes to join the fight")
	assert_eq(ai.get_focus(), foe)
	Evolution.new_run()
	TemplateDatabase.evolved = {}  # Its lives built ships and parts the registry tests must not meet


func test_an_unseen_target_tempts_more():
	var prey = _make_ship(Vector3(0, 0, -800), "verdant", 50.0)
	var seen: float = ai.desire_against(prey)
	prey.ship_template.sensor_strength = 0.1
	prey.fit_stats = {"sensor_strength": 0.1}
	assert_false(prey.detects(hostile))
	assert_almost_eq(ai.desire_against(prey), seen * Constants.AI_UNSEEN_DESIRE_FACTOR, 0.001, "It would strike first")


func test_keeps_clear_of_a_strong_enemy_that_has_not_seen_it():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var brute = _make_ship(Vector3(0, 0, -1000), "verdant", 5000.0)
	brute.fit_stats = {"sensor_strength": 0.1}
	assert_null(ai.scan_for_target(), "Too strong to fight")
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_gt(ai._patrol_destination.z, 0.0, "Patrols away from it")
	assert_eq(ai._avoided, brute)
	brute.fit_stats = {"sensor_strength": 1.0}
	ai.scan_for_target()
	assert_null(ai._threat, "Seen already: hiding is no use")


func test_lies_low_while_keeping_clear_by_its_quiet_gene():
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"quiet": 0.6}})
	ai._change_state(AIScript.AIState.PATROL)
	var brute = _make_ship(Vector3(0, 0, -1000), "verdant", 5000.0)
	brute.fit_stats = {"sensor_strength": 0.1}
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_true(ai._quiet_now, "Throttled down")
	assert_eq(ai.get_activity_label(), "LYING LOW", "and the player can read that")
	brute.fit_stats = {"sensor_strength": 1.0}
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_false(ai._quiet_now, "Seen: full thrust again")
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"quiet": 0.0}})
	brute.fit_stats = {"sensor_strength": 0.1}
	ai._scan_timer = 0.0
	ai._process_patrol()
	assert_false(ai._quiet_now, "A loud one keeps clear at full thrust")


func test_says_what_it_does_on_the_radio_and_the_hive_says_nothing():
	watch_signals(EventBus)
	var prey = _make_ship(Vector3(0, 0, -800), "verdant", 50.0)
	ai._target_agent = prey
	ai._change_state(AIScript.AIState.COMBAT)
	assert_signal_emitted(EventBus, "radio_message")
	var line: Array = get_signal_parameters(EventBus, "radio_message")
	assert_eq(line[0], hostile)
	assert_string_contains(line[1], "Engaging")
	ai._change_state(AIScript.AIState.MINE)
	assert_signal_emit_count(EventBus, "radio_message", 1, "One line a while: no chatter")
	var drone = _make_ship(Vector3(0, 0, 800), "xenohive", 50.0)
	assert_false(Radio.say(drone, "Hello"), "The hive is silent")


func test_loners_help_no_one_and_the_reckless_keep_clear_of_no_one():
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"teamwork": 0.0, "caution": 0.0}})
	var friend = _make_ship(Vector3(0, 0, -1500), "violet", 50.0)
	var attacker = _make_ship(Vector3(0, 0, -2500), "verdant", 30.0)
	friend.apply_damage(1.0, attacker)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "A loner lets its friend fend for itself")
	var brute = _make_ship(Vector3(0, 0, -1000), "verdant", 5000.0)
	brute.fit_stats = {"sensor_strength": 0.1}
	ai.scan_for_target()
	assert_null(ai._threat, "and the reckless keep clear of no one")


# --- Tactics the parts open up (Constants AI tactics) ---

func test_stalks_a_target_that_has_not_seen_it_by_its_quiet_gene():
	hostile.fit_stats = {"sensor_strength": 5.0}
	var reach: float = hostile.get_node("ToolController").get_tool(0).get_max_range()
	var prey = _make_ship(Vector3(0, 0, -(reach + 3000.0)), "verdant", 50.0)
	prey.fit_stats = {"sensor_strength": 0.1}
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"quiet": 0.5}})
	ai._start_combat(prey, false)
	ai._process_combat()
	assert_eq(ai.get_activity_label(), "STALKING", "Closing on it unseen, and the player can read that")
	assert_true(ai._quiet_now, "throttled down by its quiet gene")
	prey.fit_stats = {"sensor_strength": 5.0}
	ai._process_combat()
	assert_false(ai._stalking or ai._quiet_now, "Seen: full thrust again")


func test_runs_dark_out_of_its_pursuers_reach_and_holds_fire():
	hostile.fit_stats = {"sensor_strength": 5.0}
	hostile.power_max = 100.0
	hostile.power = 100.0
	var reach: float = hostile.get_node("ToolController").get_tool(0).get_max_range()
	var pursuer = _make_ship(Vector3(0, 0, -max(reach * 1.2, 2500.0)), "verdant", 1000.0)
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"quiet": 0.8, "return_fire": 1.0}})
	ai._target_agent = pursuer
	ai._change_state(AIScript.AIState.FLEE)
	ai._process_flee()
	assert_eq(ai.get_activity_label(), "RUNNING DARK", "Out of reach and quiet enough to drop off its sensors")
	assert_true(ai._quiet_now, "throttled down")
	assert_false(hostile.get_node("ToolController").is_active(0), "holding fire")
	pursuer.global_transform.origin = Vector3(0, 0, -300)
	ai._process_flee()
	assert_false(ai._dark or ai._quiet_now, "Back in reach: runs flat out")


func test_a_pursuer_that_lost_sight_of_its_attacker_gives_up_after_a_while():
	var runner = _make_ship(Vector3(0, 0, -800), "verdant", 50.0)
	ai.initialize({"patrol_center": Vector3.ZERO})
	ai._start_combat(runner, true)
	runner.fit_stats = {"sensor_strength": 1.0, "signature": 200.0}
	assert_false(hostile.detects(runner))
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT, "Just shot: chases on where it last was")
	ai._since_hit = Constants.AI_LOST_CONTACT_GRACE + 1.0
	ai._process_combat()
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Then gives up")


func test_the_sturdier_ship_covers_a_friend_under_fire_and_presses_in():
	ai.initialize({"patrol_center": Vector3.ZERO})
	var frail = _make_ship(Vector3(0, 0, -1500), "violet", 20.0)
	var attacker = _make_ship(Vector3(0, 0, -2500), "verdant", 30.0)
	assert_almost_eq(ai.cover_factor(frail), Constants.AI_COVER_MAX, 0.001, "Its hull is 2.5 times the friend's")
	var equal = _make_ship(Vector3(0, 0, -1500), "violet", 50.0)
	assert_eq(ai.cover_factor(equal), 1.0, "No sturdier than this one")
	frail.apply_damage(1.0, attacker)
	ai._tick_decision(100.0)
	assert_eq(ai.get_state(), AIScript.AIState.COMBAT)
	assert_eq(ai.get_activity_label(), "COVERING", "and the player can read that")
	var pressed: float = ai.get_engagement_range()
	ai._covering = null
	assert_almost_eq(pressed, ai.get_engagement_range() * Constants.AI_COVER_RANGE_SHARE, 0.001, "It closes in to draw the fire")


func test_gives_up_a_wreck_it_gets_nothing_off_and_goes_for_others():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	var wreck = _make_ship(Vector3(0, 0, -200), "verdant", 50.0)
	wreck.become_wreck()
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	hostile.get_node("ToolController").set_tools([hostile.get_node("ToolController").get_tool(0), harpoon])
	ai._target_agent = wreck
	ai._change_state(AIScript.AIState.SALVAGE)
	ai._think(Constants.AI_SALVAGE_GIVE_UP * 0.5)
	ai._on_salvage_stripped(1, {"test_scrap": 1})
	ai._think(Constants.AI_SALVAGE_GIVE_UP * 0.75)
	assert_eq(ai.get_state(), AIScript.AIState.SALVAGE, "Getting something off it: keeps at it")
	ai._think(Constants.AI_SALVAGE_GIVE_UP * 0.5)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Nothing off it for too long: gives up")
	assert_null(ai.scan_for_wreck(), "and does not go back to it")


func test_melting_chunk_crust_resets_salvage_give_up_timer():
	ai.initialize({"patrol_center": Vector3.ZERO})
	hostile.cargo_capacity = 10
	var chunk = OreChunkScript.new()
	chunk.setup({"test_scrap": 3}, null, 2.0)
	add_child_autofree(chunk)
	chunk.global_transform.origin = Vector3(0, 0, -100)
	var laser = UtilityToolTemplate.new()
	laser.tool_type = "laser"
	laser.optimal_range = 300.0
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	hostile.get_node("ToolController").set_tools([laser, harpoon])
	ai._target_agent = chunk
	ai._change_state(AIScript.AIState.SALVAGE)
	ai._think(Constants.AI_SALVAGE_GIVE_UP * 0.6)
	chunk.crust -= 10.0
	ai._think(Constants.AI_SALVAGE_GIVE_UP * 0.6)
	assert_eq(ai.get_state(), AIScript.AIState.SALVAGE, "Crust melting: keeps working past AI_SALVAGE_GIVE_UP")
	ai._think(Constants.AI_SALVAGE_GIVE_UP * 1.1)
	assert_eq(ai.get_state(), AIScript.AIState.PATROL, "Crust stops melting for too long: gives up")


func test_patrols_and_unhurried_trips_home_are_cruised_fights_are_flat_out():
	_set_speed(hostile, 200.0, false)
	ai.initialize({"patrol_center": Vector3.ZERO})
	ai._current_state = AIScript.AIState.PATROL
	assert_true(ai.is_cruising(), "On patrol: relaxed")
	assert_between(ai.cruise_speed(), 200.0 * Constants.AI_CRUISE_SPEED_SHARE[0] - 0.01, 200.0 * Constants.AI_CRUISE_SPEED_SHARE[1] + 0.01, "at its own share of top speed")
	ai._current_state = AIScript.AIState.DEPART
	assert_true(ai.is_cruising(), "Home in no hurry: relaxed")
	hostile.hull = hostile.hull_max * Constants.AI_CRUISE_MIN_HULL * 0.5
	assert_false(ai.is_cruising(), "Badly hurt: home flat out")
	for state in [AIScript.AIState.COMBAT, AIScript.AIState.FLEE, AIScript.AIState.SALVAGE]:
		ai._current_state = state
		assert_false(ai.is_cruising(), "Fighting, fleeing, salvaging: flat out")


class NavStub:
	extends Node
	var agent_body
	var movement_system
	var cruise_speed: float = INF
	var _current_command: Dictionary = {}


func test_a_move_coasts_once_at_its_cruising_speed():
	_set_speed(hostile, 200.0, false)
	var movement = hostile.movement_system
	movement.agent_body = hostile
	var nav = NavStub.new()
	nav.agent_body = hostile
	nav.movement_system = movement
	add_child_autofree(nav)
	var command = load("res://src/core/agents/components/navigation_system/command_move_to.gd").new()
	command.initialize(nav)
	var ahead: Vector3 = movement.get_forward() * 50000.0  # Far, straight ahead: no braking yet
	nav._current_command = {"target_pos": hostile.global_transform.origin + ahead}
	hostile.linear_velocity = movement.get_forward() * 100.0
	command.execute(0.016)
	assert_gt(movement.get_requested_force().length(), 0.0, "Flat out: thrusts on")
	movement._accumulated_force = Vector3.ZERO
	movement._wanted_velocity = null
	nav.cruise_speed = 90.0
	command.execute(0.016)
	var hold: float = hostile.mass * Constants.LINEAR_DRAG * 90.0  # What holds its cruise against the drag
	assert_lt(movement.get_requested_force().dot(movement.get_forward()), hold, "Past its cruise: eases back to it, no harder")
	command.free()


func test_a_charge_counts_only_guns_that_reach_the_strike_and_discounts_the_busy_ones():
	var target = _make_ship(Vector3(0, 0, -500), "verdant", 100.0)
	var near = _make_ship(Vector3(100, 0, -500), "verdant", 100.0)
	var far = _make_ship(Vector3(2900, 0, -500), "verdant", 100.0)
	var each: float = float(target.get_damage_per_second())
	assert_gt(each, 0.0)
	assert_lt(CombatAssessment._reach_of(far), 2900.0, "Its laser does not reach the target from there")
	var fire: Dictionary = CombatAssessment.fire_on(hostile, target)
	assert_almost_eq(fire.dps, each * 2.0, 0.01, "The target and its friend beside it; not the one out of reach")
	assert_eq(fire.distracted, 0)
	assert_gt(CombatAssessment.side_of(target).dps, fire.dps, "The whole side counted more")
	var busy = AIScript.new()
	busy.name = Constants.AI_CONTROLLER_NODE_NAME
	target.add_child(busy)
	busy._target_agent = far  # Shooting at someone else
	fire = CombatAssessment.fire_on(hostile, target)
	assert_almost_eq(fire.dps, each * (1.0 + Constants.AI_CHARGE_DISTRACTED_SHARE), 0.01, "Busy elsewhere: a share of its fire")
	assert_eq(fire.distracted, 1)
	busy._target_agent = hostile  # Watching the lancer
	assert_almost_eq(CombatAssessment.fire_on(hostile, target).dps, each * 2.0, 0.01, "On the lancer: all of it")


func test_a_charge_under_way_holds_until_well_past_the_line():
	var target = _make_ship(Vector3(0, 0, -500), "verdant", 1000.0)
	_give_lance(hostile)
	_set_speed(hostile, 200.0, false)
	ai.initialize({"patrol_center": Vector3.ZERO})
	var cost: float = float(hostile.charge_outlook(target).cost)
	var spare: float = float(hostile.hull) - ai._retreat_level() * float(hostile.hull_max)
	var tool = target.get_node("ToolController").get_tool(0)
	tool.damage *= spare * 1.2 / max(cost, 0.001)  # Its guns now cost 1.2 times what it can spare
	assert_false(ai.charge_worth(target), "Not worth starting")
	assert_true(ai.charge_worth(target, Constants.AI_CHARGE_BREAK_MARGIN), "Under way, it goes on")


func test_a_ship_that_outran_a_charge_is_not_charged_again_until_the_wait_is_up_or_it_turns():
	var target = _make_ship(Vector3(0, 0, -1500), "verdant", 1000.0)
	_give_lance(hostile)
	_set_speed(hostile, 200.0, false)
	ai.initialize({"patrol_center": Vector3.ZERO})
	assert_true(ai._charge(target), "Standing: it charges")
	_set_speed(target, 200.0, false)
	target.linear_velocity = Vector3(0, 0, -200)  # Running as fast as it can charge
	assert_false(ai._charge(target), "Outrun: the charge ends")
	target.linear_velocity = Vector3(0, 0, -50)  # Under runner speed for a moment
	assert_false(ai.outruns_charge(target), "No runner now")
	assert_false(ai._charge(target), "but it waits before charging it again")
	target.linear_velocity = Vector3(0, 0, 50)  # Comes at it
	assert_true(ai._charge(target), "A ship coming at it is charged at once")
	ai._stop_in_charge()
	ai._outran_by = target
	ai._outran_left = Constants.AI_CHARGE_OUTRUN_WAIT
	target.linear_velocity = Vector3(0, 0, -50)
	ai._think(Constants.AI_CHARGE_OUTRUN_WAIT + 0.1)
	assert_true(ai._charge(target), "The wait up, it charges again")


# The radio's work lines name what is worked, as the HUD names it.
func test_the_radio_says_what_it_works():
	var rock = load("res://scenes/prefabs/celestial/asteroid.tscn").instance()
	autofree(rock)
	assert_eq(AIScript.work_line(rock), "Working a rock.")
	rock.chunk_derelict = true
	assert_eq(AIScript.work_line(rock), "Working a derelict.")
	var chunk = OreChunkScript.new()
	autofree(chunk)
	assert_eq(AIScript.work_line(chunk), "Stripping ore.")
	chunk.derelict = true
	assert_eq(AIScript.work_line(chunk), "Stripping derelict alloy.")
	var wreck = AgentScript.new()
	autofree(wreck)
	wreck.is_wreck = true
	assert_eq(AIScript.work_line(wreck), "Stripping a wreck.")
	var lance = load("res://src/core/agents/components/loose_lance.gd").new()
	autofree(lance)
	assert_eq(AIScript.work_line(lance), "Recovering a lance.")


func test_xenohive_workers_and_roaming_patrols_roam_while_hive_guards_hold_territory():
	var shares: Dictionary = load("res://src/core/systems/faction_roster.gd").archetype_shares(TemplateDatabase.factions.xenohive)
	assert_gt(float(shares.get("xeno_harvester", 0.0)), 0.0, "Xenohive spawns harvesters")
	assert_gt(float(shares.get("xeno_drone", 0.0)), 0.0)
	var network: Node = load("res://src/scenes/game_world/sector_layout/beacon_network.gd").new()
	add_child_autofree(network)
	var havens := {"territorial": true, "stations": [], "centre": Vector3.ZERO, "radius": 50000.0}

	var guard = _make_ship(Vector3.ZERO, "xenohive", 50.0)
	var guard_ai: Node = AIScript.new()
	guard.add_child(guard_ai)
	guard_ai.initialize({"patrol_center": Vector3.ZERO, "havens": havens, "hive_guard": true})
	assert_false(guard_ai.roams(), "Hive guard fighter stays in territory")
	assert_true(guard_ai._pick_patrol_destination().length() <= float(TemplateDatabase.factions.xenohive.territory) + 1.0)

	var roamer = _make_ship(Vector3.ZERO, "xenohive", 50.0)
	var roamer_ai: Node = AIScript.new()
	roamer.add_child(roamer_ai)
	roamer_ai.initialize({"patrol_center": Vector3.ZERO, "havens": havens, "hive_guard": false})
	assert_true(roamer_ai.roams(), "Roaming xenohive fighter patrols sector beacons")

	var miner = _make_ship(Vector3.ZERO, "xenohive", 50.0)
	_give_lance(miner)
	_set_speed(miner, 200.0, false)
	var miner_tools: Node = miner.get_node("ToolController")
	var laser := UtilityToolTemplate.new()
	var harpoon := UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	miner_tools.set_tools([laser, harpoon])
	var miner_ai: Node = AIScript.new()
	miner.add_child(miner_ai)
	miner_ai.initialize({"patrol_center": Vector3.ZERO, "havens": havens, "hive_guard": true, "behavior": {"prospect": 1.0}})
	assert_true(miner_ai.roams(), "Xenohive prospector always roams to mine")

	var scav = _make_ship(Vector3.ZERO, "xenohive", 50.0)
	scav.get_node("ToolController").set_tools([harpoon])
	var scav_ai: Node = AIScript.new()
	scav.add_child(scav_ai)
	scav_ai.initialize({"patrol_center": Vector3.ZERO, "havens": havens, "hive_guard": true})
	assert_true(scav_ai.roams(), "Xenohive scavenger always roams to scavenge")


func test_xenohive_ignores_bounties_outside_territory():
	var Bounty = load("res://src/core/systems/bounty.gd")
	var xeno = _make_ship(Vector3(10000, 0, 0), "xenohive", 50.0)
	var wanted = _make_ship(Vector3(10500, 0, 0), "verdant", 50.0)
	wanted.bounties = {"violet": 5000.0}
	assert_false(Bounty.is_worth_hunting(xeno, wanted), "no_standing xenohive ignores human bounties")
	assert_false(xeno.is_enemy_of(wanted), "Roaming xenohive stays neutral outside hive territory")


func test_unarmed_ship_never_engages_assists_or_hesitates_on_attack():
	var unarmed = _make_ship(Vector3.ZERO, "freeport", 50.0)
	unarmed.get_node("ToolController").set_tools([])
	var ally = _make_ship(Vector3(100, 0, 0), "freeport", 50.0)
	var enemy = _make_ship(Vector3(200, 0, 0), "raiders", 50.0)
	var unarmed_ai: Node = AIScript.new()
	unarmed.add_child(unarmed_ai)
	unarmed_ai.initialize({"patrol_center": Vector3.ZERO})

	assert_eq(unarmed_ai.desire_against(enemy), 0.0, "Unarmed ship has zero combat desire even with armed allies nearby")
	assert_null(unarmed_ai.scan_for_target(), "Unarmed ship never picks a combat target")
	unarmed_ai._assist(ally, enemy)
	assert_eq(unarmed_ai.get_state(), AIScript.AIState.PATROL, "Unarmed ship does not assist in combat")
	assert_false(unarmed_ai.has_pending_decision(), "Unarmed ship does not hesitate to assist")
	unarmed_ai._react_to_attack(enemy)
	assert_eq(unarmed_ai.get_state(), AIScript.AIState.FLEE, "Unarmed ship flees immediately when attacked")


func test_roam_beacons_allows_non_haven_ships_to_roam():
	var network: Node = load("res://src/scenes/game_world/sector_layout/beacon_network.gd").new()
	add_child_autofree(network)
	var roamer = _make_ship(Vector3.ZERO, "freeport", 50.0)
	var roamer_ai: Node = AIScript.new()
	roamer.add_child(roamer_ai)
	roamer_ai.initialize({"patrol_center": Vector3.ZERO, "roam_beacons": true})
	assert_true(roamer_ai.roams(), "Non-haven traveller with roam_beacons roams sector beacons")

	var stationary = _make_ship(Vector3(50, 0, 0), "freeport", 50.0)
	var stationary_ai: Node = AIScript.new()
	stationary.add_child(stationary_ai)
	stationary_ai.initialize({"patrol_center": Vector3.ZERO, "roam_beacons": false})
	assert_false(stationary_ai.roams(), "Non-haven ship without roam_beacons stays at patrol centre")


func test_bounty_claim_and_flee_destination_radio_lines():
	watch_signals(EventBus)
	var hunter = _make_ship(Vector3.ZERO, "syndicate", 50.0)
	var hunter_ai: Node = AIScript.new()
	hunter.add_child(hunter_ai)
	hunter_ai.initialize({"patrol_center": Vector3.ZERO})

	var wanted = _make_ship(Vector3(500, 0, 0), "raiders", 50.0)
	wanted.bounties = {"freeport": 100000.0}
	hunter_ai._target_agent = wanted
	hunter_ai._provoked = false
	hunter_ai._change_state(AIScript.AIState.COMBAT)
	assert_signal_emitted(EventBus, "radio_message")
	var combat_line: Array = get_signal_parameters(EventBus, "radio_message")
	assert_string_contains(combat_line[1], "Claiming bounty on")

	var station_script := GDScript.new()
	station_script.source_code = "extends Spatial\nvar faction := \"syndicate\"\nvar location_name := \"Syndicate Den\"\nfunc get_undock_position() -> Vector3: return global_transform.origin\n"
	station_script.reload()
	var station := Spatial.new()
	station.set_script(station_script)
	station.add_to_group("faction_station")
	station.global_transform.origin = Vector3(-5000, 0, 0)
	add_child_autofree(station)

	var saved_zone = GlobalRefs.current_zone
	GlobalRefs.current_zone = null
	var runner = _make_ship(Vector3(100, 0, 0), "syndicate", 50.0)
	var runner_ai: Node = AIScript.new()
	runner.add_child(runner_ai)
	runner_ai.initialize({"patrol_center": Vector3.ZERO})
	runner_ai._target_agent = wanted
	runner_ai._change_state(AIScript.AIState.FLEE)
	var flee_line: Array = get_signal_parameters(EventBus, "radio_message")
	assert_string_contains(flee_line[1], "Fleeing to")
	GlobalRefs.current_zone = saved_zone


func test_explicit_trade_job_override_remains_trader_with_harpoon():
	var ship = _make_ship(Vector3.ZERO, "syndicate", 50.0)
	var harpoon := UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	ship.get_node("ToolController").set_tools([harpoon])
	var trade_ai: Node = AIScript.new()
	ship.add_child(trade_ai)
	trade_ai.initialize({"patrol_center": Vector3.ZERO, "havens": {"stations": []}, "job_override": "trade"})
	assert_true(trade_ai.is_trader(), "Explicit trade job stays a trader even with a harpoon")


func test_prospector_stays_worker_when_out_of_lances():
	var Wages = load("res://src/core/systems/wages.gd")
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	var lance = _give_lance(hostile)
	_set_speed(hostile, 200.0, false)
	var laser := UtilityToolTemplate.new()
	laser.tool_type = "laser"
	var harpoon := UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	hostile.get_node("ToolController").set_tools([laser, harpoon])
	ai.initialize({"patrol_center": Vector3.ZERO, "behavior": {"prospect": 1.0}})
	lance.nails = 0
	assert_true(ai.is_prospector(), "Miner out of lances is still a prospector")
	assert_false(ai.can_mine(), "Miner out of lances cannot mine until lance is recovered")
	assert_true(Wages.is_worker(hostile), "Miner out of lances remains a worker (no fighter hire/wing options)")


func test_salvage_does_not_reposition_for_loose_lance_in_asteroid():
	var lance = _give_lance(hostile)
	_set_speed(hostile, 200.0, false)
	hostile.power_max = 100.0
	hostile.power = 100.0
	hostile.fit_stats = {"sensor_strength": 10.0}
	var blocker := StaticBody.new()
	blocker.add_to_group("asteroid")
	var shape := CollisionShape.new()
	var sphere := SphereShape.new()
	sphere.radius = 25.0
	shape.shape = sphere
	blocker.add_child(shape)
	add_child_autofree(blocker)
	blocker.global_transform.origin = Vector3(0, 0, -60)

	var loose = lance.drop_lance(Vector3(0, 0, -140), Vector3.ZERO)
	lance.nails = 0
	autofree(loose)
	var harpoon := UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	var tools = hostile.get_node("ToolController")
	tools.set_tools([tools.get_tool(0), harpoon])
	ai._target_agent = loose
	ai._change_state(AIScript.AIState.SALVAGE)
	ai._scan_timer = 10.0
	yield(get_tree(), "physics_frame")
	ai._process_salvage()
	assert_false(ai._salvage_repositioning, "LooseLance in asteroid does not trigger rock_in_the_way orbiting")
	assert_true(tools.is_active(1), "Harpoon stays active to pull the lance out")


func test_job_and_worker_classification_is_hardened():
	_give_lance(hostile)
	_set_speed(hostile, 200.0, false)
	var laser := UtilityToolTemplate.new()
	laser.tool_type = "laser"
	var harpoon := UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	hostile.get_node("ToolController").set_tools([laser, harpoon])
	ai.initialize({"patrol_center": Vector3.ZERO, "job_override": "scavenge", "behavior": {"prospect": 1.0}})
	assert_false(ai.is_prospector(), "Explicit scavenge job overrides prospect gene")
	assert_true(ai.is_worker(), "Scavenge job is a worker")
	assert_eq(ai.get_job(), "scavenge")

	var unarmed_patrol = _make_ship(Vector3.ZERO, "violet", 50.0)
	unarmed_patrol.ship_template.default_role = "patrol"
	unarmed_patrol.get_node("ToolController").set_tools([])
	var patrol_ai: Node = AIScript.new()
	unarmed_patrol.add_child(patrol_ai)
	patrol_ai.initialize({"patrol_center": Vector3.ZERO})
	assert_false(patrol_ai.is_worker(), "Patrol hull without weapons is not misclassified as a worker")

	var unarmed_trader = _make_ship(Vector3.ZERO, "violet", 50.0)
	unarmed_trader.ship_template.default_role = "trade"
	unarmed_trader.get_node("ToolController").set_tools([])
	var trader_ai: Node = AIScript.new()
	unarmed_trader.add_child(trader_ai)
	trader_ai.initialize({"patrol_center": Vector3.ZERO})
	assert_eq(trader_ai.get_job(), "trade", "Trade hull keeps trade job instead of falling back to scavenge")
	assert_true(trader_ai.is_worker(), "Trade hull is a worker")


class SubcapFakeShip extends RigidBody:
	var faction: String = ""
	var is_wreck: bool = false
	var ship_template = null
	var dps: float = 0.0

	func get_damage_per_second() -> float:
		return dps


class SubcapFakeAI extends Node:
	var trader_flag: bool = false
	var prospector_flag: bool = false

	func is_trader() -> bool:
		return trader_flag

	func is_prospector() -> bool:
		return prospector_flag


func _make_subcap_ship(p_faction: String, mass: float, p_dps: float, p_trader: bool, p_prospector: bool, pos: Vector3) -> SubcapFakeShip:
	var ship := SubcapFakeShip.new()
	ship.faction = p_faction
	ship.dps = p_dps
	ship.translation = pos
	var tpl := ShipTemplate.new()
	tpl.mass = mass
	ship.ship_template = tpl
	var ai := SubcapFakeAI.new()
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	ai.trader_flag = p_trader
	ai.prospector_flag = p_prospector
	ship.add_child(ai)
	ship.add_to_group("agent_body")
	if mass >= 7.0 * Constants.LAW_SHIP_REF_MASS:
		ship.add_to_group("subcapital")
	add_child_autofree(ship)
	return ship


func test_subcapital_leader_selection_prefers_mass_and_filters_roles():
	var sub_mass: float = 14.0 * Constants.LAW_SHIP_REF_MASS
	var light_mass: float = 0.6 * Constants.LAW_SHIP_REF_MASS

	var v_combat_sub := _make_subcap_ship("verdant", sub_mass, 50.0, false, false, Vector3(100, 0, 0))
	var v_trader_sub := _make_subcap_ship("verdant", sub_mass, 10.0, true, false, Vector3(200, 0, 0))
	var v_miner_sub := _make_subcap_ship("verdant", sub_mass, 10.0, false, true, Vector3(300, 0, 0))
	var x_combat_sub := _make_subcap_ship("violet", sub_mass, 50.0, false, false, Vector3(10, 0, 0))

	var follower := _make_subcap_ship("verdant", light_mass, 10.0, false, false, Vector3.ZERO)
	var ctrl := AIScript.new()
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
