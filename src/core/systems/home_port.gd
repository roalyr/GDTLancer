# HomePort: what docking at the run's home station does: the ship is repaired (hull restored, scars
# cleared) and rearmed from the bank. The hold is not sold: the player sells it (Fitting.sell_cargo,
# sell_hold), here or at any station. Banked value is the run's score and what fitting is paid with.

extends Reference

const StationService = preload("res://src/core/systems/station_service.gd")


static func is_home(location_id: String) -> bool:
	return location_id != "" and location_id == GameState.home_location_id


# Repairs the ship and refills its lance quiver, magazines, decoys, repair kits, and PD ammo
# according to the station's services (paid from the bank at the station's prices, as many as the
# bank covers).
static func service(ship: Node, location_id: String = "") -> Dictionary:
	var result := {"repaired": 0.0, "lances": 0, "lance_cost": 0, "rounds": 0, "ammo_cost": 0, "decoys": 0, "decoy_cost": 0, "repair_kits": 0, "kit_cost": 0}
	if not is_instance_valid(ship):
		return result
	var loc: String = location_id if location_id != "" else (GameState.player_docked_at if GameState.player_docked_at != "" else GameState.home_location_id)
	var res: Dictionary = StationService.service_docked_ship(ship, loc, false, false)
	for key in result.keys():
		result[key] = res[key]
	return result
