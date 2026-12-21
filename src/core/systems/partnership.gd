# Partnership: single content-agnostic rule for whether two live ships are on the same side
# (same faction, or the player with an escort ward or wingman).

extends Reference

const StepCache = preload("res://src/core/utils/step_cache.gd")


static func is_player_ship(ship) -> bool:
	return is_instance_valid(ship) and ship.has_method("is_player") and ship.is_player()


static func player_ward(player):
	if not is_player_ship(player):
		return null
	var ctrl = player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
	if ctrl == null:
		return null
	var ward = ctrl.get("escort_ward")
	if is_instance_valid(ward) and not ward.get("is_wreck"):
		return ward
	return null


static func player_role(ship) -> String:
	if not is_instance_valid(ship):
		return ""
	var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	return ai.player_role() if ai != null and ai.has_method("player_role") else ""


static func is_player_partner(ship, player = null) -> bool:
	var p = player if is_instance_valid(player) else GlobalRefs.player_agent_body
	if not is_player_ship(p) or not is_instance_valid(ship) or ship == p:
		return false
	return player_ward(p) == ship or player_role(ship) != ""


static func are_same_side(a, b) -> bool:
	if not is_instance_valid(a) or not is_instance_valid(b) or a == b:
		return false
	var fa = a.get("faction")
	var fb = b.get("faction")
	if fa is String and fa != "" and fa != "player" and fa == fb:
		return true
	if is_player_ship(a) and is_player_partner(b, a):
		return true
	if is_player_ship(b) and is_player_partner(a, b):
		return true
	if is_player_partner(a) and is_player_partner(b):
		return true
	return false


static func side_members(body, radius: float = Constants.AI_TEAM_RADIUS, exclude = null) -> Array:
	if not is_instance_valid(body) or not body.is_inside_tree():
		return []
	var here: Vector3 = body.global_transform.origin
	var radius_sq: float = radius * radius
	var out: Array = []
	for other in StepCache.group(body.get_tree(), "agent_body"):
		if not is_instance_valid(other) or other == body or other == exclude or other.get("is_wreck") != false or other.get("is_docked"):
			continue
		if not are_same_side(body, other):
			continue
		if other.global_transform.origin.distance_squared_to(here) > radius_sq:
			continue
		out.append(other)
	return out
