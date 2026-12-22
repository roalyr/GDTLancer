# Tests for Standing (the player's name with each faction) and Market (station prices).

extends GutTest

const Standing = preload("res://src/core/systems/standing.gd")
const Market = preload("res://src/core/systems/market.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")

var _saved_commodities: Dictionary = {}


func before_each():
	_saved_commodities = TemplateDatabase.assets_commodities
	GameState.reset_state()


func after_each():
	TemplateDatabase.assets_commodities = _saved_commodities
	GameState.reset_state()


func _ship(faction: String, agent_type: String = "npc") -> Node:
	var body = AgentScript.new()
	body.agent_type = agent_type
	body.faction = faction
	body.hull = 100.0
	body.hull_max = 100.0
	body.ship_template = ShipTemplate.new()
	body.ship_template.base_value = 1000  # get_value: 1000 WP
	add_child_autofree(body)
	return body


func test_standing_starts_at_the_factions_own_and_hostile_ones_attack_on_sight():
	var player = _ship("player", "player")
	assert_eq(Standing.of("verdant"), 0.0)
	assert_true(Standing.is_hostile("raiders"), "Raiders start hostile")
	assert_true(_ship("raiders").is_enemy_of(player))
	assert_false(_ship("verdant").is_enemy_of(player))
	assert_false(Standing.has_standing("xenohive"), "Factions outside the list react on the spot")


func test_the_first_hit_on_a_ship_costs_standing_once_and_a_kill_more_and_pleases_its_enemies():
	var player = _ship("player", "player")
	var victim = _ship("verdant")
	victim.apply_damage(10.0, player)
	victim.apply_damage(10.0, player)
	assert_almost_eq(Standing.of("verdant"), -Constants.STANDING_ATTACK, 0.0001, "Once per ship")
	victim.apply_damage(200.0, player)
	assert_almost_eq(Standing.of("verdant"), -Constants.STANDING_ATTACK - Constants.STANDING_KILL, 0.0001)
	var gain: float = Constants.STANDING_ATTACK_ENEMY + Constants.STANDING_KILL_ENEMY
	assert_almost_eq(Standing.of("violet"), 0.0, 0.0001, "Peaceful with Verdant")
	assert_almost_eq(Standing.of("raiders"), -1.0 + gain, 0.0001, "Raiders are at war with Verdant")
	assert_almost_eq(Standing.of("freeport"), float(TemplateDatabase.factions["freeport"].get("standing", 0.0)), 0.0001, "Not at war with Verdant: as it started")


# The rivalries the player's fights move, with the game's factions: Verdant and Violet please each
# other's rival; raiders please every faction they war on (theirs or the other's enemies list naming
# it); hitting or killing any of those pleases the raiders. Aliens have no standing.
func test_each_kill_pleases_the_victims_rivals_whichever_side_names_the_war():
	var cases = {
		"verdant": ["raiders"],
		"violet": ["raiders"],
		"freeport": ["raiders"],
		"raiders": ["freeport", "verdant", "violet"],
	}
	var player = _ship("player", "player")
	for victim_faction in cases:
		GameState.player_standing = {"verdant": 0.0, "violet": 0.0, "freeport": 0.0, "raiders": 0.0}
		var victim = _ship(victim_faction)
		victim.apply_damage(10.0, player)
		for other in ["verdant", "violet", "freeport", "raiders"]:
			var expected: float = Constants.STANDING_ATTACK_ENEMY if other in cases[victim_faction] else 0.0
			if other == victim_faction:
				expected = -Constants.STANDING_ATTACK
			assert_almost_eq(Standing.of(other), expected, 0.0001, "Hit %s: %s" % [victim_faction, other])
		victim.apply_damage(200.0, player)
		for other in cases[victim_faction]:
			assert_almost_eq(Standing.of(other), Constants.STANDING_ATTACK_ENEMY + Constants.STANDING_KILL_ENEMY, 0.0001, "Kill %s: %s pleased" % [victim_faction, other])
	assert_false("xenohive" in Standing.war_enemies("raiders"), "Aliens have no standing")


func test_kills_by_others_leave_standing_alone():
	var victim = _ship("verdant")
	victim.apply_damage(200.0, _ship("violet"))
	assert_eq(Standing.of("verdant"), 0.0)
	assert_eq(Standing.of("violet"), 0.0)


func test_enough_bad_blood_turns_a_faction_hostile():
	var player = _ship("player", "player")
	Standing.change("verdant", Constants.STANDING_HOSTILE - 0.01)
	assert_true(Standing.is_hostile("verdant"))
	assert_true(_ship("verdant").is_enemy_of(player))
	Standing.change("verdant", -5.0)
	assert_eq(Standing.of("verdant"), -1.0, "Clamped")


func test_a_station_rolls_its_markup_once_and_keeps_it():
	var markup: float = Market.markup("station_a")
	assert_between(markup, 0.0, Constants.PRICE_MARKUP_MAX)
	assert_eq(Market.markup("station_a"), markup)
	assert_true(GameState.station_markups.has("station_a"), "Saved with the game")


func test_prices_follow_value_markup_and_standing():
	GameState.station_markups = {"s": 0.2}
	assert_eq(Market.price(1000.0, "s"), 1200)
	Standing.change("verdant", 1.0)
	assert_eq(Market.price(1000.0, "s", "verdant"), int(round(1200 * (1.0 - Constants.PRICE_STANDING_SHARE))), "Trusted: cheaper")
	assert_eq(Market.part_sale_price(1000.0, "s"), 600)
	assert_eq(Market.part_sale_price(1000.0, "s", "verdant"), int(600 * (1.0 + Constants.PRICE_STANDING_SHARE)), "Trusted: pays more for parts too")


func test_a_part_never_sells_for_what_it_costs_whatever_the_standing():
	GameState.station_markups = {"s": 0.3}
	for value in [-1.0, 0.0, 1.0]:
		GameState.player_standing["verdant"] = value
		assert_true(Market.part_sale_price(1000.0, "s", "verdant") < Market.price(1000.0, "s", "verdant"), "Standing %.1f" % value)


func test_buying_and_selling_at_one_station_never_pays_whatever_the_standing():
	GameState.station_markups = {"s": 0.3}
	for value in [-1.0, -0.5, 0.0, 0.5, 1.0]:
		GameState.player_standing["verdant"] = value
		assert_true(Market.cargo_sale_price(1000.0, "s", "verdant") < Market.price(1000.0, "s", "verdant"), "Standing %.1f" % value)


func test_a_war_kill_pays_the_war_bounty_and_posts_one_on_the_killer():
	var hunter = _ship("verdant")
	var prey = _ship("raiders")
	hunter.wallet = 0.0
	prey.apply_damage(500.0, hunter)
	var war: float = Constants.BOUNTY_WAR_SHARE * prey.get_value()
	assert_true(war > 0.0)
	assert_almost_eq(prey.bounty_paid, war, 0.01)
	assert_almost_eq(hunter.wallet, war, 0.01, "Paid into the wallet")
	assert_almost_eq(float(hunter.bounties.get("raiders", 0.0)), Constants.BOUNTY_POST_SHARE * prey.get_value(), 0.01, "Raiders want it dead")


func test_the_player_collects_a_posting_from_a_faction_that_is_not_hostile_and_carries_its_own():
	var player = _ship("player", "player")
	var ace = _ship("raiders")
	ace.bounties = {"verdant": 300.0, "raiders": 50.0}
	GameState.player_bank = 0
	GameState.player_bounty_claims = {}
	ace.apply_damage(500.0, player)
	var expected_war: int = int(round(Constants.BOUNTY_WAR_SHARE * ace.get_value()))
	var expected_total: int = 300 + expected_war
	var held: int = 0
	for f in GameState.player_bounty_claims:
		held += int(GameState.player_bounty_claims[f])
	assert_eq(GameState.player_bank, 0, "Kill awards vouchers, not instant cash")
	assert_eq(held, expected_total, "Vouchers hold the claimable posted + war bounty")
	assert_true(ace.bounties.empty(), "Postings lapse with the ship")
	assert_true(GameState.player_bounties.has("raiders"), "Raiders post on the player")
	TemplateDatabase.sector_layouts["test_voucher_sector"] = {"havens": [{"id": "tv_verdant", "faction": "verdant", "services": {}}]}
	var Bounty = load("res://src/core/systems/bounty.gd")
	for f in GameState.player_bounty_claims.keys():
		Bounty.redeem_player_claim(player, f, "tv_verdant")
	TemplateDatabase.sector_layouts.erase("test_voucher_sector")
	assert_gt(GameState.player_bank, 0, "Redeeming vouchers pays bank")
	assert_true(GameState.player_bounty_claims.empty(), "Redeemed vouchers cleared")


func test_ships_hunt_a_ship_with_a_claimable_posting_worth_their_while():
	var player = _ship("player", "player")
	var hunter = _ship("verdant")
	assert_false(hunter.is_enemy_of(player))
	GameState.player_bounties = {"verdant": 1000000.0}
	assert_true(hunter.is_enemy_of(player), "Verdant pays its own postings")
	assert_true(_ship("violet").is_enemy_of(player), "Violet is not at war with Verdant: it claims Verdant's postings")
	assert_false(load("res://src/core/systems/bounty.gd").is_worth_hunting(_ship("raiders"), player), "Raiders are at war with Verdant: they do not claim Verdant's postings")


func test_a_jump_burns_fuel_by_mass_and_selling_the_hold_keeps_it():
	var scrap = CommodityTemplate.new()
	scrap.template_id = "commodity_scrap"
	scrap.base_value = 20
	TemplateDatabase.assets_commodities = {"commodity_scrap": scrap}
	var Fuel = load("res://src/core/systems/fuel.gd")
	var ship = _ship("player", "player")
	ship.cargo_capacity = 1000
	ship.mass = 6000.0
	assert_eq(Fuel.jump_cost(ship), int(ceil(6000.0 / Constants.FUEL_MASS_PER_UNIT)))
	assert_ne(Fuel.burn_for_jump(ship), "", "No fuel, no jump")
	ship.add_cargo(Constants.FUEL_COMMODITY, 100)
	ship.add_cargo("commodity_scrap", 2)
	var cost: int = Fuel.jump_cost(ship)  # The load counts
	assert_eq(Fuel.burn_for_jump(ship), "")
	assert_eq(Fuel.carried(ship), 100 - cost)
	GameState.station_markups = {"s": 0.0}
	Market.sell_hold(ship, "s")
	assert_eq(Fuel.carried(ship), 100 - cost, "Fuel stays aboard")
	assert_false(ship.cargo.has("commodity_scrap"))


func test_a_markup_is_rolled_again_once_its_time_is_up():
	var markup: float = Market.markup("s")
	var until: float = float(GameState.station_markup_until["s"])
	assert_between(until - GameState.world_time, Constants.PRICE_MARKUP_PERIOD[0], Constants.PRICE_MARKUP_PERIOD[1])
	GameState.world_time = until - 1.0
	assert_eq(Market.markup("s"), markup, "Holds till then")
	GameState.world_time = until + 1.0
	Market.markup("s")
	assert_gt(float(GameState.station_markup_until["s"]), GameState.world_time, "Rolled again, with a new time")


func test_npcs_get_the_station_cargo_price_for_their_hold_but_not_for_fuel():
	var ship = _ship("verdant")
	ship.cargo_capacity = 1000
	ship.add_cargo("commodity_tech", 3)
	ship.add_cargo(Constants.FUEL_COMMODITY, 5)
	GameState.station_markups = {"s": 0.3}
	var scrap := CommodityTemplate.new()
	scrap.template_id = "commodity_tech"
	scrap.base_value = 60
	scrap.unit_mass = 20.0
	var saved: Dictionary = TemplateDatabase.assets_commodities
	TemplateDatabase.assets_commodities = {"commodity_tech": scrap}
	var sale: Dictionary = Market.hold_value(ship, "s")
	TemplateDatabase.assets_commodities = saved
	assert_eq(int(sale.units), 3)
	assert_eq(int(sale.value), 3 * Market.cargo_sale_price(float(scrap.base_value), "s"))
	assert_almost_eq(float(sale.mass), 3 * float(scrap.unit_mass), 0.01)


func test_fighting_back_against_a_bounty_hunter_keeps_standing_and_posts_no_bounty():
	var Bounty = load("res://src/core/systems/bounty.gd")
	var player = _ship("player", "player")
	var hunter = _ship("freeport")
	GameState.player_standing["freeport"] = 0.0  # Neutral: Friendly factions ignore third-party bounties
	GameState.player_bounties = {"verdant": 1000000.0}
	assert_true(Bounty.is_worth_hunting(hunter, player), "Freeport hunter pursues Verdant bounty")
	var before: float = Standing.of("freeport")
	player.apply_damage(10.0, hunter)
	hunter.apply_damage(500.0, player)
	assert_true(hunter.is_wreck)
	assert_almost_eq(Standing.of("freeport"), before, 0.0001, "Self-defense against bounty hunter does not drop standing")
	assert_false(GameState.player_bounties.has("freeport"), "Self-defense against bounty hunter posts no new bounty")
