# Relation: single continuous [-1.0, +1.0] diplomacy axis for player-faction and faction-faction
# relations, driving hostility, bounty eligibility, and docking access.

extends Reference

const RELATION_WAR = -1.0
const RELATION_CLOSED = -0.4
const RELATION_NEUTRAL = 0.0
const RELATION_OWN = 1.0


static func faction_of(actor_or_faction) -> String:
	if actor_or_faction is String:
		return actor_or_faction
	if is_instance_valid(actor_or_faction):
		if actor_or_faction.has_method("is_player") and actor_or_faction.is_player():
			return "player"
		var f = actor_or_faction.get("faction")
		return str(f) if f != null else ""
	return ""


static func score(actor_or_faction, target_or_faction, factions = null) -> float:
	var a: String = faction_of(actor_or_faction)
	var b: String = faction_of(target_or_faction)
	var db: Dictionary = TemplateDatabase.factions if factions == null else factions
	if a == b and a != "":
		return RELATION_OWN
	if a == "player" or b == "player":
		var other: String = b if a == "player" else a
		if other == "" or not db.has(other) or bool(db[other].get("no_standing", false)):
			return RELATION_NEUTRAL
		return float(GameState.player_standing.get(other, db[other].get("standing", 0.0)))
	var a_spec: Dictionary = db.get(a, {})
	var b_spec: Dictionary = db.get(b, {})
	if b in a_spec.get("enemies", []) or a in b_spec.get("enemies", []):
		return RELATION_WAR
	if bool(a_spec.get("no_standing", false)) or bool(b_spec.get("no_standing", false)):
		return RELATION_CLOSED
	if b in a_spec.get("rivals", []) or a in b_spec.get("rivals", []):
		return RELATION_CLOSED
	if bool(a_spec.get("outlaw", false)):
		if bool(a_spec.get("grey_market", false)) and (b == "" or bool(b_spec.get("grey_market", false)) or bool(b_spec.get("open_havens", false))):
			return RELATION_NEUTRAL
		return RELATION_CLOSED
	if bool(b_spec.get("outlaw", false)):
		if bool(a_spec.get("grey_market", false)) and bool(b_spec.get("grey_market", false)):
			return RELATION_NEUTRAL
		return RELATION_CLOSED
	if b == "" or bool(b_spec.get("open_havens", false)) or bool(a_spec.get("open_havens", false)):
		return RELATION_NEUTRAL
	return RELATION_CLOSED


static func is_hostile(a, b, factions = null) -> bool:
	return score(a, b, factions) <= Constants.STANDING_HOSTILE


static func can_dock(actor_or_faction, owner_faction: String, factions = null) -> bool:
	var db: Dictionary = TemplateDatabase.factions if factions == null else factions
	var a: String = faction_of(actor_or_faction)
	if a == "player":
		if owner_faction == "":
			return true
		if bool(db.get(owner_faction, {}).get("no_standing", false)):
			return false
		return not is_hostile("player", owner_faction, db)
	return score(a, owner_faction, db) >= RELATION_NEUTRAL
