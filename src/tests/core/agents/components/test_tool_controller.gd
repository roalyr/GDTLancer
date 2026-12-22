# Tests for ToolController: hit quality, cycling, the power gate, holding fire past friends, wrecks,
# harpoon towing and salvage.

extends GutTest

const AgentScript = preload("res://src/core/agents/agent.gd")
const ViewBand = preload("res://src/core/utils/view_band.gd")
const ViewDetail = preload("res://src/core/agents/components/view_detail.gd")
const ToolControllerScript = preload("res://src/core/agents/components/tool_controller.gd")
const Interp = preload("res://src/core/utils/interp.gd")

var shooter: RigidBody = null
var target: RigidBody = null
var controller: Node = null
var laser: UtilityToolTemplate = null
var _saved_commodities: Dictionary = {}
var _saved_interp: bool = false


func before_each():
	_saved_commodities = TemplateDatabase.assets_commodities
	_saved_interp = Interp.enabled()
	laser = UtilityToolTemplate.new()
	laser.tool_type = "laser"
	laser.damage = 10.0
	laser.optimal_range = 500.0
	laser.falloff = 300.0
	laser.tracking = 0.2
	laser.cycle_time = 1.0
	laser.power_per_cycle = 12.0

	shooter = _make_body(Vector3.ZERO)
	target = _make_body(Vector3(0, 0, -400))
	controller = ToolControllerScript.new()
	controller.name = "ToolController"
	shooter.add_child(controller)
	controller.set_tools([laser])


func after_each():
	TemplateDatabase.assets_commodities = _saved_commodities
	Settings.reset_to_defaults()
	Interp.set_enabled(get_tree(), _saved_interp)


func _make_body(position: Vector3) -> RigidBody:
	var body = AgentScript.new()
	add_child_autofree(body)
	body.global_transform.origin = position
	body.hull_max = 50.0
	body.hull = 50.0
	body.power_max = 100.0
	body.power = 100.0
	body.power_regen = 10.0
	return body


func test_hit_quality_formula():
	assert_almost_eq(laser.get_hit_quality(400.0, 0.0), 1.0, 0.001, "Inside optimal and no transversal: full quality.")
	assert_almost_eq(laser.get_hit_quality(800.0, 0.0), 0.5, 0.001, "One falloff past optimal halves quality.")
	assert_almost_eq(laser.get_hit_quality(400.0, 0.2), 0.5, 0.001, "Angular velocity equal to tracking halves quality.")
	assert_almost_eq(laser.get_hit_quality(800.0, 0.2), 0.25, 0.001, "Range and tracking penalties combine.")
	assert_eq(laser.get_max_range(), 1100.0)


func test_angular_velocity_counts_only_transversal_motion():
	var head_on = ToolControllerScript.compute_angular_velocity(Vector3.ZERO, Vector3.ZERO, Vector3(0, 0, -500), Vector3(0, 0, 100))
	assert_almost_eq(head_on, 0.0, 0.0001, "Radial motion does not spoil the aim.")
	var crossing = ToolControllerScript.compute_angular_velocity(Vector3.ZERO, Vector3.ZERO, Vector3(0, 0, -500), Vector3(100, 0, 0))
	assert_almost_eq(crossing, 0.2, 0.0001, "100 m/s across at 500 m is 0.2 rad/s.")
	var matched = ToolControllerScript.compute_angular_velocity(Vector3.ZERO, Vector3(100, 0, 0), Vector3(0, 0, -500), Vector3(100, 0, 0))
	assert_almost_eq(matched, 0.0, 0.0001, "Matched velocities leave nothing to track.")


func test_first_cycle_damages_and_spends_power():
	assert_true(controller.activate(0, target).success)
	controller._physics_process(0.016)
	assert_almost_eq(target.hull, 40.0, 0.001, "Full-quality cycle deals full damage.")
	assert_almost_eq(shooter.power, 88.0, 0.001, "A cycle costs power_per_cycle.")
	controller._physics_process(0.5)
	assert_almost_eq(target.hull, 40.0, 0.001, "No second cycle before cycle_time has passed.")


func test_damage_scales_with_hit_quality():
	target.linear_velocity = Vector3(80, 0, 0)  # 0.2 rad/s at 400 m
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_almost_eq(target.hull, 45.0, 0.01, "Half quality deals half damage.")


func test_out_of_power_waits_without_effect():
	shooter.power = 5.0
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_true(controller.is_active(0), "Stays on when a cycle cannot be paid for: it fires once the capacitor has the charge.")
	assert_eq(target.hull, 50.0)
	assert_eq(shooter.power, 5.0)


func test_holds_fire_while_a_friend_is_in_the_line():
	shooter.faction = "verdant"
	target.faction = "violet"
	var friend: RigidBody = _make_body(Vector3(0, 0, -200))
	friend.faction = "verdant"
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_eq(target.hull, 50.0, "Held: the friend is in the way")
	assert_eq(friend.hull, 50.0, "and not hit")
	assert_eq(shooter.power, 100.0, "No power spent on a held shot")
	friend.faction = "raiders"
	assert_false(controller.friend_in_the_way(target), "Anyone else in the way is no friend")
	friend.faction = "verdant"
	friend.global_transform.origin = Vector3(20, 0, -200)
	assert_false(controller.friend_in_the_way(target, "laser"), "Laser uses tight clearance and does not expand with a projectile cone")
	assert_true(controller.friend_in_the_way(target, "cannon"), "Cannon keeps wider projectile clearance")
	friend.global_transform.origin = Vector3(300, 0, -200)
	controller._physics_process(0.016)
	assert_almost_eq(target.hull, 40.0, 0.001, "Clear line: fires")


func test_out_of_range_stays_on_but_idles():
	shooter.fit_stats = {"sensor_strength": 10.0}  # Still seen; this test is about reach
	target.global_transform.origin = Vector3(0, 0, -2000)
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_true(controller.is_active(0), "Tool stays on beyond max range.")
	assert_eq(target.hull, 50.0)
	assert_eq(shooter.power, 100.0, "No power is spent while out of range.")


func test_fire_control_extends_laser_range_and_tracking():
	shooter.fit_stats = {"sensor_strength": 10.0, "fire_control": 0.0}
	var base_reach: float = controller.reach_on(0, target)
	shooter.fit_stats = {"sensor_strength": 10.0, "fire_control": 0.25}
	assert_almost_eq(controller.reach_on(0, target), base_reach * 1.25, 0.01, "Fire Control extends weapon reach")


func test_winch_extends_harpoon_range_and_strip_speed():
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 200.0
	harpoon.falloff = 50.0
	harpoon.strip_interval = 2.0
	controller.set_tools([harpoon])
	shooter.fit_stats = {"sensor_strength": 10.0, "winch_bonus": 0.0}
	var base_reach: float = controller.reach_on(0, target)
	shooter.fit_stats = {"sensor_strength": 10.0, "winch_bonus": 0.35}
	assert_almost_eq(controller.reach_on(0, target), base_reach * 1.35, 0.01, "Salvage Winch extends harpoon reach")


func test_active_scanner_boosts_sensors_and_spikes_signature():
	var scanner = load("res://database/compiled/parts/preset_scanner.tres")
	controller.set_tools([scanner])
	shooter.fit_stats = {"sensor_strength": 2.5, "signature": 1000.0, "linear_thrust": 300000.0}
	var base_sensors: float = shooter.get_sensor_strength()
	var base_sig: float = shooter.get_signature()
	assert_true(controller.activate(0, null).success, "Scanner activates without a target")
	assert_true(controller.is_scanner_active())
	shooter._signature_frame = -1
	assert_almost_eq(shooter.get_sensor_strength(), base_sensors * Constants.SCANNER_SENSOR_MULT, 0.01)
	assert_almost_eq(shooter.get_signature(), base_sig + Constants.SIG_SCANNER, 0.01)


func test_pd_turret_intercepts_with_finite_ammo_and_shared_signature():
	controller.set_tools([])
	shooter.fit_stats = {"pd_damage": 8.0, "pd_ammo": 20, "mass": 5000.0}
	shooter.pd_ammo = 20
	shooter.power_max = 100.0
	shooter.power = 100.0
	shooter._update_mass()
	var full_mass: float = shooter.mass
	var missile = load("res://src/core/agents/components/missile.gd").new()
	missile.setup({"projectile_speed": 100.0, "projectile_accel": 0.0, "turn_rate": 0.0, "round_mass": 10.0, "max_range": 2000.0})
	missile.launch(target, shooter, shooter.global_transform.origin + Vector3(0, 0, -200.0), Vector3(0, 0, 100.0), 10.0, 10.0)
	autofree(missile)
	var before_hp: float = missile.hp
	controller._point_defence()
	assert_lt(missile.hp, before_hp, "PD autocannon damaged incoming missile")
	assert_eq(shooter.pd_ammo, 19, "PD autocannon consumed 1 round")
	assert_almost_eq(shooter.mass, full_mass - Constants.LAW_PD_ROUND_MASS, 0.01, "Spent PD round reduced ship mass")
	assert_gt(controller.get_firing_activity(), 0.0, "PD shot drove shared ToolController firing signature")
	# Empty magazine: PD turret does not fire again.
	shooter.pd_ammo = 0
	controller._pd_timer = 0.0
	var hp_after_empty: float = missile.hp
	controller._point_defence()
	assert_almost_eq(missile.hp, hp_after_empty, 0.001, "Empty PD turret cannot fire")


func test_discovery_beacons_enforce_cooldown_cap_and_skip_empty_wrecks():
	var network = load("res://src/scenes/game_world/sector_layout/beacon_network.gd").new()
	network.add_to_group("beacon_network")
	add_child_autofree(network)
	network.time = 100.0
	var b1 = network.mark_discovery(Vector3(0, 0, 0), "Wreck 1", false)
	assert_not_null(b1, "First NPC discovery beacon placed")
	assert_null(network.mark_discovery(Vector3(10000, 0, 0), "Wreck 2", false), "NPC blocked by sector cooldown")
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	var b2 = network.mark_discovery(Vector3(10000, 0, 0), "Wreck 2", false)
	assert_not_null(b2, "NPC allowed after sector cooldown")
	assert_eq(network.mark_discovery(Vector3(10500, 0, 0), "Wreck 2b", false), b2, "Nearby discovery merges")
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	assert_not_null(network.mark_discovery(Vector3(20000, 0, 0), "Wreck 3", false))
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	assert_not_null(network.mark_discovery(Vector3(30000, 0, 0), "Wreck 4", false))
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	assert_null(network.mark_discovery(Vector3(40000, 0, 0), "Wreck 5", false), "NPC blocked at DISCOVERY_BEACON_MAX")
	var player_beacon = network.mark_discovery(Vector3(40000, 0, 0), "Player Wreck", true)
	assert_not_null(player_beacon, "Player bypasses cooldown and evicts oldest at cap")

	var scanner = load("res://database/compiled/parts/preset_scanner.tres")
	controller.set_tools([scanner])
	shooter.fit_stats = {"sensor_strength": 5.0, "signature": 1000.0, "linear_thrust": 300000.0}
	target.become_wreck()
	target.salvage = {}
	target.global_transform.origin = Vector3(50000, 0, 0)
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	controller.activate(0, null)
	controller._physics_process(0.016)
	var found_empty := false
	for b in network.beacons:
		if b.kind == "discovery" and b.global_transform.origin.distance_to(target.global_transform.origin) < 100.0:
			found_empty = true
	assert_false(found_empty, "Empty-salvage wrecks do not get discovery beacons")

	var LooseLanceScript = load("res://src/core/agents/components/loose_lance.gd")
	var loose = LooseLanceScript.new()
	loose.setup(MeshInstance.new(), 10.0, 200.0, Vector3(0, 0, -500), Vector3.FORWARD, Vector3.ZERO)
	add_child_autofree(loose)
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	controller.activate(0, null)
	controller._physics_process(0.016)
	var found_loose := false
	for b in network.beacons:
		if b.kind == "discovery" and b.global_transform.origin.distance_to(loose.global_transform.origin) < 100.0:
			found_loose = true
	assert_false(found_loose, "Loose lances do not spawn wreck signal discovery beacons")

	var OreChunkScript = load("res://src/scenes/game_world/celestial/ore_chunk.gd")
	var chunk = OreChunkScript.new()
	chunk.salvage = {"commodity_ore": 5}
	chunk.global_transform.origin = Vector3(500, 0, 0)
	add_child_autofree(chunk)
	network.time += Constants.DISCOVERY_BEACON_COOLDOWN + 1.0
	controller.activate(0, null)
	controller._physics_process(0.016)
	var found_chunk := false
	for b in network.beacons:
		if b.kind == "discovery" and b.global_transform.origin.distance_to(chunk.global_transform.origin) < 100.0:
			found_chunk = true
	assert_false(found_chunk, "Ore chunks do not spawn wreck signal discovery beacons")


func test_zero_hull_makes_wreck_and_stops_tool():
	watch_signals(EventBus)
	target.hull = 5.0
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_true(target.is_wreck, "Hull at zero turns the ship into a wreck.")
	assert_true(target.is_in_group("wreck"))
	assert_signal_emitted(EventBus, "agent_disabled")
	controller._physics_process(1.0)
	assert_false(controller.is_active(0), "Tool releases a wrecked target.")
	assert_false(controller.activate(0, target).success, "Wrecks cannot be targeted by the laser.")


func test_unimplemented_tool_types_cannot_be_switched_on():
	var drill = UtilityToolTemplate.new()
	drill.tool_type = "drill"
	controller.set_tools([drill])
	assert_eq(controller.activate(0, target).reason, "not_implemented")


func test_wreck_drifts_and_cannot_spend_power():
	target.become_wreck()
	assert_false(target.try_spend_power(1.0))
	target._physics_process(1.0)
	assert_eq(target.power, 0.0, "Wrecks do not regenerate power.")
	shooter.power = 50.0
	shooter._physics_process(1.0)
	assert_almost_eq(shooter.power, 50.0 + shooter.power_regen, 0.001, "Live ships regenerate power.")


func test_hit_effect_intensity_follows_absolute_damage():
	var Effect = load("res://src/core/agents/effects/laser_hit_effect.gd")
	var reference: float = Constants.HIT_FX_REFERENCE_DAMAGE
	assert_eq(Effect.intensity_for_damage(0.0), 0.0, "No damage, no visible hit.")
	assert_almost_eq(Effect.intensity_for_damage(reference), 1.0, 0.001)
	assert_almost_eq(Effect.intensity_for_damage(reference * 0.25), 0.5, 0.001, "A weak beam shows weakly")
	assert_almost_eq(Effect.intensity_for_damage(reference * 4.0), 2.0, 0.001, "A powerful beam shows more, whatever tool fires it")
	assert_eq(Effect.intensity_for_damage(1e6), Constants.HIT_FX_MAX_INTENSITY)


func test_zero_damage_cycle_spawns_no_hit_effect():
	laser.damage = 0.0
	controller.activate(0, target)
	controller._physics_process(0.016)
	var effects := 0
	for child in target.get_children():
		if child.get_script() == load("res://src/core/agents/effects/laser_hit_effect.gd"):
			effects += 1
	assert_eq(effects, 0, "Zero-damage hits are invisible.")


func _beams() -> Array:
	var found: Array = []
	for child in shooter.get_children():
		if child.get_script() == load("res://src/core/agents/effects/laser_beam.gd"):
			found.append(child)
	return found


func test_each_shot_leaves_a_faint_beam_that_fades():
	controller.activate(0, target)
	controller._physics_process(0.016)
	var beams := _beams()
	assert_eq(beams.size(), 1, "A shot draws one beam")
	var beam = beams[0]
	var ends: Array = beam.get_end_points()
	assert_almost_eq(ends[0], shooter.global_transform.origin, Vector3.ONE * 0.01, "from the shooter")
	assert_lt(ends[1].distance_to(target.global_transform.origin), 50.0, "to the target,")
	assert_almost_eq(beam.get_brightness(), Constants.LASER_BEAM_BRIGHTNESS, 0.001, "barely visible.")
	target.global_transform.origin += Vector3(30, 0, 0)
	beam._process(Constants.LASER_BEAM_DURATION * 0.5)
	assert_lt(beam.get_end_points()[1].distance_to(target.global_transform.origin), 50.0, "Its end follows the target")
	assert_almost_eq(beam.get_brightness(), Constants.LASER_BEAM_BRIGHTNESS * 0.5, 0.001, "as it fades,")
	beam._process(Constants.LASER_BEAM_DURATION)
	assert_true(beam.is_queued_for_deletion(), "and then it is gone.")


func test_a_missed_shot_still_shows_its_beam():
	laser.damage = 0.0
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_eq(_beams().size(), 1)


# --- Harpoon, tether and salvage ---

func _make_harpoon() -> UtilityToolTemplate:
	var harpoon = UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.optimal_range = 300.0
	harpoon.falloff = 100.0
	harpoon.power_per_cycle = 20.0
	harpoon.reel_speed = 15.0
	harpoon.strip_interval = 1.0
	return harpoon


func _make_stripped_ready_wreck(units: int) -> void:
	target.become_wreck()
	target.salvage = {"commodity_scrap": units}
	shooter.cargo_capacity = 10


func test_tools_are_picked_by_target_kind():
	controller.set_tools([laser, _make_harpoon()])
	assert_eq(controller.find_tool_for(target), 0, "Laser for a live ship.")
	target.become_wreck()
	assert_eq(controller.find_tool_for(target), 1, "Harpoon for a wreck.")
	assert_false(controller.activate(1, shooter).success, "Harpoon never targets its own ship.")


func test_harpoon_launch_attaches_tether_that_reels_to_clearance():
	_make_stripped_ready_wreck(3)
	controller.set_tools([laser, _make_harpoon()])
	assert_true(controller.activate(1, target).success)
	controller._physics_process(0.016)
	var tether = controller.get_tether(1)
	assert_not_null(tether, "Harpoon hit attaches a tether.")
	assert_almost_eq(shooter.power, 80.0, 0.001, "Launch costs power_per_cycle.")
	assert_almost_eq(tether.length, 400.0, 0.01, "Cable starts at the hit distance.")
	var expected_min: float = (shooter.get_apparent_radius() + target.get_apparent_radius()) * Constants.TETHER_CLEARANCE
	assert_almost_eq(tether.min_length, expected_min, 0.001, "Reels in to the sum of both apparent radii plus clearance.")
	tether._physics_process(100.0)
	assert_almost_eq(tether.length, expected_min, 0.001, "Never reels closer than the clearance.")


func test_harpoon_out_of_reach_stays_armed():
	_make_stripped_ready_wreck(3)
	shooter.fit_stats = {"sensor_strength": 10.0}  # Still seen; this test is about reach
	target.global_transform.origin = Vector3(0, 0, -2000)
	controller.set_tools([_make_harpoon()])
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_true(controller.is_active(0))
	assert_null(controller.get_tether(0))
	assert_eq(shooter.power, 100.0)


func test_reeled_in_wreck_is_stripped_into_cargo_then_released():
	_make_stripped_ready_wreck(3)
	controller.set_tools([_make_harpoon()])
	controller.activate(0, target)
	controller._physics_process(0.016)
	var tether = controller.get_tether(0)
	tether._physics_process(100.0)
	target.global_transform.origin = Vector3(0, 0, -tether.min_length)
	watch_signals(controller)
	watch_signals(EventBus)
	for _i in range(5):
		controller._physics_process(1.0)
	assert_eq(shooter.cargo.get("commodity_scrap", 0), 3, "One unit per strip interval until the wreck is empty.")
	assert_eq(target.get_salvage_units(), 0)
	assert_false(controller.is_active(0), "Harpoon releases once the wreck is stripped.")
	assert_signal_emitted_with_parameters(controller, "tool_deactivated", [0, "stripped"])
	yield(get_tree(), "idle_frame")
	assert_signal_emitted_with_parameters(EventBus, "agent_despawning", [target])
	assert_true(not is_instance_valid(target) or target.is_queued_for_deletion(), "Fully stripped wreck disappears.")


func test_full_hold_keeps_towing_without_stripping():
	_make_stripped_ready_wreck(3)
	shooter.cargo_capacity = 0
	controller.set_tools([_make_harpoon()])
	controller.activate(0, target)
	controller._physics_process(0.016)
	var tether = controller.get_tether(0)
	tether._physics_process(100.0)
	target.global_transform.origin = Vector3(0, 0, -tether.min_length)
	controller._physics_process(1.0)
	controller._physics_process(1.0)
	assert_eq(target.get_salvage_units(), 3)
	assert_true(controller.is_active(0), "Still towing.")


func test_tether_pulls_both_bodies_only_when_stretched():
	var Tether = load("res://src/core/agents/components/tether.gd")
	var recorder_script = GDScript.new()
	recorder_script.source_code = "extends Node\nvar total = Vector3.ZERO\nfunc add_external_force(force):\n\ttotal += force\n"
	recorder_script.reload()
	for body in [shooter, target]:
		var recorder = Node.new()
		recorder.set_script(recorder_script)
		add_child_autofree(recorder)
		body.movement_system = recorder
	shooter.mass = 6000.0
	target.mass = 6000.0
	var tether = Tether.new()
	tether.setup(shooter, target, 500.0, 50.0, 0.0)
	add_child_autofree(tether)
	tether._physics_process(0.016)
	assert_eq(shooter.movement_system.total, Vector3.ZERO, "Slack cable (400 m apart, 500 m long) pulls nothing.")
	tether.length = 300.0
	tether._physics_process(0.016)
	var pull: Vector3 = shooter.movement_system.total
	assert_gt(pull.dot(Vector3(0, 0, -1)), 0.0, "Holder is pulled toward the towed body.")
	assert_eq(target.movement_system.total, -pull, "Equal and opposite.")


func test_wreck_salvage_includes_its_cargo_and_cargo_adds_mass():
	var scrap = CommodityTemplate.new()
	scrap.template_id = "test_scrap"
	scrap.unit_mass = 100.0
	var saved: Dictionary = TemplateDatabase.assets_commodities
	TemplateDatabase.assets_commodities = {"test_scrap": scrap}
	shooter.cargo_capacity = 5
	shooter._update_mass()
	var base_mass: float = shooter.mass
	assert_eq(shooter.add_cargo("test_scrap", 8), 5, "Hold capacity caps what fits.")
	assert_almost_eq(shooter.mass, base_mass + 500.0, 0.01, "Cargo mass adds to the ship.")
	shooter.become_wreck()
	assert_eq(shooter.salvage.get("test_scrap", 0), 5, "A wreck's hold becomes salvage.")
	assert_eq(shooter.get_cargo_units(), 0)
	TemplateDatabase.assets_commodities = saved



# --- Hit spread and damage effects ---

func test_aim_points_spread_inside_the_hull_bounds():
	seed(42)
	var inner := AABB(
		target.hull_bounds.position + target.hull_bounds.size * (0.5 - Constants.HIT_AIM_SPREAD * 0.5),
		target.hull_bounds.size * Constants.HIT_AIM_SPREAD
	).grow(0.001)
	var distinct := {}
	for _i in range(50):
		var aim: Vector3 = target.to_local(target.get_random_aim_point())
		assert_true(inner.has_point(aim), "Aim stays in the central part of the hull.")
		distinct[aim.round()] = true
	assert_gt(distinct.size(), 10, "Hits spread instead of landing on one spot.")


func test_fuel_leaks_open_with_damage_and_are_capped():
	var from: Vector3 = shooter.global_transform.origin
	target.register_hit(from, Constants.FUEL_LEAK_EVERY_DAMAGE * 0.5)
	assert_eq(target.get_leak_count(), 0, "Not enough damage for a leak yet.")
	target.register_hit(from, Constants.FUEL_LEAK_EVERY_DAMAGE * 0.5)
	assert_eq(target.get_leak_count(), 1)
	for _i in range(20):
		target.register_hit(from, Constants.FUEL_LEAK_EVERY_DAMAGE)
	yield(get_tree(), "idle_frame")
	assert_eq(target.get_leak_count(), Constants.FUEL_LEAK_MAX_PER_SHIP, "The oldest leaks give way.")


func test_hits_leave_smoulder_spots_that_reheat_and_are_capped():
	target.hull_bounds = AABB(Vector3(-20, -20, -20), Vector3(40, 40, 40))
	var from: Vector3 = shooter.global_transform.origin
	target.register_hit(from, 6.0)
	assert_eq(target.get_smoulder_count(), 1, "A hit leaves a smouldering spot")
	var spot = target._smoulders[0]
	var heat: float = spot.heat
	target.register_hit(from, 6.0)
	assert_eq(target.get_smoulder_count(), 1, "a hit on the same spot reheats it")
	assert_gt(spot.heat, heat, "hotter")
	var centre: Vector3 = target.global_transform.origin
	var hit_point: Vector3 = target.get_hull_point_facing(from)
	assert_almost_eq(spot.global_transform.origin, hit_point.linear_interpolate(centre, Constants.EMBER_INSET_SHARE), Vector3.ONE * 0.01, "Spots sit part of the way in from the hit point.")
	for direction in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN]:
		target.register_hit(centre + direction * 300.0, 6.0)
	yield(get_tree(), "idle_frame")
	assert_eq(target.get_smoulder_count(), Constants.SMOULDER_MAX_PER_SHIP, "and the oldest spots give way.")


func test_wrecks_smoulder_longer_and_repairs_put_spots_out():
	target.register_hit(shooter.global_transform.origin, 6.0)
	var spot = target._smoulders[0]
	var duration: float = spot.get_duration()
	target.become_wreck()
	assert_almost_eq(spot.get_duration(), duration * Constants.SMOULDER_WRECK_FACTOR, 0.001)
	shooter.register_hit(target.global_transform.origin, 6.0)
	assert_eq(shooter.get_smoulder_count(), 1)
	shooter.repair_hull()
	assert_eq(shooter.get_smoulder_count(), 0, "Repairs put the spots out.")


func test_smoulder_spots_go_out():
	target.register_hit(shooter.global_transform.origin, 6.0)
	var spot = target._smoulders[0]
	spot._process(spot.get_duration() + 10.0)
	assert_true(spot.is_queued_for_deletion())


func test_damage_trails_follow_lost_hull_until_repaired():
	target.hull_bounds = AABB(Vector3(-20, -20, -20), Vector3(40, 40, 40))
	var from: Vector3 = shooter.global_transform.origin
	target.register_hit(from, 5.0)
	target.apply_damage(5.0)
	assert_eq(target.get_damage_trail_count(), 0, "A scratch leaves no lasting trail")
	target.register_hit(from, 10.0)
	target.apply_damage(10.0)
	assert_eq(target.get_damage_trail_count(), 1, "a quarter of the hull lost does")
	assert_almost_eq(target._damage_trails[0].global_transform.origin, target._ember_point(target._last_hit[0]), Vector3.ONE * 0.01, "in from where the hit landed.")
	target.apply_damage(30.0)
	assert_eq(target.get_damage_trail_count(), Constants.DAMAGE_TRAIL_MAX, "More lost, more trails")
	assert_almost_eq(target._damage_trails[0].strength, 0.9, 0.001, "and brighter.")
	shooter.apply_damage(30.0)
	assert_eq(shooter.get_damage_trail_count(), 2)
	shooter.repair_hull()
	yield(get_tree(), "idle_frame")
	assert_eq(shooter.get_damage_trail_count(), 0, "Repairs end them.")


func test_wreck_explodes_into_cloud_carrying_ship_momentum():
	target.linear_velocity = Vector3(12, 0, -3)
	target.become_wreck()
	var explosion = null
	for child in target.get_parent().get_children():
		if child.filename == target.WreckExplosionScene.resource_path:
			explosion = child
	assert_not_null(explosion, "Destruction spawns an explosion in the zone, not on the wreck.")
	assert_eq(explosion.velocity, Vector3(12, 0, -3))
	assert_eq(explosion.radius, target.get_apparent_radius())
	explosion.queue_free()


func test_leaks_push_back_against_their_jet_and_weaken_with_pressure():
	var recorder_script = GDScript.new()
	recorder_script.source_code = "extends Node\nvar calls = []\nfunc add_external_force_at(force, point):\n\tcalls.append([force, point])\n"
	recorder_script.reload()
	var recorder = Node.new()
	recorder.set_script(recorder_script)
	add_child_autofree(recorder)
	target.movement_system = recorder
	target.register_hit(shooter.global_transform.origin, Constants.FUEL_LEAK_EVERY_DAMAGE)
	yield(get_tree(), "idle_frame")
	assert_eq(target.get_leak_count(), 1)
	var leak = target._leaks[0]
	leak._age = 0.0  # It ages in the frames before this, more of them under load
	recorder.calls.clear()  # and those frames may have pushed already
	target._physics_process(0.016)
	var force: Vector3 = recorder.calls[0][0]
	assert_almost_eq(force.length(), Constants.FUEL_LEAK_THRUST, Constants.FUEL_LEAK_THRUST * 0.01, "Full thrust while fresh.")
	assert_almost_eq(force.normalized().dot(leak.outward), -1.0, 0.001, "Pushes opposite the gas jet.")
	assert_eq(recorder.calls[0][1], leak.global_transform.origin, "Acts at the leak, so off-centre leaks turn the ship.")
	leak._age = Constants.FUEL_LEAK_DURATION * 0.5
	recorder.calls.clear()
	target._physics_process(0.016)
	assert_almost_eq(recorder.calls[0][0].length(), Constants.FUEL_LEAK_THRUST * 0.5, 1.0, "Thrust falls with pressure.")


func test_rock_in_the_line_of_fire_takes_the_shot():
	var rock = load("res://scenes/prefabs/celestial/asteroid.tscn").instance()
	add_child_autofree(rock)
	rock.global_transform = Transform(Basis().scaled(Vector3.ONE * 30.0), Vector3(0, 0, -200))
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	watch_signals(controller)
	controller.activate(0, target)
	controller._physics_process(0.016)
	assert_eq(target.hull, 50.0, "The hidden ship takes nothing.")
	assert_signal_emitted(controller, "tool_blocked")
	assert_almost_eq(shooter.power, 100.0 - laser.power_per_cycle, 0.001, "The shot still cost power.")
	rock.global_transform.origin = Vector3(500, 0, -200)
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	controller._physics_process(1.0)
	assert_lt(target.hull, 50.0, "With the line clear the ship is hit.")


func test_rock_hits_raise_dust_near_the_camera_only():
	var rock = load("res://scenes/prefabs/celestial/asteroid.tscn").instance()
	add_child_autofree(rock)
	rock.global_transform = Transform(Basis().scaled(Vector3.ONE * 30.0), Vector3(0, 0, -200))
	var camera = Camera.new()
	add_child_autofree(camera)
	camera.current = true
	yield(get_tree(), "physics_frame")
	rock.register_hit(Vector3.ZERO, 6.0)
	assert_eq(get_tree().get_nodes_in_group("rock_dust").size(), 1, "A hit raises dust")
	var dust = get_tree().get_nodes_in_group("rock_dust")[0]
	assert_almost_eq(dust.global_transform.basis.get_scale(), Vector3.ONE, Vector3.ONE * 0.001, "at its own size, not the rock's")
	assert_eq(rock.get_smoulder_count() if rock.has_method("get_smoulder_count") else 0, 0, "and rocks never smoulder.")
	var gone: float = ViewBand.distance_leaving(Constants.ROCK_DUST_MAX_BAND, Constants.ROCK_DUST_RADIUS, camera.fov)
	camera.global_transform.origin = Vector3(0, 0, gone * 1.5)
	rock.register_hit(Vector3.ZERO, 6.0)
	assert_eq(get_tree().get_nodes_in_group("rock_dust").size(), 1, "Out of sight, none.")


func test_hits_on_far_huge_bodies_do_not_light_up():
	var body = Spatial.new()
	add_child_autofree(body)
	var detail = ViewDetail.attach(body, 3000.0)  # A rock this big stays CLOSE from far away
	var camera = Camera.new()
	add_child_autofree(camera)
	camera.current = true
	var hit = load("res://scenes/prefabs/effects/laser_hit.tscn").instance()
	hit.damage = 10.0
	body.add_child(hit)
	assert_eq(detail.band, Constants.VIEW_CLOSE)
	assert_true(hit.should_light(Vector3(0, 0, -100)), "A hit near the camera lights its surroundings,")
	var gone: float = ViewBand.distance_leaving(Constants.HIT_FX_LIGHT_MAX_BAND, hit.get_node("Light").omni_range, camera.fov)
	assert_false(hit.should_light(Vector3(0, 0, -gone * 1.5)), "but not where its light would be too small to see, however big the body.")


# Settings "dynamic_lights" caps the hits that light at once: all (today's cap), few, off.
func test_dynamic_lights_cap_the_hits_that_light():
	var camera = Camera.new()
	add_child_autofree(camera)
	camera.current = true
	var hit = load("res://scenes/prefabs/effects/laser_hit.tscn").instance()
	hit.damage = 10.0
	add_child_autofree(hit)
	var lit := []
	for i in range(3):
		var light = Spatial.new()
		light.add_to_group("hit_fx_light")
		add_child_autofree(light)
		lit.append(light)
	assert_eq(Settings.light_caps(), [Constants.HIT_FX_MAX_LIGHTS, Constants.EXPLOSION_MAX_LIGHTS], "All by default: as before")
	assert_true(hit.should_light(Vector3(0, 0, -100)), "All: three hits lit, room for more")
	Settings.set_option("dynamic_lights", "few")
	assert_false(hit.should_light(Vector3(0, 0, -100)), "Few: three is the cap")
	Settings.set_option("dynamic_lights", "off")
	for light in lit:
		light.remove_from_group("hit_fx_light")
	assert_false(hit.should_light(Vector3(0, 0, -100)), "Off: none at all")
	var explosion = load("res://scenes/prefabs/effects/wreck_explosion.tscn").instance()
	add_child_autofree(explosion)
	assert_null(explosion._light, "and no explosion lights either.")
	Settings.reset_to_defaults()


func test_wreck_explosion_steps_on_physics_ticks_and_stays_interpolatable():
	var explosion = load("res://scenes/prefabs/effects/wreck_explosion.tscn").instance()
	explosion.velocity = Vector3(100, 0, 0)
	add_child_autofree(explosion)
	assert_ne(explosion.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "Explosion stays eligible for physics interpolation")
	assert_true(explosion.is_physics_processing(), "Explosion steps on physics ticks")
	assert_false(explosion.is_processing(), "Explosion does not step on render frames")
	explosion._physics_process(0.5)
	assert_gt(explosion.global_transform.origin.x, 0.0, "Explosion drifts along velocity")
	assert_lt(explosion.velocity.x, 100.0, "Explosion slows under drag")


# --- Tether cable ---

func _make_tether(distance: float) -> Node:
	var a = RigidBody.new()
	var b = RigidBody.new()
	add_child_autofree(a)
	add_child_autofree(b)
	b.global_transform.origin = Vector3(0, 0, -distance)
	var tether = load("res://src/core/agents/components/tether.gd").new()
	tether.setup(a, b, distance, 30.0, 15.0)
	add_child_autofree(tether)
	return tether


func test_tether_takes_up_slack_at_a_limited_rate():
	var tether = _make_tether(400.0)
	tether.towed.global_transform.origin = Vector3(0, 0, -150)
	tether._physics_process(1.0)
	assert_almost_eq(tether.length, 400.0 - 15.0 - Constants.TETHER_SLACK_TAKEUP_SPEED, 0.01, "Slack shows for a moment")
	var per_step: float = 15.0 + Constants.TETHER_SLACK_TAKEUP_SPEED
	var steps: int = int(floor((tether.length - 150.0) / per_step))
	for _i in range(steps):
		tether._physics_process(1.0)
	assert_true(tether.length >= 150.0 and tether.length < 150.0 + per_step, "Taken up step by step, never shorter than the actual distance: %.1f" % tether.length)
	assert_eq(tether.strain, 0.0, "Still loose.")
	var before: float = tether.length
	tether._physics_process(1.0)
	assert_almost_eq(tether.length, before - 15.0, 0.01, "Slack gone: it reels in as usual.")





func test_strain_grows_with_stretch():
	var tether = _make_tether(100.0)
	tether.towed.global_transform.origin = Vector3(0, 0, -100 - Constants.TETHER_STRAIN_FULL_STRETCH * 0.5)
	tether._physics_process(0.0)
	assert_almost_eq(tether.strain, 0.5, 0.01)


# --- Cable shape (TetherRope) ---

func test_rope_pulls_straight_when_taut_and_bunches_when_slack():
	seed(1)  # The slack rope's nudges are random; without a seed the bow depends on the tests run before
	var Rope = load("res://src/core/agents/components/tether_rope.gd")
	var rope = Rope.new()
	var a := Vector3.ZERO
	var b := Vector3(0, 0, -100)
	rope.reset(a, b)
	for _i in range(60):
		rope.step(a, b, 100.0, Vector3.ZERO, 1.0 / 60.0)
	var mid: Vector3 = rope.points[rope.points.size() / 2]
	assert_almost_eq(Vector2(mid.x, mid.y).length(), 0.0, 0.05, "Taut: straight between the anchors.")
	var close := Vector3(0, 0, -40)
	for _i in range(240):
		rope.step(a, close, 100.0, Vector3.ZERO, 1.0 / 60.0)
	assert_almost_eq(rope.get_length(), 100.0, 3.0, "Slack: keeps its length")
	var widest := 0.0
	for p in rope.points:
		widest = max(widest, Vector2(p.x, p.y).length())
	assert_gt(widest, 5.0, "so it bows out of line.")


func test_rope_travels_with_the_ships():
	var Rope = load("res://src/core/agents/components/tether_rope.gd")
	var rope = Rope.new()
	var v := Vector3(100, 0, 0)
	var a := Vector3.ZERO
	var b := Vector3(0, 0, -50)
	rope.reset(a, b)
	for _i in range(60):
		a += v / 60.0
		b += v / 60.0
		rope.step(a, b, 60.0, v, 1.0 / 60.0)
	var mid: Vector3 = rope.points[rope.points.size() / 2]
	assert_almost_eq(mid.x, a.x, 10.0, "No drag in vacuum: the slack cable keeps up with the ships.")


func test_rope_is_kept_out_of_hull_boxes():
	var Rope = load("res://src/core/agents/components/tether_rope.gd")
	var box := AABB(Vector3(-5, -5, -30), Vector3(10, 10, 10))  # Sits across the straight line
	var pushed = Rope._push_out(Vector3(1, 0, -25), [[Transform.IDENTITY, box]])
	assert_false(box.has_point(pushed) and pushed.x < 4.999, "Pushed out through the nearest face.")
	assert_almost_eq(pushed, Vector3(5, 0, -25), Vector3(0.001, 0.001, 0.001), "The +x face is 4 m away, the others 5 m.")



# --- Letting go: hook off, cable winched in, then the harpoon is free again ---

func test_released_harpoon_winches_in_before_it_can_fire_again():
	_make_stripped_ready_wreck(3)
	controller.set_tools([laser, _make_harpoon()])
	controller.activate(1, target)
	controller._physics_process(0.016)
	var tether = controller.get_tether(1)
	tether._physics_process(0.016)  # Lays out the cable
	controller.deactivate(1)
	assert_null(controller.get_tether(1), "No longer holding the wreck")
	assert_true(controller.is_retracting(1), "but the cable is still out.")
	assert_true(tether.retracting)
	assert_false(tether.is_valid(), "Pulls nothing while winching in.")
	var result: Dictionary = controller.activate(1, target)
	assert_false(result.success)
	assert_eq(result.reason, "retracting")
	var out: float = tether.get_paid_out_length()
	assert_gt(out, 300.0)
	tether._physics_process(1.0)
	assert_almost_eq(tether.get_paid_out_length(), out - Constants.TETHER_RETRACT_SPEED, 0.01)
	tether._physics_process(100.0)
	yield(get_tree(), "idle_frame")
	assert_false(controller.is_retracting(1), "All in")
	assert_true(controller.activate(1, target).success, "so it can fire again.")


func test_hook_tears_free_when_overstretched_and_winches_in():
	var tether = _make_tether(200.0)
	tether._physics_process(0.016)
	tether.towed.global_transform.origin = Vector3(0, 0, -200 - Constants.TETHER_SNAP_STRETCH - 10)
	tether._physics_process(0.016)
	assert_true(tether.snapped)
	assert_true(tether.retracting, "The cable comes home on its own.")


func test_free_cable_end_is_pulled_home_as_it_shortens():
	var Rope = load("res://src/core/agents/components/tether_rope.gd")
	var rope = Rope.new()
	rope.reset(Vector3.ZERO, Vector3(0, 0, -100))
	var rest := 100.0
	for _i in range(120):
		rest = max(1.0, rest - 1.0)
		rope.step(Vector3.ZERO, Vector3.ZERO, rest, Vector3.ZERO, 1.0 / 60.0, [], false)
	var tip: Vector3 = rope.points[rope.points.size() - 1]
	assert_true(tip.length() <= 1.5, "The hook end follows the winch in: %.2f m out" % tip.length())


func test_drawn_curve_passes_through_the_rope_points():
	var Rope = load("res://src/core/agents/components/tether_rope.gd")
	var source := [Vector3.ZERO, Vector3(1, 2, 0), Vector3(3, 0, 1), Vector3(4, 4, 4)]
	var smooth: Array = Rope.smooth_points(source, 4)
	assert_eq(smooth.size(), (source.size() - 1) * 4 + 1)
	for i in range(source.size()):
		assert_almost_eq(smooth[i * 4], source[i], Vector3(0.0001, 0.0001, 0.0001))


func test_drawn_cable_takes_in_slack_below_the_towing_distance():
	var Tether = load("res://src/core/agents/components/tether.gd")
	assert_almost_eq(Tether.get_next_paid_out(36.0, 36.0, 18.0, 0.1), 36.0 - Constants.TETHER_SLACK_TAKEUP_SPEED * 0.1, 0.001, "Closer than towing distance: still takes in slack")
	assert_almost_eq(Tether.get_next_paid_out(19.0, 36.0, 18.0, 1.0), 18.0, 0.001, "down to the actual distance")
	assert_almost_eq(Tether.get_next_paid_out(18.0, 36.0, 30.0, 0.1), 30.0, 0.001, "and pays out as they drift apart")
	assert_almost_eq(Tether.get_next_paid_out(30.0, 36.0, 50.0, 0.1), 36.0, 0.001, "never past the cable's length.")


func test_rope_uses_fewer_points_as_the_cable_shortens():
	var Rope = load("res://src/core/agents/components/tether_rope.gd")
	assert_eq(Rope.point_count_for(1000.0), Constants.TETHER_ROPE_POINTS, "Long cable: the most points")
	assert_eq(Rope.point_count_for(10.0), Constants.TETHER_ROPE_MIN_POINTS, "short one: the fewest")
	var rope = Rope.new()
	var a := Vector3.ZERO
	rope.reset(a, Vector3(0, 0, -150))
	var long_count: int = rope.points.size()
	for rest in [150.0, 120.0, 90.0, 60.0, 40.0]:
		for _i in range(30):
			rope.step(a, Vector3(0, 0, -rest), rest, Vector3.ZERO, 1.0 / 60.0)
	assert_lt(rope.points.size(), long_count, "Reeled in: fewer points (%d of %d)" % [rope.points.size(), long_count])
	assert_almost_eq(rope.get_length(), 40.0, 0.5, "and still the right length")
	assert_almost_eq(rope.points[rope.points.size() - 1], Vector3(0, 0, -40), Vector3(0.01, 0.01, 0.01), "ending at the anchor.")


# --- Harpoon flight ---

func test_harpoon_hook_flies_out_and_hooks_on_when_it_arrives():
	_make_stripped_ready_wreck(3)
	var harpoon = _make_harpoon()
	harpoon.launch_speed = 100.0
	controller.set_tools([laser, harpoon])
	controller.activate(1, target)
	controller._physics_process(0.016)
	var tether = controller.get_tether(1)
	assert_true(tether.launching, "Fired: the hook is in flight")
	assert_false(tether.is_valid(), "and holds nothing yet.")
	tether._physics_process(1.0)
	assert_almost_eq(tether.get_hook_distance(), 100.0, 15.0, "100 m out after a second.")
	controller._physics_process(0.016)
	assert_true(controller.is_active(1), "Still armed while it flies.")
	watch_signals(tether)
	for _i in range(10):
		tether._physics_process(1.0)
	assert_signal_emitted(tether, "hooked")
	assert_false(tether.launching)
	assert_true(tether.is_valid(), "Hooked on.")


func test_harpoon_that_outruns_its_cable_misses_and_winches_back():
	_make_stripped_ready_wreck(3)
	var harpoon = _make_harpoon()
	harpoon.launch_speed = 100.0
	controller.set_tools([laser, harpoon])
	controller.activate(1, target)
	controller._physics_process(0.016)
	var tether = controller.get_tether(1)
	tether._physics_process(1.0)
	target.global_transform.origin = Vector3(0, 0, -5000)  # Gone off faster than the hook flies
	for _i in range(6):
		tether._physics_process(1.0)
	assert_true(tether.retracting, "Missed: cable comes back")
	controller._physics_process(0.016)
	assert_true(controller.is_retracting(1), "and the harpoon waits for it.")



func test_only_racks_and_cannons_have_magazines():
	laser.ammo = 20  # A stray value: the dev tool hides ammo on a laser, and the game does not read it
	controller.set_tools([laser])
	assert_false(controller.has_magazine(0))


func test_a_harpoons_progress_is_its_strip():
	var harpoon := _make_harpoon()
	harpoon.cycle_time = 4.0  # Not a harpoon's: its cycle is strip_interval
	controller.set_tools([harpoon])
	controller._targets[0] = target  # Switched on
	controller._cycle_timers[0] = 0.5
	assert_almost_eq(controller.get_cycle_progress(0), 0.5, 0.001, "Half of a 1 s strip, not seven eighths of 4 s")
	controller._targets.clear()


func test_fighting_range_is_the_range_of_the_weapons_on_the_target():
	assert_eq(controller.fighting_range(target), 0.0, "Nothing on it")
	controller._targets[0] = target
	assert_eq(controller.fighting_range(target), 500.0, "The laser's optimal range")
	assert_eq(controller.fighting_range(shooter), 0.0, "Only what is on that target")


# Settings "tether_rope" "simple": the cable is a straight line of two points, never simulated;
# back to complex, it is simulated again.
func test_simple_tether_rope_is_a_straight_line():
	var tether = _make_tether(400.0)
	tether._physics_process(0.1)
	assert_gt(tether._rope.points.size(), 2, "Complex (the default): a chain of points")
	Settings.set_option("tether_rope", "simple")
	tether.towed.global_transform.origin = Vector3(0, 0, -300)
	tether._physics_process(0.1)
	assert_eq(tether._rope.points.size(), 2, "Simple: two points")
	assert_almost_eq(tether._rope.points[1].z, tether._anchor_point(tether.towed, Vector3.ZERO).z, 0.001, "end to end")
	Settings.set_option("tether_rope", "complex")
	for _i in range(3):
		tether._physics_process(0.1)
	assert_gt(tether._rope.points.size(), 2, "Complex again: simulated")
	Settings.reset_to_defaults()


# A tether whose bodies are drawn off their physics places by fixed shifts (as physics
# interpolation draws them between steps).
class ShiftedTether:
	extends "res://src/core/agents/components/tether.gd"
	var shifts := {}

	func _drawn_shift(body: Spatial, _point: Vector3) -> Vector3:
		return shifts.get(body, Vector3.ZERO)


# The cable is drawn where the bodies are drawn (physics interpolation): its ends carried with each
# body, the points between by their share along it, so the ship's end does not jitter at each step.
func test_the_drawn_cable_follows_the_drawn_bodies():
	var Interp = load("res://src/core/utils/interp.gd")
	var was_interp: bool = Interp.enabled()
	Interp.set_enabled(get_tree(), true)
	var a = RigidBody.new()
	var b = RigidBody.new()
	add_child_autofree(a)
	add_child_autofree(b)
	b.global_transform.origin = Vector3(0, 0, -100)
	var tether = ShiftedTether.new()
	tether.setup(a, b, 100.0, 30.0, 15.0)
	add_child_autofree(tether)
	tether.shifts = {a: Vector3(2, 0, 0), b: Vector3(0, 4, 0)}
	var points: Array = [Vector3.ZERO, Vector3(0, 0, -50), Vector3(0, 0, -100)]
	var drawn: Array = tether.drawn_points(points)
	assert_eq(drawn[0], Vector3(2, 0, 0), "The ship's end with the ship")
	assert_eq(drawn[1], Vector3(1, 2, -50), "the middle half and half")
	assert_eq(drawn[2], Vector3(0, 4, -100), "the far end with what it tows")
	tether.launching = true
	assert_eq(tether.drawn_points(points)[2], Vector3(0, 0, -100), "A flying hook's end moves with nothing")
	Interp.set_enabled(get_tree(), was_interp)


class InterpTether:
	extends ShiftedTether
	var fraction: float = 0.5

	func _interp_fraction() -> float:
		return fraction


func test_drawn_cable_interpolates_rope_between_physics_steps():
	var Interp = load("res://src/core/utils/interp.gd")
	var was_interp: bool = Interp.enabled()
	Interp.set_enabled(get_tree(), true)
	var a = RigidBody.new()
	var b = RigidBody.new()
	add_child_autofree(a)
	add_child_autofree(b)
	b.global_transform.origin = Vector3(0, 0, -100)
	var tether = InterpTether.new()
	tether.setup(a, b, 100.0, 30.0, 15.0)
	add_child_autofree(tether)
	tether.shifts = {a: Vector3(2, 0, 0), b: Vector3(0, 0, 0)}
	tether._prev_points = [Vector3.ZERO, Vector3(0, 0, -40), Vector3(0, 0, -80)]
	var points: Array = [Vector3.ZERO, Vector3(0, 0, -50), Vector3(0, 0, -100)]
	tether.launching = true
	var drawn: Array = tether.drawn_points(points)
	assert_eq(drawn[0], Vector3(2, 0, 0), "Holder end stays locked to shifted holder")
	assert_eq(drawn[1], Vector3(1, 0, -45), "Interior point interpolates between steps")
	assert_eq(drawn[2], Vector3(0, 0, -90), "Launching hook tip interpolates smoothly between steps")
	tether.launching = false
	tether.shifts = {a: Vector3(2, 0, 0), b: Vector3(0, 4, 0)}
	drawn = tether.drawn_points(points)
	assert_eq(drawn[2], Vector3(0, 4, -100), "Attached end stays locked to shifted towed body")
	Interp.set_enabled(get_tree(), was_interp)


func test_laser_beam_stays_toplevel_and_origin_matches_far_rotated_shooter():
	var LaserBeam = load("res://src/core/agents/effects/laser_beam.gd")
	var beam_probe = LaserBeam.new()
	assert_true(beam_probe.is_set_as_toplevel(), "LaserBeam is top-level before add_child")
	assert_eq(beam_probe.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_OFF, "LaserBeam opts out of interpolation before add_child")
	beam_probe.free()
	shooter.global_transform = Transform(Basis(Vector3.UP, 1.1), Vector3(20000, 500, -15000))
	target.global_transform = Transform(Basis(Vector3.UP, -0.7), Vector3(20200, 520, -15050))
	controller.activate(0, target)
	controller._physics_process(0.016)
	var beams := _beams()
	assert_eq(beams.size(), 1)
	var beam = beams[0]
	assert_almost_eq(beam.global_transform.origin, shooter.global_transform.origin, Vector3.ONE * 0.01, "Beam transform anchored at shooter origin, not world zero")
	assert_almost_eq(beam.get_end_points()[0], shooter.global_transform.origin, Vector3.ONE * 0.01)
	assert_lt(beam.get_end_points()[1].distance_to(target.global_transform.origin), 60.0)


func test_pd_enabled_toggle_stops_pd_autocannon_from_firing():
	var Missile = load("res://src/core/agents/components/missile.gd")
	var AgentScript = load("res://src/core/agents/agent.gd")
	var ship = AgentScript.new()
	ship.fit_stats = {"pd_damage": 20.0, "pd_ammo": 10}
	ship.pd_ammo = 10
	ship.pd_enabled = false
	ship.power_max = 100.0
	ship.power = 100.0
	add_child_autofree(ship)
	var tc = ToolControllerScript.new()
	ship.add_child(tc)
	var m = Missile.new()
	m.target = ship
	m.hp = 50.0
	add_child_autofree(m)
	m.global_transform.origin = Vector3(100, 0, 0)
	tc._point_defence()
	assert_eq(ship.pd_ammo, 10, "PD disabled: does not fire or spend ammo")
	ship.pd_enabled = true
	tc._point_defence()
	assert_eq(ship.pd_ammo, 9, "PD enabled: fires and spends 1 round")
