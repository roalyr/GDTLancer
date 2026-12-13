# Wages: pay for guarding and patrolling, for everyone alike, the player included.
# - Escorts (NPC wards): an armed ship keeping by a worker of a faction that hires escorts is its
#   escort. When the worker sells its hold, ESCORT_SHARE of the sale goes to its escorts within
#   ESCORT_PAY_RANGE, split between them.
# - Hired Escorts (player): neutral or better armed NPCs keeping close to the player take
#   HIRE_ESCORT_SHARE each of the player's cargo sales and bounties within ESCORT_PAY_RANGE.
# - Wing (player): friendly armed NPCs in the player's wing form an equal shared income pool
#   (distance-independent) across all non-patrol income (player & wingmen cargo sales and bounties).
# - Patrols: a faction that pays patrol wages pays an armed friendly ship that docks at one of its
#   havens for time spent at its pickets (or station perimeter when on Patrol Duty) since last dock.

extends Reference

const Standing = preload("res://src/core/systems/standing.gd")


# Whether `ship` is a worker that can be escorted: a live NPC that mines or carries no weapons.
static func is_worker(ship) -> bool:
	if not (is_instance_valid(ship) and ship.is_inside_tree()) or ship.get("is_wreck") or ship.get("is_docked"):
		return false
	if ship.has_method("is_player") and ship.is_player():
		return false
	var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai == null:
		return false
	if ai.has_method("is_worker"):
		return ai.is_worker()
	return (ai.has_method("is_prospector") and ai.is_prospector()) or (ai.has_method("is_trader") and ai.is_trader()) or (ship.has_method("get_damage_per_second") and ship.get_damage_per_second() <= 0.0)


# Whether `escort` may escort `ward`: armed, the ward a worker of a faction that hires escorts, and
# its own faction's (the player: one whose standing with it is not hostile).
static func can_escort(escort, ward) -> bool:
	if not (is_instance_valid(escort) and is_worker(ward)) or escort == ward:
		return false
	var faction: String = str(ward.get("faction"))
	if not TemplateDatabase.factions.get(faction, {}).get("escorts", false):
		return false
	if not (escort.has_method("get_damage_per_second") and escort.get_damage_per_second() > 0.0):
		return false
	if escort.has_method("is_player") and escort.is_player():
		return not Standing.is_hostile(faction)
	return str(escort.get("faction")) == faction


# The ward sold its hold for `value`: its escorts in range take their share. Returns what they took.
static func pay_escorts(ward, value: int) -> int:
	var ai = ward.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME) if is_instance_valid(ward) else null
	if ai == null or not ai.has_method("get_escorts") or value <= 0:
		return 0
	var near: Array = []
	for escort in ai.get_escorts():
		if not is_instance_valid(escort) or escort.get("is_wreck") or escort.get("is_docked"):
			continue
		if escort.global_transform.origin.distance_to(ward.global_transform.origin) <= Constants.ESCORT_PAY_RANGE:
			near.append(escort)
	if near.empty():
		return 0
	var each: int = int(round(value * Constants.ESCORT_SHARE / near.size()))
	if each <= 0:
		return 0
	for escort in near:
		_pay(escort, each, Strings.t("msg.escort_pay", [_name(ward), each]))
	return each * near.size()


# The player earned `value` from cargo sales or bounties:
# 1. Hired escorts ("hire") within ESCORT_PAY_RANGE each take HIRE_ESCORT_SHARE of `value`.
# 2. The remainder is split equally across the player and all live wingmen ("wing") in the sector.
# Returns total deducted from the player's bank.
static func pay_player_escorts(player, value: int, _source_label: String = "cargo") -> int:
	if not is_instance_valid(player) or value <= 0 or not player.is_inside_tree():
		return 0
	var near_hired: Array = []
	for ship in player.get_tree().get_nodes_in_group("agent_body"):
		if ship == player or not is_instance_valid(ship) or ship.get("is_wreck"):
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai == null or not ai.has_method("player_role") or ai.player_role() != "hire":
			continue
		if ship.global_transform.origin.distance_to(player.global_transform.origin) <= Constants.ESCORT_PAY_RANGE:
			near_hired.append(ship)
	var hired_total: int = 0
	if not near_hired.empty():
		var each: int = int(round(value * Constants.HIRE_ESCORT_SHARE))
		if each > 0:
			var max_payable: int = int(min(value, max(0, GameState.player_bank)))
			for escort in near_hired:
				var take: int = int(min(each, max_payable - hired_total))
				if take <= 0:
					break
				GameState.player_bank -= take
				hired_total += take
				_pay(escort, take, "")
			if hired_total > 0:
				EventBus.emit_signal("announcement", Strings.t("msg.escorts_share", [hired_total]), "warning")
	var net: int = max(0, value - hired_total)
	var wing_total: int = share_player_income_with_wing(player, net)
	return hired_total + wing_total


# Splits `value` equally across the player and all live wingmen in the sector (distance-independent).
# Returns total paid out to wingmen.
static func share_player_income_with_wing(player, value: int) -> int:
	if not is_instance_valid(player) or value <= 0 or not player.is_inside_tree():
		return 0
	var wings: Array = _live_wingmen(player.get_tree())
	if wings.empty():
		return 0
	var each: int = int(floor(float(value) / float(wings.size() + 1)))
	if each <= 0:
		return 0
	var max_payable: int = max(0, GameState.player_bank)
	var total: int = 0
	for w in wings:
		var share: int = int(min(each, max_payable - total))
		if share <= 0:
			break
		GameState.player_bank -= share
		total += share
		_pay(w, share, "")
	if total > 0:
		EventBus.emit_signal("announcement", Strings.t("msg.wing_share_paid", [total]), "info")
	return total


# A wingman earned `value` (cargo sale profit or bounty): splits it equally across the player and
# all live wingmen in the sector. Returns total distributed to others (earner keeps `value - paid`).
static func pay_wing_member_income(earner, value: int) -> int:
	if not is_instance_valid(earner) or value <= 0 or not earner.is_inside_tree():
		return 0
	var tree: SceneTree = earner.get_tree()
	var player = _live_player(tree)
	var wings: Array = _live_wingmen(tree)
	var pool_size: int = wings.size() + (1 if player != null else 0)
	if pool_size <= 1:
		return 0
	var each: int = int(floor(float(value) / float(pool_size)))
	if each <= 0:
		return 0
	var paid_out: int = 0
	if player != null:
		GameState.player_bank += each
		paid_out += each
		EventBus.emit_signal("announcement", Strings.t("msg.wing_share_received", [_name(earner), each]), "info")
	for w in wings:
		if w == earner:
			continue
		_pay(w, each, "")
		paid_out += each
	return paid_out


static func _live_player(tree: SceneTree):
	for ship in tree.get_nodes_in_group("agent_body"):
		if is_instance_valid(ship) and not ship.get("is_wreck") and ship.has_method("is_player") and ship.is_player():
			return ship
	return null


static func _live_wingmen(tree: SceneTree) -> Array:
	var wings: Array = []
	for ship in tree.get_nodes_in_group("agent_body"):
		if not is_instance_valid(ship) or ship.get("is_wreck"):
			continue
		if ship.has_method("is_player") and ship.is_player():
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("player_role") and ai.player_role() == "wing":
			wings.append(ship)
	return wings


# `ship` was counted at `beacon` (BeaconNetwork, every `seconds`): at a picket of a faction that
# pays wages, armed, and its own or (the player) a friend of it, that is time on its patrol.
static func on_patrol(ship, beacon, seconds: float, arrived: bool) -> void:
	if beacon.kind != "patrol" or not TemplateDatabase.factions.get(beacon.faction, {}).get("patrol_wages", false):
		return
	if not (ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0):
		return
	var is_player: bool = ship.has_method("is_player") and ship.is_player()
	if is_player:
		if not Standing.has_standing(beacon.faction) or Standing.of(beacon.faction) < Constants.STANDING_FRIENDLY:
			return
	elif str(ship.get("faction")) != beacon.faction:
		return
	_add_patrol_time(ship, beacon.faction, seconds, is_player)
	if is_player and arrived:
		EventBus.emit_signal("announcement", Strings.t("msg.on_patrol", [beacon.get_display_name(), TemplateDatabase.factions[beacon.faction].get("name", beacon.faction)]), "info")


# Player on explicit Patrol Duty within range of a friendly paying station.
static func on_station_patrol(ship, station, seconds: float) -> void:
	if not (is_instance_valid(ship) and ship.has_method("is_player") and ship.is_player()):
		return
	if not (ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0):
		return
	var faction: String = str(station.get("faction")) if is_instance_valid(station) and station.get("faction") != null else ""
	if faction == "" or not TemplateDatabase.factions.get(faction, {}).get("patrol_wages", false):
		return
	if not Standing.has_standing(faction) or Standing.of(faction) < Constants.STANDING_FRIENDLY:
		return
	_add_patrol_time(ship, faction, seconds, true)


# The worker `ship` escorts now, within ESCORT_PAY_RANGE: an NPC's ward, or the player's
# (PlayerControllerShip escort_ward); null if none.
static func escorted_ward(ship):
	if not is_instance_valid(ship):
		return null
	var ward = null
	var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai != null and ai.has_method("get_ward"):
		ward = ai.get_ward()
	elif ship.has_method("is_player") and ship.is_player():
		var controller = ship.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
		ward = controller.get("escort_ward") if controller != null else null
	if not (is_instance_valid(ward) and ward.is_inside_tree()) or ward.get("is_wreck") or ward.get("is_docked"):
		return null
	if ship.has_method("is_player") and ship.is_player() and Standing.is_hostile(str(ward.get("faction"))):
		return null
	if ward.global_transform.origin.distance_to(ship.global_transform.origin) > Constants.ESCORT_PAY_RANGE:
		return null
	return ward


# `seconds` more escorting: counted with the ship's patrol time for the ward's faction (if it pays
# patrol wages). Returns the faction credited ("" if none).
static func on_escort(ship, seconds: float) -> String:
	var ward = escorted_ward(ship)
	if ward == null:
		return ""
	var faction: String = str(ward.get("faction"))
	if not TemplateDatabase.factions.get(faction, {}).get("patrol_wages", false):
		return ""
	var is_player: bool = ship.has_method("is_player") and ship.is_player()
	_add_patrol_time(ship, faction, seconds, is_player)
	return faction


static func _add_patrol_time(ship, faction: String, seconds: float, is_player: bool) -> void:
	var time: Dictionary = ship.get_meta("patrol_time") if ship.has_meta("patrol_time") else {}
	var before: float = float(time.get(faction, 0.0))
	var after: float = before + seconds
	time[faction] = after
	ship.set_meta("patrol_time", time)
	if is_player:
		GameState.player_patrol_time = time.duplicate()
		if before < Constants.PATROL_WAGE_MAX_TIME and after >= Constants.PATROL_WAGE_MAX_TIME:
			var fname: String = TemplateDatabase.factions.get(faction, {}).get("name", faction)
			EventBus.emit_signal("announcement", Strings.t("msg.patrol_cap_reached", [fname]), "warning")


# The time `ship` has patrolled for `faction` since it last took it, and starts the count over.
static func take_patrol_time(ship, faction: String) -> float:
	if not (is_instance_valid(ship) and ship.has_meta("patrol_time")):
		return 0.0
	var time: Dictionary = ship.get_meta("patrol_time")
	var seconds: float = float(time.get(faction, 0.0))
	time.erase(faction)
	if ship.has_method("is_player") and ship.is_player():
		GameState.player_patrol_time = time.duplicate()
	return seconds


# What `faction` pays a ship of `value` for `seconds` on patrol (0 if it pays no wages).
static func patrol_wage(faction: String, value: float, seconds: float) -> int:
	if not TemplateDatabase.factions.get(faction, {}).get("patrol_wages", false):
		return 0
	return int(round(value * Constants.PATROL_WAGE_SHARE_PER_HOUR * clamp(seconds, 0.0, Constants.PATROL_WAGE_MAX_TIME) / 3600.0))


static func can_collect_patrol_wage(ship, faction: String) -> bool:
	if not Standing.has_standing(faction) or Standing.of(faction) < Constants.STANDING_FRIENDLY:
		return false
	return is_instance_valid(ship) and ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0


# The player docked at `faction`'s station after `seconds` at its pickets: its patrol wage, if the
# faction thinks well enough of it and its ship is armed. Returns what was paid.
static func pay_player_patrol(ship, faction: String, seconds: float) -> int:
	if not can_collect_patrol_wage(ship, faction):
		return 0
	var wage: int = patrol_wage(faction, ship.get_value(), seconds)
	if wage > 0:
		GameState.player_bank += wage
	return wage


# Checks eligibility BEFORE taking patrol_time, so docking while neutral or unarmed preserves accrued time.
static func collect_player_patrol(ship, faction: String) -> Dictionary:
	var result := {"paid": 0, "reason": "", "owed": 0}
	if not (is_instance_valid(ship) and ship.has_meta("patrol_time")):
		return result
	var time: Dictionary = ship.get_meta("patrol_time")
	var seconds: float = float(time.get(faction, 0.0))
	if seconds < 1.0:
		return result
	var owed: int = patrol_wage(faction, ship.get_value(), seconds)
	result.owed = owed
	if owed <= 0:
		return result
	if not Standing.has_standing(faction) or Standing.of(faction) < Constants.STANDING_FRIENDLY:
		result.reason = "not_friendly"
		return result
	if not (ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0):
		result.reason = "unarmed"
		return result
	take_patrol_time(ship, faction)
	GameState.player_bank += owed
	result.paid = owed
	return result


static func _name(ship) -> String:
	var template = ship.get("ship_template")
	return Strings.name_of(template.ship_model_name) if is_instance_valid(template) else str(ship.name)


static func _pay(ship, amount: int, message: String) -> void:
	if amount <= 0:
		return
	if ship.has_method("is_player") and ship.is_player():
		GameState.player_bank += amount
		if message != "":
			EventBus.emit_signal("announcement", message, "info")
	else:
		var uid: String = str(ship.get("evo_uid"))
		if uid != "":
			Evolution.pay(uid, amount, "escort_paid")
		elif ship.get("wallet") != null:
			ship.wallet += amount
