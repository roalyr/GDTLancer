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
const Relation = preload("res://src/core/systems/relation.gd")
const Partnership = preload("res://src/core/systems/partnership.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")


class _PayoutSort:
	static func desc(a: Dictionary, b: Dictionary) -> bool:
		if int(a.payout) != int(b.payout):
			return int(a.payout) > int(b.payout)
		if bool(a.detected) != bool(b.detected):
			return bool(a.detected)
		var age_a: float = float(a.sighting.get("age", INF))
		var age_b: float = float(b.sighting.get("age", INF))
		return age_a < age_b


static func _network(node: Node):
	if not is_instance_valid(node) or not node.is_inside_tree():
		return null
	var net_script = load("res://src/scenes/game_world/sector_layout/beacon_network.gd")
	return net_script.of(node) if net_script != null else null


static func postings(ship) -> Dictionary:
	if not is_instance_valid(ship):
		return {}
	if ship.has_method("is_player") and ship.is_player():
		return GameState.player_bounties
	var own = ship.get("bounties")
	return own if own is Dictionary else {}


static func faction_pays_faction(issuer_faction: String, hunter_faction: String) -> bool:
	if not Standing.has_standing(issuer_faction) or hunter_faction == "":
		return false
	if hunter_faction == issuer_faction:
		return true
	if Relation.score(hunter_faction, issuer_faction) < Relation.RELATION_NEUTRAL:
		return false
	var issuer_spec: Dictionary = TemplateDatabase.factions.get(issuer_faction, {})
	var hunter_spec: Dictionary = TemplateDatabase.factions.get(hunter_faction, {})
	if bool(issuer_spec.get("outlaw", false)) != bool(hunter_spec.get("outlaw", false)):
		return false
	return true


# Whether `faction` pays `ship` (a bounty it posted, or its war bounty).
static func pays(faction, ship) -> bool:
	if not (Standing.has_standing(faction) and is_instance_valid(ship)):
		return false
	if ship.has_method("is_player") and ship.is_player():
		return not Relation.is_hostile(ship, faction)
	var hf = ship.get("faction")
	return hf is String and faction_pays_faction(str(faction), hf)


# Ships of one faction never price each other: a bounty another faction posted on one of them is not
# its own side's to claim (era 58: the xenohive, at war with no one, hunted their own for the
# bounties Verdant and Violet posted on them: three deaths in four were at a sibling's hands).
static func same_side(hunter, ship) -> bool:
	return Partnership.are_same_side(hunter, ship)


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


static func claimable_by_faction(hunter, ship) -> Dictionary:
	if not (is_instance_valid(hunter) and is_instance_valid(ship)) or hunter == ship or same_side(hunter, ship) or is_platform(ship):
		return {}
	var out := {}
	var posted: Dictionary = postings(ship)
	for faction in posted:
		if pays(faction, hunter) and float(posted[faction]) > 0.0:
			out[str(faction)] = int(out.get(str(faction), 0)) + int(round(float(posted[faction])))
	var victim_faction = ship.get("faction")
	var fkeys: Array = TemplateDatabase.factions.keys()
	fkeys.sort()
	for faction in fkeys:
		if victim_faction in TemplateDatabase.factions[faction].get("enemies", []) and pays(faction, hunter):
			var war_amt: int = int(round(Constants.BOUNTY_WAR_SHARE * _value(ship)))
			if war_amt > 0:
				out[str(faction)] = int(out.get(str(faction), 0)) + war_amt
			break
	return out


# `killer` killed `victim`: awards bounty vouchers to the player (redeemed at a station's JOBS tab)
# or pays NPCs immediately, posts the victim's faction's bounty on the killer, and clears the
# victim's postings. Returns what was earned/paid.
static func on_kill(killer, victim) -> float:
	if not (is_instance_valid(killer) and is_instance_valid(victim)) or killer == victim:
		return 0.0
	var is_player_killer: bool = killer.has_method("is_player") and killer.is_player()
	var per_faction: Dictionary = claimable_by_faction(killer, victim) if is_player_killer else {}
	var paid: float = claimable(killer, victim)
	var victim_faction = victim.get("faction")
	var self_defence: bool = victim.has_method("is_self_defence_for") and victim.is_self_defence_for(killer)
	var net = _network(killer)
	if net != null and net.has_method("clear_bounty_sightings"):
		net.clear_bounty_sightings(victim)
	if Standing.has_standing(victim_faction) and killer.get("faction") != victim_faction and not is_platform(killer) and not self_defence:
		var posted: Dictionary = postings(killer)
		var amount: float = Constants.BOUNTY_POST_SHARE * _value(victim)
		posted[victim_faction] = float(posted.get(victim_faction, 0.0)) + amount
		if net != null and net.has_method("report_bounty_sighting"):
			net.report_bounty_sighting(killer, str(victim_faction), victim.global_transform.origin, true)
		if is_player_killer:
			EventBus.emit_signal("announcement", Strings.t("msg.bounty_posted", [TemplateDatabase.factions[victim_faction].get("name", victim_faction), int(posted[victim_faction])]), "warning")
	postings(victim).clear()
	if paid <= 0.0:
		return 0.0
	if is_player_killer:
		var total_vouchers: int = 0
		for f in per_faction:
			var amt: int = int(per_faction[f])
			if amt > 0:
				GameState.player_bounty_claims[f] = int(GameState.player_bounty_claims.get(f, 0)) + amt
				total_vouchers += amt
		if total_vouchers > 0:
			EventBus.emit_signal("announcement", Strings.t("msg.bounty_voucher", [total_vouchers]), "info")
		return float(total_vouchers)
	else:
		var ai = killer.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		var role: String = ai.player_role() if ai != null and ai.has_method("player_role") else ""
		var amount: int = int(round(paid))
		var kept: float = paid
		if role == "wing":
			var shared_out: int = Wages.pay_wing_member_income(killer, amount)
			kept = max(0.0, float(amount - shared_out))
		if str(killer.get("evo_uid")) == "" and killer.get("wallet") != null:
			killer.wallet += kept  # Arena pilots are paid through Evolution (agent_disabled)
		return kept


static func live_wanted_ships(tree: SceneTree, hunter, kind: String = "all") -> Array:
	if tree == null or not is_instance_valid(hunter):
		return []
	var here: Vector3 = hunter.global_transform.origin
	var net = _network(hunter)
	var out: Array = []
	for ship in StepCache.group(tree, "agent_body"):
		if not is_instance_valid(ship) or ship == hunter or ship.get("is_wreck") != false or ship.get("is_docked") or is_platform(ship):
			continue
		if ship.has_method("is_player") and ship.is_player():
			continue
		if same_side(hunter, ship):
			continue
		var claimable_posted := {}
		var posted_total: int = 0
		var ship_postings: Dictionary = postings(ship)
		for f in ship_postings:
			var amt: float = float(ship_postings[f])
			if amt > 0.0 and pays(f, hunter):
				var r: int = int(round(amt))
				claimable_posted[str(f)] = r
				posted_total += r
		var war_amt: int = int(round(war_bounty(hunter, ship)))
		var war_factions: Array = []
		if war_amt > 0:
			var victim_faction = ship.get("faction")
			for f in TemplateDatabase.factions:
				if victim_faction in TemplateDatabase.factions[f].get("enemies", []) and pays(f, hunter):
					war_factions.append(str(f))
		var payout: int = 0
		var eligible: Array = []
		if kind == "posted":
			if posted_total <= 0:
				continue
			payout = posted_total
			eligible = claimable_posted.keys()
		elif kind == "war":
			if war_amt <= 0:
				continue
			payout = war_amt
			eligible = war_factions
		else:
			payout = posted_total + war_amt
			if payout <= 0:
				continue
			eligible = claimable_posted.keys()
			for wf in war_factions:
				if not (wf in eligible):
					eligible.append(wf)
		var detected: bool = hunter.has_method("detects") and hunter.detects(ship)
		var sighting: Dictionary = net.freshest_bounty_sighting(ship, eligible) if (net != null and net.has_method("freshest_bounty_sighting")) else {}
		if not detected and sighting.empty():
			continue
		out.append({
			"ship": ship,
			"payout": payout,
			"war": war_amt,
			"war_factions": war_factions,
			"posted": claimable_posted,
			"detected": detected,
			"distance": here.distance_to(ship.global_transform.origin),
			"sighting": sighting,
		})
	out.sort_custom(_PayoutSort, "desc")
	return out


static func format_sighting_text(entry: Dictionary) -> String:
	if bool(entry.get("detected", false)):
		return Strings.t("bounty.on_sensors", [float(entry.get("distance", 0.0)) / 1000.0])
	var sighting: Dictionary = entry.get("sighting", {})
	if sighting.empty():
		return ""
	var age: float = float(sighting.get("age", 0.0))
	var age_text: String = Strings.t("bounty.just_now") if age < 15.0 else Strings.t("bounty.ago", [_duration_text(age)])
	var rep_id: String = str(sighting.get("faction", ""))
	var rep_name: String = str(TemplateDatabase.factions.get(rep_id, {}).get("name", rep_id))
	return Strings.t("bounty.last_seen", [str(sighting.get("place", "")), age_text, rep_name])


static func _duration_text(seconds: float) -> String:
	var total: int = int(max(0.0, seconds))
	var hours: int = total / 3600
	var minutes: int = (total % 3600) / 60
	var secs: int = total % 60
	if hours > 0:
		return "%dh %dm" % [hours, minutes]
	if minutes > 0:
		return "%dm %ds" % [minutes, secs]
	return "%ds" % secs


static func payoff_cost(faction: String, docked_location_id: String) -> int:
	var amount: int = int(round(float(GameState.player_bounties.get(faction, 0.0))))
	if amount <= 0 or docked_location_id == "":
		return 0
	var loc_faction: String = Havens.faction_of(docked_location_id)
	if loc_faction == faction:
		return amount
	var loc_spec: Dictionary = TemplateDatabase.factions.get(loc_faction, {})
	if loc_faction == "" or bool(loc_spec.get("open_havens", false)) or bool(loc_spec.get("grey_market", false)):
		return int(ceil(float(amount) * Constants.BOUNTY_BROKER_FEE))
	return 0


static func pay_off_player_bounty(faction: String, docked_location_id: String) -> String:
	var cost: int = payoff_cost(faction, docked_location_id)
	if cost <= 0:
		return Strings.t("bounty.err.cannot_pay_here")
	if GameState.player_bank < cost:
		return Strings.t("fit.err.not_enough", [cost])
	GameState.player_bank -= cost
	GameState.player_bounties.erase(faction)
	if Standing.is_hostile(faction):
		var lift: float = Constants.BOUNTY_AMNESTY_STANDING - Standing.of(faction)
		if lift > 0.0:
			Standing.change(faction, lift)
	EventBus.emit_signal("player_interactions_changed")
	return ""


static func claim_payout(faction: String, docked_location_id: String) -> int:
	var amount: int = int(GameState.player_bounty_claims.get(faction, 0))
	if amount <= 0 or docked_location_id == "" or Standing.is_hostile(faction):
		return 0
	var loc_faction: String = Havens.faction_of(docked_location_id)
	if loc_faction == faction:
		return amount
	var loc_spec: Dictionary = TemplateDatabase.factions.get(loc_faction, {})
	if loc_faction == "" or bool(loc_spec.get("open_havens", false)) or bool(loc_spec.get("grey_market", false)):
		return int(max(1, floor(float(amount) / Constants.BOUNTY_BROKER_FEE)))
	return 0


static func redeem_player_claim(ship: Node, faction: String, docked_location_id: String) -> Dictionary:
	var raw_amount: int = int(GameState.player_bounty_claims.get(faction, 0))
	var payout: int = claim_payout(faction, docked_location_id)
	if payout <= 0:
		return {"paid": 0, "error": Strings.t("bounty.err.cannot_claim_here")}
	GameState.player_bank += payout
	GameState.player_bounty_claims.erase(faction)
	if is_instance_valid(ship):
		Wages.share_player_income_with_wing(ship, payout)
	Standing.on_player_claimed_bounty(faction, float(raw_amount))
	EventBus.emit_signal("player_interactions_changed")
	return {"paid": payout, "error": ""}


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
	var ai = hunter.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME) if is_instance_valid(hunter) else null
	if ai != null and ai.has_method("get_job") and ai.get_job() in ["trade", "mine", "scavenge"]:
		return false
	var tools = hunter.get_node_or_null("ToolController") if is_instance_valid(hunter) else null
	if tools != null and hunter.has_method("get_damage_per_second") and hunter.get_damage_per_second() <= 0.0:
		return false
	var target_is_player: bool = ship.has_method("is_player") and ship.is_player()
	var friendly_to_player: bool = target_is_player and own is String and Standing.has_standing(own) and Standing.of(own) >= Constants.STANDING_FRIENDLY
	var posted := 0.0
	for faction in on_ship:
		if friendly_to_player and faction != own:
			continue
		if pays(faction, hunter):
			posted += float(on_ship[faction])
	return posted > 0.0 and posted >= Constants.BOUNTY_HUNT_SHARE * _value(hunter)


static func _value(ship) -> float:
	return float(ship.get_value()) if ship.has_method("get_value") else 0.0
