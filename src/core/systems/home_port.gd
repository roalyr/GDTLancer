# HomePort: what docking at the run's home station does: the ship is repaired (hull restored, scars
# cleared) and rearmed from the bank. The hold is not sold: the player sells it (Fitting.sell_cargo,
# sell_hold), here or at any station. Banked value is the run's score and what fitting is paid with.

extends Reference

const Market = preload("res://src/core/systems/market.gd")
const Havens = preload("res://src/core/systems/havens.gd")


static func is_home(location_id: String) -> bool:
	return location_id != "" and location_id == GameState.home_location_id


# Repairs the ship and refills its lance quiver, magazines and decoys according to the station's
# services (paid from the bank at the station's prices, as many as the bank covers). Returns
# {"repaired": hull points restored, "lances": lances bought,
# "lance_cost": WP paid, "rounds": missiles and rounds bought, "ammo_cost": WP paid, "decoys": decoys
# bought, at LAW_DECOY_VALUE each before the markup, "decoy_cost"}.
static func service(ship: Node, location_id: String = "") -> Dictionary:
	var result := {"repaired": 0.0, "lances": 0, "lance_cost": 0, "rounds": 0, "ammo_cost": 0, "decoys": 0, "decoy_cost": 0, "repair_kits": 0, "kit_cost": 0}
	if not is_instance_valid(ship):
		return result
	var loc: String = location_id if location_id != "" else (GameState.player_docked_at if GameState.player_docked_at != "" else GameState.home_location_id)
	var loc_faction: String = Havens.faction_of(loc)
	if loc_faction == "":
		loc_faction = _station_faction(loc)
	if Havens.offers(loc, "repair") and ship.has_method("repair_hull"):
		result.repaired = ship.repair_hull()
	if Havens.offers(loc, "rearm_utility"):
		for lance in (ship.get_lances() if ship.has_method("get_lances") else []):
			var price: int = Market.price(float(lance.lance.nail_value), loc, loc_faction)
			var bought: int = lance.restock(-1 if price <= 0 else int(max(0, GameState.player_bank / price)))
			result.lances += bought
			result.lance_cost += bought * price
			GameState.player_bank -= bought * price
		if ship.has_method("restock_decoys"):
			var want: int = ship.get_decoy_capacity() - ship.decoys
			var decoy_price: int = int(max(1, Market.price(float(Constants.LAW_DECOY_VALUE), loc, loc_faction)))
			var afford: int = int(min(want, max(0, GameState.player_bank / decoy_price)))
			if afford > 0:
				ship.decoys += afford
				if ship.has_method("is_player") and ship.is_player():
					GameState.player_decoys = ship.decoys
				result.decoys = afford
				result.decoy_cost = afford * decoy_price
				GameState.player_bank -= result.decoy_cost
		if ship.has_method("get_repair_kit_capacity"):
			var want_kits: int = ship.get_repair_kit_capacity() - int(ship.get("repair_kits"))
			var kit_price: int = int(max(1, Market.price(float(Constants.LAW_REPAIRER_KIT_VALUE), loc, loc_faction)))
			var afford_kits: int = int(min(want_kits, max(0, GameState.player_bank / kit_price)))
			if afford_kits > 0:
				if ship.has_method("restock_repair_kits"):
					var prev_kits: int = int(ship.get("repair_kits"))
					ship.repair_kits = prev_kits + afford_kits
					ship.set("_repair_buffer", 0.0)
				else:
					ship.repair_kits += afford_kits
				if ship.has_method("is_player") and ship.is_player():
					GameState.player_repair_kits = ship.repair_kits
				result.repair_kits = afford_kits
				result.kit_cost = afford_kits * kit_price
				GameState.player_bank -= result.kit_cost
	if Havens.offers(loc, "rearm_weapons"):
		var tools = ship.get_node_or_null("ToolController")
		if tools != null and tools.has_method("restock_ammo"):
			for index in range(tools.get_tool_count()):
				if not tools.has_magazine(index):
					continue
				var tool_template = tools.get_tool(index)
				var price: int = int(max(1, Market.price(float(tool_template.round_value), loc, loc_faction)))
				var room: int = tools.get_capacity(index) - tools.get_ammo(index)
				var take: int = int(min(room, max(0, GameState.player_bank / price)))
				if take <= 0:
					continue
				tools._set_ammo(index, tools.get_ammo(index) + take)
				result.rounds += take
				result.ammo_cost += take * price
				GameState.player_bank -= take * price
	return result


static func _station_faction(loc: String) -> String:
	var tree = Engine.get_main_loop()
	if tree is SceneTree:
		for station in tree.get_nodes_in_group("dockable_station"):
			if station.get("location_id") == loc:
				return str(station.get("faction")) if station.get("faction") != null else ""
	return ""
