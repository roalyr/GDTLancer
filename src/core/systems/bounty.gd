# Bounty: prices on ships, for everyone alike, the player included. Two kinds:
# - War: every faction pays BOUNTY_WAR_SHARE of a ship's value (Agent.get_value) for killing a ship of
#   a faction it is at war with.
# - Posted: a faction whose ship is killed posts BOUNTY_POST_SHARE of the victim's value on the killer
#   (Agent.bounties, the player's in GameState.player_bounties), and it adds up kill by kill; an ace
#   is worth hunting.
# A kill pays the killer what the victim carried that the killer can claim (claims: its own faction's
# postings and those of factions not at war with it; for the player, those of factions whose standing
# is not hostile), the war bounty once, and the victim's postings lapse. Paid on the kill: into the
# bank (the player), the life's takings (Evolution) or the wallet. Ships hunt a ship carrying a claim
# worth BOUNTY_HUNT_SHARE of their own value (Agent.is_enemy_of). The player's postings lapse when
# the ship is lost.

extends Reference

const Standing = preload("res://src/core/systems/standing.gd")
const Wages = preload("res://src/core/systems/wages.gd")


static func postings(ship) -> Dictionary:
	if not is_instance_valid(ship):
		return {}
	if ship.has_method("is_player") and ship.is_player():
		return GameState.player_bounties
	var own = ship.get("bounties")
	return own if own is Dictionary else {}


# Whether `faction` pays `ship` (a bounty it posted, or its war bounty).
static func pays(faction, ship) -> bool:
	if not (Standing.has_standing(faction) and is_instance_valid(ship)):
		return false
	if ship.has_method("is_player") and ship.is_player():
		return not Standing.is_hostile(faction)
	var own = ship.get("faction")
	if own == faction:
		return true
	return not (own in TemplateDatabase.factions[faction].get("enemies", [])) and not (faction in TemplateDatabase.factions.get(own, {}).get("enemies", []))


# Ships of one faction never price each other: a bounty another faction posted on one of them is not
# its own side's to claim (era 58: the xenohive, at war with no one, hunted their own for the
# bounties Verdant and Violet posted on them: three deaths in four were at a sibling's hands).
static func same_side(hunter, ship) -> bool:
	var own = hunter.get("faction") if is_instance_valid(hunter) else null
	return own != null and own != "" and own == ship.get("faction")


# Weapon platforms (Agent.is_platform) are no one's prey and no one's price: nothing is paid for one,
# and none carries a posting (so no ship hunts one, and none is posted for the ships it kills).
static func is_platform(ship) -> bool:
	return is_instance_valid(ship) and ship.get("is_platform") == true


# What `hunter` would be paid for killing `ship`: the postings it can claim plus the war bounty.
static func claimable(hunter, ship) -> float:
	if not (is_instance_valid(hunter) and is_instance_valid(ship)) or hunter == ship or same_side(hunter, ship) or is_platform(ship):
		return 0.0
	var total := 0.0
	var posted: Dictionary = postings(ship)
	for faction in posted:
		if pays(faction, hunter):
			total += float(posted[faction])
	return total + war_bounty(hunter, ship)


static func war_bounty(hunter, ship) -> float:
	var victim_faction = ship.get("faction")
	for faction in TemplateDatabase.factions:
		if victim_faction in TemplateDatabase.factions[faction].get("enemies", []) and pays(faction, hunter):
			return Constants.BOUNTY_WAR_SHARE * _value(ship)
	return 0.0


# `killer` killed `victim`: pays the killer, posts the victim's faction's bounty on it and clears the
# victim's postings. Returns what was paid.
static func on_kill(killer, victim) -> float:
	if not (is_instance_valid(killer) and is_instance_valid(victim)) or killer == victim:
		return 0.0
	var paid: float = claimable(killer, victim)
	var victim_faction = victim.get("faction")
	var self_defence: bool = victim.has_method("is_self_defence_for") and victim.is_self_defence_for(killer)
	if Standing.has_standing(victim_faction) and killer.get("faction") != victim_faction and not is_platform(killer) and not self_defence:
		var posted: Dictionary = postings(killer)
		var amount: float = Constants.BOUNTY_POST_SHARE * _value(victim)
		posted[victim_faction] = float(posted.get(victim_faction, 0.0)) + amount
		if killer.has_method("is_player") and killer.is_player():
			EventBus.emit_signal("announcement", Strings.t("msg.bounty_posted", [TemplateDatabase.factions[victim_faction].get("name", victim_faction), int(posted[victim_faction])]), "warning")
	postings(victim).clear()
	if paid <= 0.0:
		return 0.0
	if killer.has_method("is_player") and killer.is_player():
		var amount: int = int(round(paid))
		GameState.player_bank += amount
		EventBus.emit_signal("announcement", Strings.t("msg.bounty_paid", [amount]), "info")
		Wages.pay_player_escorts(killer, amount, "bounty")
	else:
		var ai = killer.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		var role: String = ai.player_role() if ai != null and ai.has_method("player_role") else ""
		var amount: int = int(round(paid))
		var kept: float = paid
		if role == "wing":
			var shared_out: int = Wages.pay_wing_member_income(killer, amount)
			kept = max(0.0, float(amount - shared_out))
		elif role == "hire":
			var player = Wages._live_player(killer.get_tree()) if killer.is_inside_tree() else null
			if player != null and killer.global_transform.origin.distance_to(player.global_transform.origin) <= Constants.ESCORT_PAY_RANGE:
				var player_cut: int = int(round(paid * (1.0 - Constants.HIRE_ESCORT_SHARE)))
				if player_cut > 0:
					GameState.player_bank += player_cut
					EventBus.emit_signal("announcement", Strings.t("msg.bounty_paid", [player_cut]), "info")
					kept = max(0.0, float(amount - player_cut))
		if str(killer.get("evo_uid")) == "" and killer.get("wallet") != null:
			killer.wallet += kept  # Arena pilots are paid through Evolution (agent_disabled)
		return kept
	return paid


# Whether `hunter` goes after `ship` for its price.
static func is_worth_hunting(hunter, ship) -> bool:
	if not is_instance_valid(ship):
		return false
	var on_ship: Dictionary = postings(ship)
	if on_ship.empty():
		return false
	if ship.get("is_wreck") or same_side(hunter, ship) or is_platform(ship) or is_platform(hunter):
		return false
	var own = hunter.get("faction") if is_instance_valid(hunter) else null
	if own is String and TemplateDatabase.factions.get(own, {}).get("no_standing", false):
		return false
	var posted := 0.0
	for faction in on_ship:
		if pays(faction, hunter):
			posted += float(on_ship[faction])
	return posted > 0.0 and posted >= Constants.BOUNTY_HUNT_SHARE * _value(hunter)


static func _value(ship) -> float:
	return float(ship.get_value()) if ship.has_method("get_value") else 0.0
