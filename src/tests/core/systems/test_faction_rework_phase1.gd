# Phase 1 unit tests for FactionTemplate decoupling, FactionRoster per-entry overrides,
# Havens partial rearm & grey-market/rivals docking, and ContentValidator guards.

extends GutTest

const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const ContentValidator = preload("res://src/core/validation/content_validator.gd")


func test_roster_entries_support_same_hull_different_jobs_and_behaviors():
	var spec := {
		"pilot_shares": {"regular": 1.0},
		"roster": [
			{"archetype": "hornet", "share": 1.0, "job": "patrol", "behavior": {"engage": 0.6}},
			{"archetype": "hornet", "share": 1.0, "job": "hunt", "behavior": {"engage": 0.9, "mercy": 0.1}, "add_parts": ["preset_harpoon"]},
		],
	}
	var mix: Dictionary = FactionRoster.mix(spec)
	assert_true(mix.has("hornet"))
	var seen_jobs := {}
	for _i in range(40):
		var picked: Dictionary = FactionRoster.pick(spec)
		assert_eq(picked.name, "hornet")
		seen_jobs[picked.job] = true
		if picked.job == "hunt":
			assert_eq(float(picked.behavior.get("mercy", 1.0)), 0.1)
			assert_eq(picked.add_parts, ["preset_harpoon"])
		else:
			assert_eq(float(picked.behavior.get("engage", 0.0)), 0.6)
			assert_eq(picked.add_parts, [])
	assert_true(seen_jobs.has("patrol") and seen_jobs.has("hunt"), "Both roster entries should be pickable")


func test_evolution_apply_fit_overrides_adds_and_removes_parts():
	var record := {
		"fit": {"tools": ["preset_laser_light"], "modules": ["preset_power_cell_light"]},
		"add_parts": ["preset_harpoon"],
		"remove_parts": ["preset_power_cell_light"],
	}
	Evolution._apply_fit_overrides(record)
	assert_eq(record.fit.tools, ["preset_laser_light", "preset_harpoon"])
	assert_eq(record.fit.modules, [])


func test_unrated_pilots_and_subcapital_families():
	var spec := {
		"unrated_pilots": true,
		"subcapitals": true,
		"subcapital_families": ["industrial"],
		"roster": [
			{"archetype": "hornet", "share": 0.5},
			{"archetype": "cobalt", "share": 0.5},
			{"archetype": "courier", "share": 0.5},
		],
	}
	var picked: Dictionary = FactionRoster.pick(spec)
	assert_eq(int(picked.level), -1, "Unrated pilots spawn at level -1")
	assert_eq(FactionRoster.subcapital_archetypes(spec), ["dune"])
	spec["subcapitals"] = false
	assert_eq(FactionRoster.subcapital_archetypes(spec), [])


func test_welcome_at_handles_rivals_and_grey_market():
	var factions := {
		"verdant": {"open_havens": true, "enemies": ["raiders"], "rivals": ["scavengers", "syndicate"]},
		"freeport": {"open_havens": true, "enemies": ["raiders"]},
		"scavengers": {"open_havens": true, "grey_market": true, "rivals": ["verdant"]},
		"syndicate": {"outlaw": true, "grey_market": true, "rivals": ["verdant"]},
		"raiders": {"outlaw": true, "enemies": ["verdant", "freeport"]},
		"xenohive": {"no_standing": true},
	}
	assert_true(Havens.welcome_at("freeport", "verdant", factions))
	assert_false(Havens.welcome_at("scavengers", "verdant", factions), "Rivals are shut out even with open_havens")
	assert_false(Havens.welcome_at("syndicate", "verdant", factions), "Syndicate rival/outlaw cannot dock at Verdant")
	assert_true(Havens.welcome_at("syndicate", "scavengers", factions), "Grey-market outlaw docks at grey-market Salvage Yard")
	assert_true(Havens.welcome_at("syndicate", "freeport", factions), "Grey-market outlaw docks at open Freeport unless enemy/rival")
	assert_false(Havens.welcome_at("raiders", "scavengers", factions), "Pure outlaw cannot dock at grey-market yard")
	assert_false(Havens.welcome_at("xenohive", "freeport", factions))


func test_offers_partial_rearm_and_shipyard():
	TemplateDatabase.sector_layouts["test_sector"] = {
		"havens": [
			{"id": "h_post", "services": {"repair": true, "rearm": false, "rearm_utility": true, "rearm_weapons": false, "shipyard": false}},
			{"id": "h_yard", "services": {"repair": true, "rearm": true, "shipyard": true}},
		]
	}
	assert_true(Havens.offers("h_post", "rearm_utility"))
	assert_false(Havens.offers("h_post", "rearm_weapons"))
	assert_false(Havens.offers("h_post", "rearm"))
	assert_false(Havens.offers("h_post", "shipyard"))
	assert_true(Havens.offers("h_yard", "rearm_utility"))
	assert_true(Havens.offers("h_yard", "rearm_weapons"))
	assert_true(Havens.offers("h_yard", "shipyard"))
	TemplateDatabase.sector_layouts.erase("test_sector")


func test_shipyard_problems_checks_all_human_factions():
	var factions := {
		"verdant": {"no_standing": false, "archetype_shares": {"hornet": 1.0}},
		"raiders": {"no_standing": false, "outlaw": true, "archetype_shares": {"hornet": 1.0}},
		"xenohive": {"no_standing": true, "archetype_shares": {"hornet": 1.0}},
	}
	var layouts := {
		"s1": {"havens": [{"faction": "verdant", "services": {"shipyard": true}}]},
	}
	var problems: Array = ContentValidator.shipyard_problems(factions, layouts)
	assert_eq(problems.size(), 1, "Only raiders is missing a shipyard; xenohive is excluded")
	assert_true(str(problems[0]).find("raiders") >= 0)
