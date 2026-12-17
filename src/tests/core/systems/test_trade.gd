# Tests for trading between stations: what havens sell, the best trade for a faction (its own havens
# and the neutral ones), the trader family, and a docked trader buying its cargo.

extends GutTest

const Market = preload("res://src/core/systems/market.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const Genome = preload("res://src/core/evolution/genome.gd")

var _saved: Dictionary = {}
var _saved_frozen: bool = false


func before_each():
	_saved = TemplateDatabase.assets_commodities
	_saved_frozen = Evolution.frozen
	var goods := {}
	for id in ["commodity_alloys", "commodity_biotech", "commodity_tech"]:
		var good := CommodityTemplate.new()
		good.template_id = id
		good.base_value = 60
		good.unit_mass = 25.0
		goods[id] = good
	TemplateDatabase.assets_commodities = goods
	GameState.station_markups = {}  # Every station at no markup, for good
	GameState.station_markup_until = {}
	for id in ["station_arena_home"] + Havens.neighbours("station_arena_home"):
		GameState.station_markups[id] = 0.0
		GameState.station_markup_until[id] = INF


func after_each():
	TemplateDatabase.assets_commodities = _saved
	Evolution.frozen = _saved_frozen
	Evolution.new_run()
	GameState.reset_state()


func test_the_arena_trade_is_symmetric():
	var green: Dictionary = Market.best_trade("arena_verdant_haven", "verdant")
	var purple: Dictionary = Market.best_trade("arena_violet_haven", "violet")
	assert_eq(green.get("commodity"), "commodity_alloys", "Verdant makes alloys")
	assert_eq(purple.get("commodity"), "commodity_tech", "Violet makes tech")
	assert_true(Havens.welcome("verdant", str(green.get("to", ""))), "Verdant sells where it is welcome")
	assert_true(Havens.welcome("violet", str(purple.get("to", ""))), "Violet sells where it is welcome")
	var port: Vector3 = Havens.spec("station_arena_home").at
	assert_almost_eq(port.distance_to(Havens.spec("arena_verdant_haven").at), port.distance_to(Havens.spec("arena_violet_haven").at), 1.0, "As far from either haven")


func test_a_trader_sells_only_where_it_is_welcome():
	var back: Dictionary = Market.best_trade("station_arena_home", "verdant")
	assert_true(Havens.welcome("verdant", str(back.get("to", ""))), "Verdant only sells where it is welcome")
	assert_ne(back.get("to"), "arena_raider_den", "Never to raiders")
	assert_true(Market.best_trade("arena_raider_den", "raiders").empty(), "The den sells nothing")


func test_a_trade_round_pays_at_any_markup():
	var verdant_alloys: float = 60.0 * Havens.sells("arena_verdant_haven").commodity_alloys * (1.0 + Constants.PRICE_MARKUP_MAX)
	var port_alloys: float = 60.0 * Havens.buys("station_arena_home", "commodity_alloys") * Constants.PRICE_CARGO_SELL_SHARE
	assert_gt(port_alloys, verdant_alloys * 0.9, "Bought dearest, sold cheapest: about even at worst")


func test_traders_are_their_own_family():
	var genome: Dictionary = Genome.seed_genome(Constants.EVO_FACTION_SEEDS[8])  # The heavy trader, armed
	assert_eq(Genome.family(Genome.niche(genome)), "trader")
	assert_true(Genome.niche(genome).ends_with("|trader|-"), "Its guns make no range niche: " + Genome.niche(genome))
	genome.behavior.trade = 0.0
	assert_ne(Genome.family(Genome.niche(genome)), "trader", "Not without the gene")


func test_only_factions_with_somewhere_to_trade_keep_the_gene():
	assert_true(Havens.trades("verdant") and Havens.trades("violet"), "Their havens and the free port sell")
	assert_false(Havens.trades("raiders"), "Nowhere that welcomes raiders sells")
	assert_false(Havens.trades("xenohive"))
	var genome: Dictionary = Genome.seed_genome(Constants.EVO_FACTION_SEEDS[8])
	var raider_id: String = Evolution._add_genome(genome.duplicate(true), "raiders", "")
	assert_eq(float(Evolution.genomes[raider_id].genome.behavior.trade), 0.0, "A raider's trade gene is kept at 0")
	assert_ne(Genome.family(Genome.niche(Evolution.genomes[raider_id].genome)), "trader")
	var verdant_id: String = Evolution._add_genome(genome.duplicate(true), "verdant", "")
	assert_eq(float(Evolution.genomes[verdant_id].genome.behavior.trade), 1.0)
	Evolution.genomes.erase(raider_id)
	Evolution.genomes.erase(verdant_id)


func test_a_hold_flies_on_across_a_save():
	var body = preload("res://src/core/agents/agent.gd").new()
	body.cargo_capacity = 100
	add_child_autofree(body)
	Evolution.live["TT-1"] = {"uid": "TT-1", "faction": "verdant", "genome_id": "none"}
	Evolution.attach_body("TT-1", body)
	body.add_cargo("commodity_biotech", 30)
	var saved: Dictionary = {}
	for record in Evolution.serialize().lives:
		if record.uid == "TT-1":
			saved = record
	assert_eq(int(saved.get("cargo", {}).get("commodity_biotech", 0)), 30, "Saved with its life")
	var again = preload("res://src/core/agents/agent.gd").new()
	again.cargo_capacity = 100
	add_child_autofree(again)
	Evolution.live["TT-1"] = saved
	Evolution.attach_body("TT-1", again)
	assert_eq(int(again.cargo.get("commodity_biotech", 0)), 30, "Back in the hold when it flies again")
	Evolution.live.erase("TT-1")
	Evolution._bodies.erase("TT-1")



func test_heavier_hulls_live_longer():
	var light: Dictionary = Genome.seed_genome(Constants.EVO_FACTION_SEEDS[6])  # Light trader
	var heavy: Dictionary = Genome.seed_genome(Constants.EVO_FACTION_SEEDS[9])  # Superheavy trader
	Evolution.genomes["TL"] = {"genome": light}
	Evolution.genomes["TH"] = {"genome": heavy}
	Evolution.live["TT-L"] = {"uid": "TT-L", "genome_id": "TL"}
	Evolution.live["TT-H"] = {"uid": "TT-H", "genome_id": "TH"}
	assert_almost_eq(Evolution.lifetime_of("TT-L"), Constants.NPC_MAX_LIFETIME, 0.1)
	assert_almost_eq(Evolution.lifetime_of("TT-H"), Constants.NPC_MAX_LIFETIME * Constants.NPC_LIFETIME_BY_WEIGHT.superheavy, 0.1)
	for key in ["TL", "TH"]:
		Evolution.genomes.erase(key)
	for key in ["TT-L", "TT-H"]:
		Evolution.live.erase(key)


func test_goods_unsold_at_retirement_count_at_cost():
	var genome: Dictionary = Genome.seed_genome(Constants.EVO_FACTION_SEEDS[7])
	var genome_id: String = Evolution._add_genome(genome, "verdant", "")
	Evolution.live["TT-R"] = {"uid": "TT-R", "faction": "verdant", "zone": "", "genome_id": genome_id, "born": Evolution.game_time,
		"cost": 1000.0, "earned": 0, "bounty": 0.0, "spent": 600.0, "cargo_cost": 600.0, "kills": 0, "victims": [],
		"damage_dealt": 0.0, "damage_taken": 0.0, "docks": 1}
	Evolution._end_life("TT-R", false, "")
	assert_almost_eq(float(Evolution.genomes[genome_id].fitness_sum), 0.0, 0.01, "Bought 600, kept 600: even (no time, no upkeep)")
	Evolution.genomes.erase(genome_id)
