# Phase 2 unit tests for the 11-commodity economy, 3-tier wreck salvage, and 7 reworked factions.

extends GutTest

const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const ContentValidator = preload("res://src/core/validation/content_validator.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")


func test_all_eleven_commodities_exist_with_expected_values():
	var expected := {
		"commodity_fuel": 25,
		"commodity_ore": 90,
		"commodity_relic": 120,
		"commodity_biotech": 80,
		"commodity_scrap": 12,
		"commodity_salvaged_parts": 45,
		"commodity_intact_components": 140,
		"commodity_alloys": 75,
		"commodity_machinery": 85,
		"commodity_supplies": 55,
		"commodity_tech": 90,
	}
	var commodities: Dictionary = ContentValidator.commodities()
	for id in expected:
		var tpl = commodities.get(id)
		assert_not_null(tpl, "Commodity %s should load" % id)
		if tpl != null:
			assert_eq(int(tpl.base_value), int(expected[id]), "Value for %s" % id)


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


func test_all_seven_factions_validate_and_fly():
	assert_eq(ContentValidator.factions(), [], "All 7 factions should pass validation")
	for id in ["verdant", "violet", "freeport", "scavengers", "raiders", "syndicate", "xenohive"]:
		assert_true(TemplateDatabase.factions.has(id), "Faction %s loaded" % id)
		assert_false(FactionRoster.mix(TemplateDatabase.factions[id]).empty(), "Faction %s flies ships" % id)
