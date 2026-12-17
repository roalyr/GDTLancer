# Tests for Havens and the market at them: each haven buys its own goods at its own price, offers
# its own services, and welcomes its own.

extends GutTest

const Havens = preload("res://src/core/systems/havens.gd")
const Market = preload("res://src/core/systems/market.gd")

var _saved_commodities: Dictionary = {}
var _saved_factions: Dictionary = {}


func before_each():
	_saved_commodities = TemplateDatabase.assets_commodities
	_saved_factions = TemplateDatabase.factions.duplicate(true)


func after_each():
	TemplateDatabase.assets_commodities = _saved_commodities
	TemplateDatabase.sector_layouts.erase("test_sector")
	for fid in _saved_factions:
		if TemplateDatabase.factions.has(fid):
			TemplateDatabase.factions[fid] = _saved_factions[fid]
	GameState.reset_state()


func test_services_differ_by_haven():
	assert_true(Havens.offers("cob_station", "rearm"))
	assert_false(Havens.offers("verdant_post", "rearm"), "An outpost only repairs and refills utility gear")
	assert_true(Havens.offers("verdant_post", "rearm_utility"))
	assert_true(Havens.offers("cob_station", "shipyard"))
	assert_false(Havens.offers("verdant_post", "shipyard"))
	assert_true(Havens.offers("some_other_station", "repair"), "A station that is no haven serves everyone")


func test_ore_sells_best_at_the_refinery_and_not_everywhere():
	var saved: Dictionary = TemplateDatabase.assets_commodities
	var templates := {}
	for id in ["commodity_ore", "commodity_tech"]:
		var commodity = CommodityTemplate.new()
		commodity.template_id = id
		commodity.base_value = 100
		templates[id] = commodity
	TemplateDatabase.assets_commodities = templates
	for id in ["elace_refinery", "cob_station", "vidr_den", "verdant_post"]:
		GameState.station_markups[id] = 0.0  # The same markup everywhere: only the havens' factors differ
		GameState.station_markup_until[id] = INF
	var refinery: int = Market.commodity_sale_price("commodity_ore", "elace_refinery")
	var haven: int = Market.commodity_sale_price("commodity_ore", "cob_station")
	var den: int = Market.commodity_sale_price("commodity_ore", "vidr_den")
	var tech_at_refinery: int = Market.commodity_sale_price("commodity_tech", "elace_refinery")
	var tech_at_post: int = Market.commodity_sale_price("commodity_tech", "vidr_verdant_post")
	TemplateDatabase.assets_commodities = saved
	GameState.reset_state()
	assert_gt(refinery, haven)
	assert_gt(haven, den, "The den pays less")
	assert_eq(tech_at_refinery, 0, "The refinery buys no tech")
	assert_eq(tech_at_post, 0, "nor does a post")


func test_who_is_welcome():
	assert_true(Havens.welcome("verdant", "cob_station"))
	assert_true(Havens.welcome("violet", "cob_station"), "Verdant and Violet are peaceful specialists with open_havens")
	assert_false(Havens.welcome("scavengers", "cob_station"), "Rivals are turned away")
	assert_true(Havens.welcome("violet", "station_elace_home"), "The free port takes the factions (open_havens)")
	assert_false(Havens.welcome("raiders", "station_elace_home"), "but not raiders")
	assert_true(Havens.welcome("raiders", "vidr_den"))
	assert_true(Havens.welcome("freeport", "station_elace_home"), "and its own")
	assert_true(Havens.welcome("verdant", "elace_refinery"), "Elace Refinery welcomes lawfuls")
	assert_true(Havens.welcome("freeport", "cob_station"), "The free port's ships dock at the factions' havens (it trades with everyone)")
	assert_true(Havens.welcome("freeport", "lywin_station"))
	assert_false(Havens.welcome("freeport", "vidr_den"), "not the raiders' (at war)")
	assert_false(Havens.welcome("freeport", "vidr_xenohive"), "nor the hive")


func test_outlaws_come_from_the_faction_flag_not_its_name():
	var factions: Dictionary = TemplateDatabase.factions  # Read-only from outside: flipped in place, then back
	var saved_raider_enemies: Array = factions["raiders"]["enemies"].duplicate()
	var saved_freeport_enemies: Array = factions["freeport"]["enemies"].duplicate()
	factions["raiders"]["enemies"] = []
	factions["freeport"]["enemies"] = []
	factions["raiders"]["outlaw"] = false
	factions["verdant"]["outlaw"] = true
	var raiders_at_port: bool = Havens.welcome("raiders", "station_elace_home")
	var verdant_at_refinery: bool = Havens.welcome("verdant", "elace_refinery")
	var freeport_at_verdant: bool = Havens.welcome("freeport", "cob_station")
	factions["raiders"]["outlaw"] = true
	factions["verdant"]["outlaw"] = false
	factions["raiders"]["enemies"] = saved_raider_enemies
	factions["freeport"]["enemies"] = saved_freeport_enemies
	assert_true(raiders_at_port, "Raiders no longer outlaws: the free port takes them")
	assert_false(verdant_at_refinery, "An outlaw faction docks only at its own")
	assert_false(freeport_at_verdant, "and nobody docks at an outlaw's haven")


func test_populated_havens_are_those_with_ships():
	var expected := []
	for haven in TemplateDatabase.sector_layouts.sector_elace.havens:
		if not haven.get("ships", {}).empty():
			expected.append(haven.id)
	assert_gt(expected.size(), 0, "Elace has populated havens")
	var ids: Array = []
	for haven in Havens.populated("sector_elace"):
		ids.append(haven.id)
	assert_eq(ids, expected)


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
