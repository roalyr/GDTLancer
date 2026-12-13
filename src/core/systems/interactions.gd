# Interactions: what the player may ask of the selected NPC ship or station, the INTERACT
# button's window (InteractionWindow).
# Ships:
# - "escort": the player escorts a worker (Wages.can_escort): its share of the worker's sales.
# - "hire": an armed NPC of a faction that hires escorts (neutral or better) guards the player
#   closely, and takes HIRE_ESCORT_SHARE of the player's cargo sales and bounties within
#   ESCORT_PAY_RANGE.
# - "wing": an armed NPC (friendly) joins the player's wing: shares an equal pool of all non-patrol
#   income (player & wingman cargo sales and bounties), acts autonomously in combat/salvage/docking,
#   and jumps alongside the player across sectors.
# - "caravan": the player travels in a friendly trader's caravan (on its way, or mustering: the
#   muster is gathered at once); the trader keeps the player's pace (ShipControllerAI.get_caravan).
# Stations:
# - "patrol": armed, friendly players can accept Patrol Duty for a paying faction, highlighting its
#   pickets and accruing patrol time at its pickets and station perimeter.
# Hostile targets offer nothing. An interaction holds until the player deselects it in the window, or
# the NPC lets go (killed, despawned, hostile, or out of range for sector-local roles:
# EventBus.player_interaction_ended).

extends Reference

const Wages = preload("res://src/core/systems/wages.gd")
const Standing = preload("res://src/core/systems/standing.gd")

const KINDS = ["escort", "hire", "wing", "caravan"]
const STATION_KINDS = ["patrol"]


static func controller_of(player):
	return player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(player) else null


static func ai_of(ship):
	return ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME) if is_instance_valid(ship) and ship is Node else null


# Whether `ship` is an NPC ship the player can ask anything of at all: live, out in space, not a platform.
static func is_npc_ship(ship) -> bool:
	if not (is_instance_valid(ship) and ship is Node and ship.is_inside_tree()) or ship.get("is_wreck") or ship.get("is_docked") or ship.get("is_platform"):
		return false
	if ship.has_method("is_player") and ship.is_player():
		return false
	var ai = ai_of(ship)
	return ai != null and ai.has_method("player_role")


static func is_station(target) -> bool:
	return is_instance_valid(target) and target is Node and target.is_inside_tree() and target.is_in_group("dockable_station") and not bool(target.get("is_wreck"))


static func is_askable(target) -> bool:
	return is_npc_ship(target) or is_station(target)


static func is_allied(faction) -> bool:
	return Standing.has_standing(faction) and Standing.of(faction) >= Constants.STANDING_FRIENDLY


static func is_patrol_active(faction) -> bool:
	return faction is String and faction != "" and faction in GameState.player_patrol_factions


static func _armed(ship) -> bool:
	return is_instance_valid(ship) and ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0


static func is_wingman(ship) -> bool:
	if not is_instance_valid(ship) or ship.get("is_wreck"):
		return false
	var ai = ai_of(ship)
	return ai != null and ai.has_method("player_role") and ai.player_role() == "wing"


# Whether the player has `kind` going with `target` now.
static func is_active(player, target, kind: String) -> bool:
	if not is_instance_valid(target):
		return false
	match kind:
		"escort":
			var controller = controller_of(player)
			return controller != null and controller.get("escort_ward") == target
		"hire", "wing":
			var ai = ai_of(target)
			return ai != null and ai.has_method("player_role") and ai.player_role() == kind
		"caravan":
			var ai = ai_of(target)
			return ai != null and ai.has_method("has_player_mate") and ai.has_player_mate()
		"patrol":
			if not is_station(target):
				return false
			var faction: String = str(target.get("faction")) if target.get("faction") != null else ""
			return is_patrol_active(faction)
	return false


static func can_patrol_station(player, station) -> String:
	if not is_station(station):
		return Strings.t("interact.why.not_askable")
	var faction: String = str(station.get("faction")) if station.get("faction") != null else ""
	if Standing.is_hostile(faction):
		return Strings.t("interact.why.hostile")
	if not TemplateDatabase.factions.get(faction, {}).get("patrol_wages", false):
		return Strings.t("interact.why.station_no_patrol")
	if not is_allied(faction):
		return Strings.t("interact.why.only_allies_patrol")
	if not _armed(player):
		return Strings.t("interact.why.no_weapons")
	return ""


# Why `kind` cannot be asked of `target` now, "" if it can.
static func why_not(player, target, kind: String) -> String:
	if kind == "patrol":
		return can_patrol_station(player, target)
	if not is_npc_ship(target):
		return Strings.t("interact.why.not_askable")
	if target.has_method("is_enemy_of") and target.is_enemy_of(player):
		return Strings.t("interact.why.hostile")
	var faction = target.get("faction")
	var ai = ai_of(target)
	match kind:
		"escort":
			if not _armed(player):
				return Strings.t("interact.why.no_weapons")
			return "" if Wages.can_escort(player, target) else Strings.t("interact.why.not_worker")
		"hire", "wing":
			if kind == "hire":
				if Standing.is_hostile(faction):
					return Strings.t("interact.why.hostile")
			elif not is_allied(faction):
				return Strings.t("interact.why.only_allies_follow")
			if not _armed(target) or Wages.is_worker(target):
				return Strings.t("interact.why.not_fighter")
			if kind == "hire" and not TemplateDatabase.factions.get(faction, {}).get("escorts", false):
				return Strings.t("interact.why.faction_no_escort")
			if not is_active(player, target, "hire") and not is_active(player, target, "wing") and followers(player).size() >= Constants.PLAYER_FOLLOWERS_MAX:
				return Strings.t("interact.why.followers_full", [Constants.PLAYER_FOLLOWERS_MAX])
			return ""
		"caravan":
			if not is_allied(faction):
				return Strings.t("interact.why.only_allies_caravan")
			if not (ai.has_method("is_trader") and ai.is_trader()):
				return Strings.t("interact.why.not_trader")
			if ai.bound_for() == null and ai.mustering_at() == null:
				return Strings.t("interact.why.not_travelling")
			return ""
	return Strings.t("interact.why.unknown")


# What the window offers for `target`: [{"kind", "label", "active", "note"}], the kinds that apply now
# and those going (to deselect), in order.
static func options(player, target) -> Array:
	var found: Array = []
	var kinds: Array = STATION_KINDS if is_station(target) else KINDS
	for kind in kinds:
		var active: bool = is_active(player, target, kind)
		if active or why_not(player, target, kind) == "":
			found.append({"kind": kind, "label": Strings.t("interact.option." + kind), "active": active, "note": describe(target, kind)})
	return found


# One line on what `kind` means with `target`.
static func describe(target, kind: String) -> String:
	var escort_share: int = int(Constants.ESCORT_SHARE * 100)
	var hire_share: int = int(Constants.HIRE_ESCORT_SHARE * 100)
	var km: float = Constants.ESCORT_PAY_RANGE / 1000.0
	match kind:
		"escort":
			return Strings.t("interact.about.escort", [escort_share, km])
		"hire":
			return Strings.t("interact.about.hire", [hire_share, km])
		"wing":
			return Strings.t("interact.about.wing")
		"caravan":
			var ai = ai_of(target)
			var station = ai.bound_for() if ai != null and ai.has_method("bound_for") else null
			var where: String = str(station.get("station_name")) if is_instance_valid(station) and station.get("station_name") != null else ""
			return Strings.t("interact.about.caravan_to", [where]) if where != "" else Strings.t("interact.about.caravan")
		"patrol":
			var faction: String = str(target.get("faction")) if is_instance_valid(target) and target.get("faction") != null else ""
			var faction_name: String = TemplateDatabase.factions.get(faction, {}).get("name", faction)
			return Strings.t("interact.about.patrol", [faction_name])
	return ""


# Starts `kind` with `target`, or ends it if it is going. Returns a line for the player.
static func toggle(player, target, kind: String) -> String:
	var controller = controller_of(player)
	if controller == null:
		return ""
	if kind == "patrol":
		return _toggle_patrol(player, target)
	var ai = ai_of(target)
	if is_active(player, target, kind):
		match kind:
			"escort":
				controller.set_escort_ward(null)
			"hire", "wing":
				ai.release_player(true)
			"caravan":
				ai.dismiss_player(true)
		EventBus.emit_signal("player_interactions_changed")
		return Strings.t("interact.ended", [name_of(target), Strings.t("interact.option." + kind).capitalize()])
	var why: String = why_not(player, target, kind)
	if why != "":
		return why
	match kind:
		"escort":
			controller.set_escort_ward(target)
		"hire", "wing":
			ai.follow_player(player, kind == "wing")
		"caravan":
			for other in partners(player):  # One caravan at a time
				if other != target and is_active(player, other, "caravan"):
					ai_of(other).dismiss_player(true)
			ai.admit_player(player)
	EventBus.emit_signal("player_interactions_changed")
	return "%s: %s" % [name_of(target), describe(target, kind)]


static func _toggle_patrol(player, station) -> String:
	if not is_station(station):
		return Strings.t("interact.why.not_askable")
	var faction: String = str(station.get("faction")) if station.get("faction") != null else ""
	if is_patrol_active(faction):
		GameState.player_patrol_factions.erase(faction)
		EventBus.emit_signal("player_interactions_changed")
		return Strings.t("interact.ended", [name_of(station), Strings.t("interact.option.patrol").capitalize()])
	var why: String = can_patrol_station(player, station)
	if why != "":
		return why
	GameState.player_patrol_factions.append(faction)
	EventBus.emit_signal("player_interactions_changed")
	return "%s: %s" % [name_of(station), describe(station, "patrol")]


# The NPC ships the player is in an interaction with now, either way.
static func partners(player) -> Array:
	var found: Array = []
	if not (is_instance_valid(player) and player.is_inside_tree()):
		return found
	var controller = controller_of(player)
	var ward = controller.get("escort_ward") if controller != null else null
	if is_instance_valid(ward) and not ward.get("is_wreck"):
		found.append(ward)
	for ship in player.get_tree().get_nodes_in_group("agent_body"):
		if ship == player or ship in found or not is_instance_valid(ship) or ship.get("is_wreck"):
			continue
		var ai = ai_of(ship)
		if ai != null and ai.has_method("player_role") and (ai.player_role() != "" or ai.has_player_mate()):
			found.append(ship)
	return found


# The NPCs keeping by the player: hired or in its wing.
static func followers(player) -> Array:
	var found: Array = []
	for ship in partners(player):
		var ai = ai_of(ship)
		if ai != null and ai.has_method("player_role") and ai.player_role() != "":
			found.append(ship)
	return found


static func wingmen(player) -> Array:
	var found: Array = []
	for ship in partners(player):
		if is_wingman(ship):
			found.append(ship)
	return found


static func hired_escorts(player) -> Array:
	var found: Array = []
	for ship in partners(player):
		var ai = ai_of(ship)
		if ai != null and ai.has_method("player_role") and ai.player_role() == "hire":
			found.append(ship)
	return found


# Partners that do NOT jump with the player (escort ward, hired escorts, caravan mates).
static func non_wing_partners(player) -> Array:
	var found: Array = []
	for ship in partners(player):
		if not is_wingman(ship):
			found.append(ship)
	return found


# Silently ends all sector-local interactions (escort ward, hired escorts, caravan) before jump/unload.
static func release_sector_local(player) -> void:
	var controller = controller_of(player)
	if controller != null and is_instance_valid(controller.get("escort_ward")):
		controller.set_escort_ward(null)
	for ship in non_wing_partners(player):
		var ai = ai_of(ship)
		if ai == null:
			continue
		if ai.has_method("player_role") and ai.player_role() == "hire":
			ai.release_player(true)
		if ai.has_method("has_player_mate") and ai.has_player_mate():
			ai.dismiss_player(true)
	EventBus.emit_signal("player_interactions_changed")


static func name_of(target) -> String:
	if not is_instance_valid(target):
		return ""
	if is_station(target):
		var sname: String = str(target.get("station_name")) if target.get("station_name") != null else str(target.name)
		var fname: String = target.get_faction_name() if target.has_method("get_faction_name") else ""
		return ("%s %s" % [fname, sname]).strip_edges()
	var template = target.get("ship_template")
	var model: String = Strings.name_of(template.ship_model_name) if is_instance_valid(template) else str(target.name)
	var faction: String = target.get_faction_name() if target.has_method("get_faction_name") else ""
	return ("%s %s" % [faction, model]).strip_edges()
