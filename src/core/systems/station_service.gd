# StationService: unified docking service for every ship (player, haven NPCs, travellers).
# Handles cargo sale (for NPCs), escort/wing income sharing, hull repair, consumable rearm,
# patrol wages, and trade-cargo purchasing through one shared contract.

extends Reference

const Market = preload("res://src/core/systems/market.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const Wages = preload("res://src/core/systems/wages.gd")


static func station_faction(location_id: String) -> String:
	var loc_faction: String = Havens.faction_of(location_id)
	if loc_faction != "":
		return loc_faction
	var tree = Engine.get_main_loop()
	if tree is SceneTree:
		for station in tree.get_nodes_in_group("dockable_station"):
			if station.get("location_id") == location_id:
				return str(station.get("faction")) if station.get("faction") != null else ""
	return ""


static func service_docked_ship(ship: Node, location_id: String, sell_cargo: bool = false, apply_npc_wallet: bool = true) -> Dictionary:
	var result := {
		"repaired": 0.0,
		"lances": 0, "lance_cost": 0,
		"rounds": 0, "ammo_cost": 0,
		"decoys": 0, "decoy_cost": 0,
		"repair_kits": 0, "kit_cost": 0,
		"rearm_cost": 0,
		"sold_value": 0, "sold_units": 0, "delivered_mass": 0.0,
		"goods_cost": 0.0, "escort_share": 0, "wing_share": 0,
		"patrol_wage": 0, "net_value": 0,
	}
	if not is_instance_valid(ship):
		return result
	var is_player_ship: bool = ship.has_method("is_player") and ship.is_player()
	var loc_faction: String = station_faction(location_id)
	var evo_uid: String = str(ship.get("evo_uid")) if ship.get("evo_uid") != null else ""
	if sell_cargo and not is_player_ship:
		var sale: Dictionary = Market.hold_value(ship, location_id)
		var value: int = int(sale.value)
		var units: int = int(sale.units)
		var held: int = 0
		for commodity_id in ship.cargo:
			held += int(ship.cargo[commodity_id]) if commodity_id != Constants.FUEL_COMMODITY else 0
		var tracked_cost: float = 0.0
		if evo_uid != "" and Evolution.live.has(evo_uid):
			tracked_cost = float(Evolution.live[evo_uid].get("cargo_cost", 0.0))
		elif ship.get("cargo_cost") != null:
			tracked_cost = float(ship.get("cargo_cost"))
		var goods_cost: float = tracked_cost * (float(units) / max(held, 1))
		for commodity_id in sale.sold:
			ship.remove_cargo(commodity_id, int(ship.cargo.get(commodity_id, 0)))
		if ship.get("cargo_cost") != null:
			ship.cargo_cost = max(0.0, float(ship.cargo_cost) - goods_cost)
		var escort_share: int = Wages.pay_escorts(ship, int(max(value - goods_cost, 0.0)))
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		var is_wing: bool = ai != null and ai.has_method("player_role") and ai.player_role() == "wing"
		var wing_share: int = Wages.pay_wing_member_income(ship, int(max(value - goods_cost - escort_share, 0.0))) if is_wing else 0
		result.sold_value = value
		result.sold_units = units
		result.delivered_mass = float(sale.mass)
		result.goods_cost = goods_cost
		result.escort_share = escort_share
		result.wing_share = wing_share
	if Havens.offers(location_id, "repair") and ship.has_method("repair_hull"):
		result.repaired = ship.repair_hull()
	var offer_utility: bool = Havens.offers(location_id, "rearm_utility")
	var offer_weapons: bool = Havens.offers(location_id, "rearm_weapons")
	if (offer_utility or offer_weapons) and ship.has_method("restock_charges"):
		var rearm: Dictionary
		if is_player_ship:
			rearm = ship.restock_charges(offer_utility, offer_weapons, GameState.player_bank, location_id, loc_faction)
			GameState.player_bank -= int(rearm.get("total_cost", 0))
		else:
			rearm = ship.restock_charges(offer_utility, offer_weapons)
		for key in ["lances", "lance_cost", "rounds", "ammo_cost", "decoys", "decoy_cost", "repair_kits", "kit_cost"]:
			result[key] = int(rearm.get(key, 0))
		result.rearm_cost = int(rearm.get("total_cost", 0))
	if not is_player_ship and ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0 \
			and loc_faction != "" and loc_faction == str(ship.get("faction")):
		result.patrol_wage = Wages.patrol_wage(loc_faction, ship.get_value(), Wages.take_patrol_time(ship, loc_faction))
	result.net_value = int(result.sold_value) - int(result.escort_share) - int(result.wing_share) + int(result.patrol_wage)
	if not is_player_ship and apply_npc_wallet and int(result.net_value) > 0 and ship.get("wallet") != null:
		ship.wallet += float(result.net_value)
	return result


static func buy_trade_cargo(ship: Node, location_id: String, deduct_wallet: bool = true) -> Dictionary:
	if not is_instance_valid(ship):
		return {}
	var trade: Dictionary = Market.best_trade(location_id, str(ship.faction))
	if trade.empty():
		return {}
	var price: int = int(trade.price)
	var funds: float = ship.get_funds() if ship.has_method("get_funds") else float(ship.get("wallet"))
	var afford: int = int(floor(max(funds, 0.0) / max(price, 1)))
	var units: int = ship.add_cargo(str(trade.commodity), min(afford, ship.get_free_cargo()))
	if units <= 0:
		return {}
	var cost: int = units * price
	if ship.get("cargo_cost") != null:
		ship.cargo_cost += float(cost)
	if deduct_wallet and ship.get("wallet") != null:
		ship.wallet = max(0.0, float(ship.wallet) - float(cost))
	return {
		"units": units,
		"cost": cost,
		"commodity": str(trade.commodity),
		"price": price,
		"to": str(trade.to),
		"sale": int(trade.sale),
	}
