# SectorSnapshot: captures and restores a sector's transient state (beacon heat/traffic, haven
# NPCs/sub-capitals/platforms with respawn & dock timers, and ship wrecks) on jump away / return,
# fast-forwarding decay and timers by elapsed world_time.

extends Reference

const Interp = preload("res://src/core/utils/interp.gd")


static func capture(layout: Node, haven_slots: Array, subcap_slots: Array, platform_slots: Array, tree: SceneTree) -> Dictionary:
	var beacons := {}
	if is_instance_valid(layout) and is_instance_valid(layout.get("network")):
		for beacon in layout.network.beacons:
			var heat: float = float(beacon.get("heat")) if beacon.get("heat") != null else 0.0
			var traffic: float = float(beacon.get("traffic")) if beacon.get("traffic") != null else 0.0
			if heat > 0.01 or traffic > 0.01:
				beacons[str(beacon.name)] = {"heat": heat, "traffic": traffic}
	var now: float = Evolution.game_time
	return {
		"saved_at": GameState.world_time,
		"beacons": beacons,
		"haven_slots": _capture_ship_slots(haven_slots, now),
		"subcap_slots": _capture_ship_slots(subcap_slots, now),
		"platform_slots": _capture_platform_slots(platform_slots, now),
		"wrecks": _capture_wrecks(tree),
	}


static func _capture_ship_slots(slots: Array, now: float) -> Array:
	var out: Array = []
	for slot in slots:
		var body = slot.get("body")
		if is_instance_valid(body) and body.is_inside_tree() and not body.get("is_wreck"):
			var pos: Vector3 = body.global_transform.origin
			var hull_max: float = max(float(body.get("hull_max")), 1.0)
			var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			var dock_left: float = float(ai._dock_timer) if ai != null and ai.get("_dock_timer") != null else 0.0
			var cargo: Dictionary = body.cargo.duplicate() if body.get("cargo") is Dictionary else {}
			out.append({
				"alive": true,
				"pos": [pos.x, pos.y, pos.z],
				"hull": float(body.get("hull")) / hull_max,
				"cargo": cargo,
				"docked": bool(body.get("is_docked")),
				"dock_left": dock_left,
			})
		else:
			out.append({
				"alive": false,
				"respawn_in": max(0.0, float(slot.get("ready_at", 0.0)) - now),
			})
	return out


static func _capture_platform_slots(slots: Array, now: float) -> Array:
	var out: Array = []
	for slot in slots:
		var body = slot.get("body")
		if is_instance_valid(body) and body.is_inside_tree() and not body.get("is_wreck"):
			var hull_max: float = max(float(body.get("hull_max")), 1.0)
			out.append({"alive": true, "hull": float(body.get("hull")) / hull_max})
		else:
			out.append({"alive": false, "respawn_in": max(0.0, float(slot.get("ready_at", 0.0)) - now)})
	return out


static func _capture_wrecks(tree: SceneTree) -> Array:
	if tree == null:
		return []
	var out: Array = []
	var now_ms: int = OS.get_ticks_msec()
	for body in tree.get_nodes_in_group("agent_body"):
		if not (is_instance_valid(body) and body.get("is_wreck")):
			continue
		if body.is_in_group("loose_lance") or body.is_in_group("ore_chunk") or body.get("is_platform") or (body.has_method("is_player") and body.is_player()):
			continue
		var tmpl = body.get("ship_template")
		var tmpl_id: String = str(tmpl.template_id) if tmpl != null and tmpl.get("template_id") != null else ""
		if tmpl_id == "":
			continue
		var pos: Vector3 = body.global_transform.origin
		var salvage: Dictionary = body.salvage.duplicate() if body.get("salvage") is Dictionary else {}
		out.append({
			"pos": [pos.x, pos.y, pos.z],
			"faction": str(body.get("faction")),
			"ship_template_id": tmpl_id,
			"salvage": salvage,
			"age": max(0.0, float(now_ms - int(body.get("wreck_time_ms"))) / 1000.0),
		})
		if out.size() >= Constants.WRECK_MAX:
			break
	return out


static func restore(snapshot: Dictionary, spawner: Node, layout: Node, haven_slots: Array, subcap_slots: Array, platform_slots: Array) -> void:
	if snapshot.empty() or not is_instance_valid(spawner):
		return
	var elapsed: float = max(0.0, GameState.world_time - float(snapshot.get("saved_at", GameState.world_time)))
	var now: float = Evolution.game_time

	var saved_beacons = snapshot.get("beacons", {})
	if saved_beacons is Dictionary and is_instance_valid(layout) and is_instance_valid(layout.get("network")):
		var heat_keep: float = pow(0.5, elapsed / Constants.BEACON_HEAT_HALF_LIFE)
		var traffic_keep: float = pow(0.5, elapsed / Constants.BEACON_TRAFFIC_HALF_LIFE)
		for beacon in layout.network.beacons:
			var entry = saved_beacons.get(str(beacon.name))
			if entry is Dictionary:
				beacon.heat = float(entry.get("heat", 0.0)) * heat_keep
				beacon.traffic = float(entry.get("traffic", 0.0)) * traffic_keep

	var saved_havens = snapshot.get("haven_slots", [])
	for i in range(min(haven_slots.size(), saved_havens.size())):
		var slot: Dictionary = haven_slots[i]
		var entry = saved_havens[i]
		if not (entry is Dictionary):
			continue
		if bool(entry.get("alive", false)):
			if int(slot.get("extra", 0)) > Evolution.grown_drones(str(slot.faction)):
				continue
			var body = spawner._spawn_haven_npc(layout, slot.haven, slot.faction)
			slot.body = body
			if is_instance_valid(body):
				_apply_ship_state(body, entry, elapsed, slot.haven.station)
		else:
			slot.body = null
			slot.ready_at = now + max(0.0, float(entry.get("respawn_in", 0.0)) - elapsed)

	var saved_subcaps = snapshot.get("subcap_slots", [])
	for i in range(min(subcap_slots.size(), saved_subcaps.size())):
		var slot: Dictionary = subcap_slots[i]
		var entry = saved_subcaps[i]
		if not (entry is Dictionary):
			continue
		if bool(entry.get("alive", false)) and not slot.archetypes.empty():
			var pick: String = str(slot.archetypes[randi() % slot.archetypes.size()])
			var body = spawner._spawn_haven_life(layout, slot.haven, slot.faction, Evolution.begin_subcapital_life(slot.faction, slot.haven.id, pick))
			slot.body = body
			if is_instance_valid(body):
				_apply_ship_state(body, entry, elapsed, slot.haven.station)
		else:
			slot.body = null
			slot.ready_at = now + max(0.0, float(entry.get("respawn_in", 0.0)) - elapsed)

	var saved_platforms = snapshot.get("platform_slots", [])
	for i in range(min(platform_slots.size(), saved_platforms.size())):
		var slot: Dictionary = platform_slots[i]
		var entry = saved_platforms[i]
		if not (entry is Dictionary):
			continue
		if bool(entry.get("alive", false)):
			var body = spawner.spawn_platform(slot.haven.station, str(slot.haven.faction), slot.at)
			slot.body = body
			if is_instance_valid(body):
				body.hull = float(body.hull_max) * clamp(float(entry.get("hull", 1.0)), 0.05, 1.0)
		else:
			slot.body = null
			slot.ready_at = now + max(0.0, float(entry.get("respawn_in", 0.0)) - elapsed)

	var now_ms: int = OS.get_ticks_msec()
	for w in snapshot.get("wrecks", []):
		if not (w is Dictionary):
			continue
		var total_age: float = float(w.get("age", 0.0)) + elapsed
		if total_age >= Constants.SECTOR_SNAPSHOT_WRECK_TTL:
			continue
		var pos_arr = w.get("pos", [0.0, 0.0, 0.0])
		if not (pos_arr is Array and pos_arr.size() == 3):
			continue
		var pos := Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
		var body = spawner.spawn_npc_from_template(Constants.NPC_BASE_TEMPLATE_PATH, pos, {
			"faction": str(w.get("faction", "")),
			"ship_template_id": str(w.get("ship_template_id", "")),
		})
		if is_instance_valid(body):
			body.become_wreck(true)
			var salvage = w.get("salvage", {})
			body.salvage = salvage.duplicate() if salvage is Dictionary else {}
			body.wreck_time_ms = now_ms - int(total_age * 1000.0)


static func _apply_ship_state(body: RigidBody, entry: Dictionary, elapsed: float, station: Spatial) -> void:
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	var hull_share: float = clamp(float(entry.get("hull", 1.0)), 0.05, 1.0)
	var docked: bool = bool(entry.get("docked", false))
	var dock_left: float = float(entry.get("dock_left", 0.0))
	if docked and elapsed < dock_left:
		body.hull = float(body.hull_max) * hull_share
		if ai != null and ai.get("_dock_timer") != null:
			ai._dock_timer = dock_left - elapsed
		return
	if body.has_method("undock"):
		body.undock()
	if docked:
		body.hull = float(body.hull_max)
	else:
		body.hull = float(body.hull_max) * hull_share
		var cargo = entry.get("cargo", {})
		if cargo is Dictionary and body.has_method("add_cargo"):
			for cid in body.cargo.keys():
				if cid != Constants.FUEL_COMMODITY:
					body.cargo.erase(cid)
			for cid in cargo:
				body.add_cargo(str(cid), int(cargo[cid]))
	if ai != null and ai.has_method("_change_state"):
		ai._change_state(ai.AIState.PATROL)
	if not docked and elapsed < Constants.SECTOR_SNAPSHOT_SCATTER_AFTER:
		var pos_arr = entry.get("pos", [])
		if pos_arr is Array and pos_arr.size() == 3:
			body.global_transform.origin = Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
			Interp.placed(body)
	elif is_instance_valid(station):
		var scatter := Vector3(rand_range(-1, 1), rand_range(-0.3, 0.3), rand_range(-1, 1)).normalized() * rand_range(300.0, Constants.AI_PATROL_RADIUS)
		body.global_transform.origin = station.global_transform.origin + scatter
		Interp.placed(body)
