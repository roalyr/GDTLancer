# Tests for StationService and Agent unified funds/cargo_cost contract.

extends GutTest

const AgentScript = preload("res://src/core/agents/agent.gd")
const StationService = preload("res://src/core/systems/station_service.gd")

var _saved_bank: int = 0
var _saved_commodities: Dictionary = {}
var _saved_markups: Dictionary = {}


func before_each():
	_saved_bank = GameState.player_bank
	_saved_commodities = TemplateDatabase.assets_commodities.duplicate()
	_saved_markups = GameState.station_markups.duplicate()
	var ore := CommodityTemplate.new()
	ore.template_id = "test_ore"
	ore.base_value = 100
	ore.unit_mass = 10.0
	var alloy := CommodityTemplate.new()
	alloy.template_id = "test_alloy"
	alloy.base_value = 200
	alloy.unit_mass = 10.0
	TemplateDatabase.assets_commodities["test_ore"] = ore
	TemplateDatabase.assets_commodities["test_alloy"] = alloy
	GameState.station_markups["ss_buy"] = 0.0
	GameState.station_markups["ss_sell"] = 0.0
	TemplateDatabase.sector_layouts["ss_sector"] = {
		"havens": [
			{
				"id": "ss_buy",
				"faction": "verdant",
				"services": {"repair": true, "rearm": true, "sells": {"test_ore": 0.5}, "buys": {}},
			},
			{
				"id": "ss_sell",
				"faction": "verdant",
				"services": {"repair": true, "rearm": true, "sells": {}, "buys": {"test_ore": 1.5}},
			},
		],
	}


func after_each():
	GameState.player_bank = _saved_bank
	TemplateDatabase.assets_commodities = _saved_commodities
	TemplateDatabase.sector_layouts.erase("ss_sector")
	GameState.station_markups = _saved_markups


func _make_ship(p_faction: String, p_is_player: bool = false) -> RigidBody:
	var body = AgentScript.new()
	body.faction = p_faction
	body.agent_type = "player" if p_is_player else "npc"
	body.hull_max = 100.0
	body.hull = 50.0
	body.cargo_capacity = 20
	body.fit_stats = {"pd_damage": 8.0, "pd_ammo": 60, "mass": 2000.0}
	body.pd_ammo = 40
	add_child_autofree(body)
	return body


func test_agent_funds_api_unifies_player_and_traveller():
	GameState.player_bank = 500
	var player := _make_ship("player", true)
	assert_almost_eq(player.get_funds(), 500.0, 0.01)
	player.credit_funds(250)
	assert_eq(GameState.player_bank, 750)
	var npc := _make_ship("verdant", false)
	npc.wallet = 300.0
	assert_almost_eq(npc.get_funds(), 300.0, 0.01)
	npc.credit_funds(120)
	assert_almost_eq(npc.wallet, 420.0, 0.01)


func test_traveller_buy_sell_repair_and_rearm_through_station_service():
	var npc := _make_ship("verdant", false)
	npc.wallet = 500.0
	var bought: Dictionary = StationService.buy_trade_cargo(npc, "ss_buy", true)
	assert_gt(int(bought.get("units", 0)), 0, "Traveller bought trade cargo")
	assert_lt(npc.wallet, 500.0, "Purchase deducted from traveller wallet")
	assert_almost_eq(npc.cargo_cost, float(bought.cost), 0.01, "Purchase recorded in cargo_cost")

	var wallet_before_sell: float = npc.wallet
	var res: Dictionary = StationService.service_docked_ship(npc, "ss_sell", true, true)
	assert_eq(int(res.sold_units), int(bought.units), "Sold full hold")
	assert_almost_eq(npc.cargo_cost, 0.0, 0.01, "cargo_cost cleared on sale")
	assert_almost_eq(float(res.repaired), 50.0, 0.01, "Hull repaired")
	assert_eq(npc.pd_ammo, 60, "PD ammo rearmed")
	assert_gt(npc.wallet, wallet_before_sell, "Net sale credited to traveller wallet")
