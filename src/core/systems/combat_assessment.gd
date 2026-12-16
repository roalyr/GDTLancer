# CombatAssessment: how a fight between two ships looks, shared by NPCs (as numbers) and the player
# (as words on the HUD), so both judge by the same rule.
#   advantage = (own time to die) / (time to kill the target), from hulls and laser damage per second.
#   desire = advantage * gain factor (what the kill is worth); NPCs fight on desire, players judge worth themselves.
# Fights can be judged 1v1 (duel_advantage: player HUD) or side against side (team_advantage:
# a ship with its friends near it against the target with its own, so NPCs weigh nearby allies).

extends Reference

const StepCache = preload("res://src/core/utils/step_cache.gd")


static func compute_advantage(own_hull: float, own_dps: float, target_hull: float, target_dps: float) -> float:
	if own_dps <= 0.0:
		return 0.0
	var time_to_kill: float = target_hull / own_dps
	var time_to_die: float = own_hull / max(target_dps, 0.001)
	return min(time_to_die / max(time_to_kill, 0.001), 100.0)


static func compute_desire(own_hull: float, own_dps: float, target_hull: float, target_dps: float, gain: float) -> float:
	var gain_factor: float = clamp(gain / Constants.AI_GAIN_REFERENCE, Constants.AI_GAIN_FACTOR_MIN, Constants.AI_GAIN_FACTOR_MAX)
	return compute_advantage(own_hull, own_dps, target_hull, target_dps) * gain_factor


static func duel_advantage(own, target) -> float:
	return compute_advantage(own.hull, own.get_damage_per_second(), target.hull, target.get_damage_per_second())


static func advantage_between(own, target) -> float:
	return duel_advantage(own, target)


# `own`'s side against `target`'s (side_of each): the advantage including nearby allies.
static func team_advantage(own, target) -> float:
	var ours: Dictionary = side_of(own)
	var theirs: Dictionary = side_of(target)
	return compute_advantage(ours.hull, ours.dps, theirs.hull, theirs.dps)


# Both independent combat metrics: 1v1 ("duel") and side-vs-side ("team").
static func assess(own, target) -> Dictionary:
	var duel: float = duel_advantage(own, target)
	var ours: Dictionary = side_of(own)
	var theirs: Dictionary = side_of(target)
	var team: float = compute_advantage(ours.hull, ours.dps, theirs.hull, theirs.dps)
	return {
		"duel": duel,
		"team": team,
		"duel_label": difficulty_label(duel),
		"team_label": difficulty_label(team),
		"own_side": ours,
		"target_side": theirs,
	}


const _SIDE_CACHE := {"frame": -1, "map": {}}


# A ship and its friends as one side: {"hull", "dps", "ships"} summed over `body` and the live,
# undocked ships of its faction within Constants.AI_TEAM_RADIUS of it (the player flies alone).
static func side_of(body) -> Dictionary:
	var cache_on: bool = StepCache.active()
	var body_id: int = body.get_instance_id() if cache_on else 0
	if cache_on:
		var frame: int = Engine.get_physics_frames()
		if _SIDE_CACHE.frame != frame:
			_SIDE_CACHE.frame = frame
			_SIDE_CACHE.map = {}
		elif _SIDE_CACHE.map.has(body_id):
			return _SIDE_CACHE.map[body_id]
	var side := {"hull": float(body.hull), "dps": float(body.get_damage_per_second()), "ships": 1}
	var faction = body.get("faction")
	var is_player_ship: bool = body.has_method("is_player") and body.is_player()
	if (not (faction is String) or faction == "" or (faction == "player" and not is_player_ship)) or not body.is_inside_tree():
		if cache_on:
			_SIDE_CACHE.map[body_id] = side
		return side
	var here: Vector3 = body.global_transform.origin
	var radius_sq: float = Constants.AI_TEAM_RADIUS * Constants.AI_TEAM_RADIUS
	for other in StepCache.group(body.get_tree(), "agent_body"):
		if other == body or other.get("is_wreck") != false or other.get("is_docked"):
			continue
		var same_side: bool = other.get("faction") == faction
		if not same_side and is_player_ship:
			var other_ai = other.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			same_side = other_ai != null and other_ai.has_method("player_role") and other_ai.player_role() != ""
		if not same_side:
			continue
		if other.global_transform.origin.distance_squared_to(here) > radius_sq:
			continue
		side.hull += float(other.hull)
		side.dps += float(other.get_damage_per_second())
		side.ships += 1
	if cache_on:
		_SIDE_CACHE.map[body_id] = side
	return side


# The fire that can bear on `charger` as it strikes `target` (damage per second; a lance charge's
# cost, Agent.charge_outlook): the target's own, and that of each of its side (as side_of) whose
# weapons reach where the strike happens; a ship busy with another (its AI's focus is someone else:
# a ward it is attacking, a fight of its own) counts AI_CHARGE_DISTRACTED_SHARE of its fire, since it
# may turn but is not watching. {"dps", "distracted": how many of them were busy elsewhere}.
static func fire_on(charger, target) -> Dictionary:
	var bodies: Array = [target]
	var faction = target.get("faction")
	if faction is String and faction != "" and faction != "player" and target.is_inside_tree():
		var here: Vector3 = target.global_transform.origin
		for other in StepCache.group(target.get_tree(), "agent_body"):
			if other == target or other == charger or other.get("faction") != faction or other.get("is_wreck") != false or other.get("is_docked"):
				continue
			if other.global_transform.origin.distance_to(here) > min(Constants.AI_TEAM_RADIUS, _reach_of(other)):
				continue  # Its guns do not reach where the strike happens
			bodies.append(other)
	var found := {"dps": 0.0, "distracted": 0}
	for body in bodies:
		var share := 1.0
		var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("get_focus"):
			var focus = ai.get_focus()
			if is_instance_valid(focus) and focus != charger:
				share = Constants.AI_CHARGE_DISTRACTED_SHARE
				found.distracted += 1
		found.dps += float(body.get_damage_per_second()) * share
	return found


static func _reach_of(body) -> float:
	var reach := 0.0
	var tools = body.get_node_or_null("ToolController")
	if tools != null and tools.has_method("get_tool_count"):
		for index in range(tools.get_tool_count()):
			reach = max(reach, tools.get_tool(index).get_max_range())
	return reach


# The player's at-a-glance read of a target.
static func difficulty_label(advantage: float) -> String:
	if advantage >= Constants.DIFFICULTY_EASY_ADVANTAGE:
		return "EASY"
	if advantage >= Constants.DIFFICULTY_EVEN_ADVANTAGE:
		return "EVEN"
	if advantage >= Constants.DIFFICULTY_HARD_ADVANTAGE:
		return "HARD"
	return "DEADLY"
