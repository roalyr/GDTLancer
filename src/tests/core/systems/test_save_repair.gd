# Tests for SaveRepair: repairing loaded saves when hulls, homes, parts, cargo, factions, or sectors
# have been removed or renamed since the save was written.

extends GutTest

const SaveRepair = preload("res://src/core/systems/save_repair.gd")

var _saved: Dictionary = {}


func before_each():
	for key in ["assets_ships", "presets", "utility_tools", "assets_modules", "assets_commodities", "locations"]:
		_saved[key] = TemplateDatabase.get(key)
	GameState.reset_state()


func after_each():
	for key in _saved:
		TemplateDatabase.set(key, _saved[key])
	_saved.clear()
	GameState.reset_state()


func test_repair_does_nothing_when_database_empty():
	TemplateDatabase.assets_ships = {}
	TemplateDatabase.presets = {}
	GameState.player_ship_template_id = "gone_ship"
	assert_eq(SaveRepair.repair(null), [], "Empty database skips repair")
	assert_eq(GameState.player_ship_template_id, "gone_ship")


func test_repair_replaces_unknown_ship_and_resets_fit_and_consumables():
	var ship := ShipTemplate.new()
	ship.template_id = "ship_start"
	var fallback := ShipTemplate.new()
	fallback.template_id = Constants.FALLBACK_SHIP_TEMPLATE_ID
	TemplateDatabase.assets_ships = {"ship_start": ship, Constants.FALLBACK_SHIP_TEMPLATE_ID: fallback}
	TemplateDatabase.presets = {}

	var start := GameStartTemplate.new()
	start.player_ship_template = "ship_start"
	GameState.player_ship_template_id = "deleted_ship"
	GameState.player_fit = {"tools": ["old_gun"], "modules": ["old_mod"]}
	GameState.player_hull = 12.0
	GameState.player_hull_scars = [[1.0]]
	GameState.player_lance_nails = 2
	GameState.player_decoys = 1
	GameState.player_repair_kits = 1
	GameState.player_pd_ammo = 15
	GameState.player_tool_ammo = [5]

	var notes: Array = SaveRepair.repair(start)
	assert_eq(notes.size(), 1, "One note for missing ship")
	assert_eq(GameState.player_ship_template_id, "ship_start")
	assert_eq_deep(GameState.player_fit, {})
	assert_eq(GameState.player_hull, -1.0)
	assert_eq_deep(GameState.player_hull_scars, [])
	assert_eq(GameState.player_lance_nails, -1)
	assert_eq(GameState.player_decoys, -1)
	assert_eq(GameState.player_repair_kits, -1)
	assert_eq(GameState.player_pd_ammo, -1)
	assert_eq_deep(GameState.player_tool_ammo, [])

	GameState.player_ship_template_id = "deleted_ship_2"
	var fallback_notes: Array = SaveRepair.repair(null)
	assert_eq(fallback_notes.size(), 1)
	assert_eq(GameState.player_ship_template_id, Constants.FALLBACK_SHIP_TEMPLATE_ID)


func test_repair_replaces_unknown_home_and_drops_unknown_parts_and_cargo():
	var ship := ShipTemplate.new()
	ship.template_id = "ship_start"
	var gun := UtilityToolTemplate.new()
	gun.template_id = "good_gun"
	var mod := ModuleTemplate.new()
	mod.template_id = "good_mod"
	var ore := CommodityTemplate.new()
	ore.template_id = "commodity_ore"
	TemplateDatabase.assets_ships = {"ship_start": ship}
	TemplateDatabase.presets = {}
	TemplateDatabase.utility_tools = {"good_gun": gun}
	TemplateDatabase.assets_modules = {"good_mod": mod}
	TemplateDatabase.assets_commodities = {"commodity_ore": ore}

	var start := GameStartTemplate.new()
	start.player_ship_template = "ship_start"
	start.player_starting_location = "station_elace_home"
	GameState.player_ship_template_id = "ship_start"
	GameState.home_location_id = "gone_haven"
	GameState.player_fit = {"tools": ["good_gun", "gone_gun"], "modules": ["gone_mod", "good_mod"]}
	GameState.player_storage = {"good_gun": 1, "gone_part": 2}
	GameState.player_cargo = {"commodity_ore": 4, "gone_cargo": 3}

	var notes: Array = SaveRepair.repair(start)
	assert_eq(notes.size(), 3, "Home, parts, and cargo notes returned")
	assert_eq(GameState.home_location_id, "station_elace_home")
	assert_eq(GameState.player_fit.tools, ["good_gun", ""])
	assert_eq(GameState.player_fit.modules, ["", "good_mod"])
	assert_eq_deep(GameState.player_storage, {"good_gun": 1})
	assert_eq_deep(GameState.player_cargo, {"commodity_ore": 4})


func test_repair_silently_drops_unknown_factions_havens_snapshots_and_travelers():
	var ship := ShipTemplate.new()
	ship.template_id = "ship_start"
	var loc := LocationTemplate.new()
	loc.template_id = "sector_elace"
	TemplateDatabase.assets_ships = {"ship_start": ship}
	TemplateDatabase.presets = {}
	TemplateDatabase.locations = {"sector_elace": loc}

	var start := GameStartTemplate.new()
	start.player_ship_template = "ship_start"
	start.player_starting_location = "station_elace_home"
	GameState.player_ship_template_id = "ship_start"
	GameState.home_location_id = "station_elace_home"
	GameState.player_standing = {"verdant": 0.5, "gone_faction": 0.2}
	GameState.player_bounties = {"raiders": 100.0, "gone_faction": 50.0}
	GameState.station_markups = {"station_elace_home": 0.1, "gone_haven": 0.2}
	GameState.station_markup_until = {"station_elace_home": 100.0, "gone_haven": 200.0}
	GameState.sector_snapshots = {"sector_elace": {"saved_at": 1.0}, "gone_sector": {"saved_at": 2.0}}
	GameState.travelers = [
		{"faction": "verdant", "sector": "sector_elace", "from": "gone_sector", "next": "gone_next"},
		{"faction": "gone_faction", "sector": "sector_elace"},
		{"faction": "verdant", "sector": "gone_sector"},
	]

	var notes: Array = SaveRepair.repair(start)
	assert_eq(notes, [], "Dropping stale factions/havens/sectors/travelers is silent")
	assert_eq_deep(GameState.player_standing, {"verdant": 0.5})
	assert_eq_deep(GameState.player_bounties, {"raiders": 100.0})
	assert_eq_deep(GameState.station_markups, {"station_elace_home": 0.1})
	assert_eq_deep(GameState.station_markup_until, {"station_elace_home": 100.0})
	assert_eq(GameState.sector_snapshots.keys(), ["sector_elace"])
	assert_eq(GameState.travelers.size(), 1)
	assert_eq(GameState.travelers[0].from, "")
	assert_eq(GameState.travelers[0].next, "")


func test_known_predicates():
	var ship := ShipTemplate.new()
	ship.template_id = "ship_a"
	var tool := UtilityToolTemplate.new()
	tool.template_id = "tool_a"
	var good := CommodityTemplate.new()
	good.template_id = "good_a"
	TemplateDatabase.assets_ships = {"ship_a": ship}
	TemplateDatabase.presets = {}
	TemplateDatabase.utility_tools = {"tool_a": tool}
	TemplateDatabase.assets_commodities = {"good_a": good}

	assert_true(SaveRepair.ship_known("ship_a"))
	assert_false(SaveRepair.ship_known(""))
	assert_false(SaveRepair.ship_known("missing_ship"))
	assert_true(SaveRepair.part_known("tool_a"))
	assert_false(SaveRepair.part_known("missing_part"))
	assert_true(SaveRepair.commodity_known("good_a"))
	assert_false(SaveRepair.commodity_known("missing_good"))
	assert_true(SaveRepair.faction_known("verdant"))
	assert_false(SaveRepair.faction_known("missing_faction"))
	assert_true(SaveRepair.haven_known("station_elace_home"))
	assert_false(SaveRepair.haven_known("missing_haven"))
	assert_false(SaveRepair.known("bogus", "x"))
