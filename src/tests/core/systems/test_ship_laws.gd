# Tests for ShipLaws: the reference genes give the reference ship and Ablative Laser, and the laws
# trade one stat for another the way the physics says.

extends GutTest

const PartCatalog = preload("res://src/core/systems/part_catalog.gd")

const ShipLaws = preload("res://src/core/systems/ship_laws.gd")

const REFERENCE_SHIP = {"type": 2, "size": 1.0, "shares": {"structure": 0.55, "engine": 0.2, "reactor": 0.1, "capacitor": 0.05, "hold": 0.1}}


func test_reference_genes_give_the_reference_ship():
	var stats: Dictionary = ShipLaws.ship_stats(REFERENCE_SHIP)
	assert_almost_eq(stats.mass, 6000.0, 0.01)
	assert_eq(stats.hull_integrity, int(Constants.LAW_HULL[1]))
	assert_almost_eq(stats.linear_thrust, 450000.0, 1.0)
	assert_almost_eq(stats.power_capacity, 100.0, 0.01)
	assert_almost_eq(stats.power_regen, 10.0, 0.01)
	assert_almost_eq(stats.signature, 1500.0, 0.01)
	assert_almost_eq(stats.apparent_radius, 12.0, 0.01)
	assert_eq(stats.tool_slots_medium, 2, "The reference ship is a medium hull: medium hardpoints")
	assert_eq(stats.module_slots, 2)
	assert_eq(stats.module_slot_size, "medium", "and medium bays")
	assert_eq(stats.base_value, 8000)


func test_reference_laser_is_the_ablative_laser():
	var stats: Dictionary = ShipLaws.laser_stats({"mass": 300.0, "energy": 5.0})
	assert_almost_eq(stats.damage, 6.0, 0.001)
	assert_almost_eq(stats.optimal_range, 1000.0, 0.01)
	assert_almost_eq(stats.falloff, 250.0, 0.01)
	assert_almost_eq(stats.tracking, Constants.LAW_LASER_TRACKING[0], 0.0001)
	assert_almost_eq(stats.cycle_time, 1.0, 0.0001)
	assert_eq(stats.power_per_cycle, 5.0 * Constants.LAW_LASER_POWER_PER_ENERGY)
	assert_eq(stats.mount_size, "small")
	assert_eq(stats.base_value, 800)


func test_bigger_ships_are_longer_tougher_and_turn_slower():
	var small: Dictionary = ShipLaws.ship_stats({"size": 0.25, "shares": REFERENCE_SHIP.shares})
	var big: Dictionary = ShipLaws.ship_stats({"size": 4.0, "shares": REFERENCE_SHIP.shares})
	assert_lt(small.hull_integrity, Constants.LAW_HULL[1])
	assert_gt(big.hull_integrity, Constants.LAW_HULL[1])
	assert_lt(big.hull_integrity, Constants.LAW_HULL[1] * 4, "Hull grows slower than mass")
	assert_almost_eq(big.apparent_radius / small.apparent_radius, pow(16.0, 1.0 / 3.0), 0.001)
	assert_lt(big.linear_thrust / big.mass, small.linear_thrust / small.mass, "Thrust per kg falls with size")
	assert_eq(small.tool_slots_small, 1, "Even the smallest ship has one hardpoint")
	assert_eq(big.tool_slots_large, 5, "Hardpoints grow with the surface, and take bigger tools")


func test_shares_are_normalized_with_minimums():
	var shares: Dictionary = ShipLaws.normalized_shares({"structure": 0.0, "engine": 10.0, "reactor": 0.0, "capacitor": 0.0, "hold": 0.0})
	var total := 0.0
	for key in shares:
		total += shares[key]
	assert_almost_eq(total, 1.0, 0.0001)
	assert_gt(shares.structure, 0.0, "A frame always has structure")


func test_laser_energy_trades_reach_and_punch_for_cycle_time():
	var light: Dictionary = ShipLaws.laser_stats({"mass": 300.0, "energy": 2.5})
	var hot: Dictionary = ShipLaws.laser_stats({"mass": 300.0, "energy": 10.0})
	assert_gt(hot.damage, light.damage)
	assert_gt(hot.optimal_range, light.optimal_range)
	assert_gt(hot.cycle_time, light.cycle_time)
	assert_lt(hot.damage / hot.cycle_time, light.damage / light.cycle_time, "Hotter shots: less damage per second")
	var heavy: Dictionary = ShipLaws.laser_stats({"mass": 1200.0, "energy": 5.0})
	assert_lt(heavy.tracking, light.tracking, "Heavier turrets track worse")
	assert_eq(heavy.mount_size, "large")
	assert_eq(ShipLaws.laser_stats({"mass": 600.0, "energy": 5.0}).mount_size, "medium")


func test_weight_classes_set_the_slot_sizes():
	var expect := [[0.3, "light", "small"], [0.8, "light", "small"], [1.0, "medium", "medium"], [1.6, "medium", "medium"],
		[2.0, "heavy", "large"], [3.3, "heavy", "large"], [4.0, "superheavy", "large"], [16.0, "subcapital", "large"]]
	for row in expect:
		assert_eq(ShipLaws.weight_class(row[0]), row[1], "s=%.1f" % row[0])
		assert_eq(ShipLaws.slot_size_for(row[0]), row[2], "s=%.1f" % row[0])
		assert_eq(ShipLaws.ship_stats({"size": row[0]}).module_slot_size, row[2])


func test_a_parts_weight_is_its_mount_size():
	for kind in PartCatalog.weighted_kinds():
		for part_type in PartCatalog.WEIGHTS:
			var expected: String = ["small", "medium", "large"][part_type - 1]
			assert_eq(PartCatalog.mount_size(kind, part_type, PartCatalog.genes(kind, part_type)), expected, "%s %s" % [kind, PartCatalog.weight_name(part_type)])
			var part = PartCatalog.template(kind, part_type)
			if part is UtilityToolTemplate:
				assert_eq(part.mount_size, expected, "%s %s as stored" % [kind, PartCatalog.weight_name(part_type)])


func test_module_laws_match_the_ship_subsystems():
	assert_eq(ShipLaws.module_stats("plating", {"mass": 3300.0}).stat_modifiers.hull, int(Constants.LAW_HULL[1]))
	assert_almost_eq(ShipLaws.module_stats("thruster", {"mass": 1200.0}).stat_modifiers.linear_thrust, 450000.0 * Constants.LAW_THRUSTER_MODULE_FACTOR, 1.0)
	assert_almost_eq(ShipLaws.module_stats("power_cell", {"mass": 600.0}).stat_modifiers.power_regen, 10.0, 0.001)


func test_the_catalogue_and_stock_hulls_follow_their_genes():
	var paths: Array = []
	for template_id in PartCatalog.ids():
		if not PartCatalog.SPECIAL_TOOLS.values().has(template_id):
			paths.append(Constants.PARTS_DIR.plus_file(template_id + ".tres"))
	for path in paths:
		var template_id: String = path.get_file()
		var template = load(path)
		assert_not_null(template, template_id)
		if template == null:
			continue
		var copy = template.duplicate()
		var stats: Dictionary = ShipLaws.reapply(copy)
		assert_false(stats.empty(), template_id + " has law genes")
		for field in stats:
			if stats[field] is float:
				assert_almost_eq(float(template.get(field)), stats[field], 0.01 + abs(stats[field]) * 0.0001, "%s.%s (run tools/apply_laws.gd)" % [template_id, field])


func test_built_ship_scales_its_model_on_its_factions_hull():
	var ship = ShipLaws.build_ship_template({"type": 3, "size": 2.0, "shares": REFERENCE_SHIP.shares}, "evo_ship_test", "Mk III", "violet")
	assert_almost_eq(ship.model_scale, pow(2.0, 1.0 / 3.0), 0.0001)
	assert_eq(ship.ship_scene.resource_path, Constants.SHIP_DEFAULT_SCENE, "No hull of its own: the default")
	var xeno = ShipLaws.build_ship_template({"type": 1, "size": 1.0, "shares": REFERENCE_SHIP.shares}, "evo_ship_test_xeno", "Mk I", "xenohive")
	assert_eq(xeno.ship_scene.resource_path, TemplateDatabase.factions.xenohive.ship_scene, "Its own hull")


func test_tool_share_splits_the_slots_with_weighted_budget():
	var natural: Array = ShipLaws.slot_counts(4.0)
	assert_eq(ShipLaws.slot_counts(4.0, -1.0), natural, "No gene: the natural split")
	var low: Array = ShipLaws.slot_counts(4.0, 0.0)
	var high: Array = ShipLaws.slot_counts(4.0, 1.0)
	assert_lt(low[0], high[0], "Lower tool_share gives fewer tools")
	assert_gt(low[1], high[1], "and more module bays (1 weapon = 2 module bays)")
	assert_eq(ShipLaws.slot_counts(Constants.LAW_SHIP_SIZE_MIN, 1.0), [1, Constants.LAW_MIN_MODULE_SLOTS], "Smallest hull keeps minimum module bays")
	var stats: Dictionary = ShipLaws.ship_stats({"size": 4.0, "tool_share": 0.0})
	assert_eq(stats.module_slots, low[1])
	assert_eq(stats.tool_slots_small + stats.tool_slots_medium + stats.tool_slots_large, low[0])
	assert_almost_eq(stats.sensor_strength, Constants.LAW_BASE_SENSOR_STRENGTH, 0.001)


func test_special_modules():
	var sensor: Dictionary = ShipLaws.module_stats("sensor", {"mass": 250.0})
	assert_almost_eq(sensor.stat_modifiers.sensor_strength, Constants.LAW_SENSOR[1], 0.001, "The reference booster")
	assert_eq(ShipLaws.module_stats("decoy", {"mass": 200.0}).stat_modifiers.decoy_charges, 8, "Eight flares in 200 kg")
	var burner: Dictionary = ShipLaws.module_stats("afterburner", {"mass": 400.0})
	var thruster: Dictionary = ShipLaws.module_stats("thruster", {"mass": 400.0})
	assert_almost_eq(burner.stat_modifiers.afterburner_thrust, thruster.stat_modifiers.linear_thrust / Constants.LAW_THRUSTER_MODULE_FACTOR * Constants.LAW_AFTERBURNER_FACTOR, 1.0, "Three hull-thrusters' worth, while lit")
	assert_almost_eq(thruster.stat_modifiers.engine_quiet, Constants.LAW_THRUSTER_QUIET[1], 0.001, "Reference thruster quiets engine burn")
	assert_eq(ShipLaws.module_stats("thermal_shroud", {"mass": 300.0}).stat_modifiers.shroud_mass, 300.0)
	assert_eq(ShipLaws.module_stats("cargo_pod", {"mass": 600.0}).stat_modifiers.cargo_capacity, int(Constants.LAW_HOLD[1]))
	assert_almost_eq(ShipLaws.module_stats("rcs", {"mass": 200.0}).stat_modifiers.angular_thrust, Constants.LAW_RCS[1], 1.0)
	assert_almost_eq(ShipLaws.module_stats("fire_control", {"mass": 250.0}).stat_modifiers.fire_control, Constants.LAW_FIRE_CONTROL[1], 0.001)
	var rep: Dictionary = ShipLaws.module_stats("repairer", {"mass": 300.0})
	assert_almost_eq(rep.stat_modifiers.repair_rate, Constants.LAW_REPAIRER[1], 0.001)
	assert_eq(rep.stat_modifiers.repair_kits, 4, "300 kg repairer carries 4 kits")
	assert_almost_eq(ShipLaws.module_stats("winch", {"mass": 250.0}).stat_modifiers.winch_bonus, Constants.LAW_WINCH[1], 0.001)
	assert_almost_eq(ShipLaws.module_stats("lance_accel", {"mass": 300.0}).stat_modifiers.lance_accel, Constants.LAW_LANCE_ACCEL[1], 0.001)
	var pd: Dictionary = ShipLaws.module_stats("pd_turret", {"mass": 250.0})
	assert_almost_eq(pd.stat_modifiers.pd_damage, Constants.LAW_PD_DAMAGE[1], 0.001)
	assert_gt(int(pd.stat_modifiers.pd_ammo), 0, "PD turret carries finite autocannon ammo")
	assert_gt(int(ShipLaws.module_stats("pd_turret", {"mass": 500.0}).stat_modifiers.pd_ammo), int(pd.stat_modifiers.pd_ammo), "Heavier PD turret carries more ammo")
	assert_false("capacitor" in ShipLaws.MODULE_KINDS, "Power cells only: no capacitor modules")
	assert_false("damper" in ShipLaws.MODULE_KINDS, "Retired: thermal shroud replaces damper")
	assert_false("magazine" in ShipLaws.MODULE_KINDS, "Retired: no shell bays")
	assert_false("rack" in ShipLaws.MODULE_KINDS, "Retired: no missile bays")


func test_slots_are_capped_at_ten_each():
	assert_true(ShipLaws.tool_slot_count(Constants.LAW_SHIP_SIZE_MAX) <= Constants.LAW_MAX_TOOL_SLOTS)


func test_three_tier_wreck_salvage_scales_by_weight_class():
	var light: Dictionary = ShipLaws.salvage_yield_for(500.0, 0.3, 0.7)
	assert_gt(int(light.get("commodity_scrap", 0)), int(light.get("commodity_salvaged_parts", 0)))
	assert_false(light.has("commodity_intact_components"), "Light hulls rarely/never drop intact components")

	var heavy: Dictionary = ShipLaws.salvage_yield_for(3000.0, 0.3, 2.0)
	assert_gt(int(heavy.get("commodity_salvaged_parts", 0)), 0)
	assert_gt(int(heavy.get("commodity_intact_components", 0)), 0)

	var superheavy: Dictionary = ShipLaws.salvage_yield_for(8000.0, 0.3, 6.0)
	var sh_total: int = int(superheavy.get("commodity_scrap", 0)) + int(superheavy.get("commodity_salvaged_parts", 0)) + int(superheavy.get("commodity_intact_components", 0))
	assert_gt(float(superheavy.get("commodity_intact_components", 0)) / max(float(sh_total), 1.0), 0.15)


func test_xenohive_salvage_as_collapses_yield_to_xeno_biotech():
	var ship: ShipTemplate = ShipLaws.build_ship_template(
		{"type": 2, "size": 2.0, "shares": {"structure": 0.25, "engine": 0.25, "hold": 0.2, "reactor": 0.15, "capacitor": 0.15}},
		"test_xeno_ship", "Hive", "xenohive"
	)
	assert_eq(ship.salvage_yield.keys(), ["commodity_biotech"])
	assert_gt(int(ship.salvage_yield["commodity_biotech"]), 0)


func test_subcapital_laws_and_unranked_pilot():
	var PilotLevel = load("res://src/core/systems/pilot_level.gd")
	assert_eq(ShipLaws.weight_class(4.0), "superheavy")
	assert_eq(ShipLaws.weight_class(12.0), "subcapital")
	assert_eq(ShipLaws.weight_class(24.0), "subcapital")
	assert_eq(ShipLaws.slot_size_for(12.0), "large")
	assert_true(PilotLevel.is_unranked_weight("subcapital"))
	assert_false(PilotLevel.is_unranked_weight("superheavy"))
	assert_eq(PilotLevel.judgement_for(-1), 1.0)
	assert_eq(PilotLevel.name_of(-1), "")
	assert_true(ShipLaws.module_slot_count(Constants.LAW_SHIP_SIZE_MAX) <= Constants.LAW_MAX_MODULE_SLOTS)
	for share in [-1.0, 0.0, 0.5, 1.0]:
		var counts: Array = ShipLaws.slot_counts(Constants.LAW_SHIP_SIZE_MAX, share)
		assert_true(counts[0] <= Constants.LAW_MAX_TOOL_SLOTS, "Tools capped at %d (share=%s)" % [Constants.LAW_MAX_TOOL_SLOTS, share])
		assert_true(counts[1] <= Constants.LAW_MAX_MODULE_SLOTS, "Modules capped at %d (share=%s)" % [Constants.LAW_MAX_MODULE_SLOTS, share])
