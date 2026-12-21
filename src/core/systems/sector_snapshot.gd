# SectorSnapshot: captures and restores a sector's transient state (beacon heat/traffic,
# temporary discovery/distress beacons, haven/sub-capital/platform/traffic ships with exact
# physics/resources/AI/formations/grudges, player velocity/interactions, and ship wrecks) on
# jump away / return or save / load, fast-forwarding decay and timers by elapsed world_time.

extends Reference

const Interp = preload("res://src/core/utils/interp.gd")


static func capture(layout: Node, haven_slots: Array, subcap_slots: Array, platform_slots: Array, tree: SceneTree, traffic = null, skip_wing: bool = false) -> Dictionary:
	var beacons := {}
	var temp_beacons: Array = []
	if is_instance_valid(layout) and is_instance_valid(layout.get("network")):
		var net = layout.network
		for beacon in net.beacons:
			if beacon.get("kind") in ["discovery", "distress"]:
				var ttl_left: float = float(beacon.get("expires")) - float(net.time)
				if ttl_left > 0.0:
					var pos: Vector3 = beacon.global_transform.origin
					temp_beacons.append({
						"kind": str(beacon.kind),
						"pos": [pos.x, pos.y, pos.z],
						"label": str(beacon.get("beacon_name")),
						"faction": str(beacon.get("faction")),
						"ttl_left": ttl_left,
					})
				continue
			var heat: float = float(beacon.get("heat")) if beacon.get("heat") != null else 0.0
			var traffic_val: float = float(beacon.get("traffic")) if beacon.get("traffic") != null else 0.0
			if heat > 0.01 or traffic_val > 0.01:
				beacons[str(beacon.name)] = {"heat": heat, "traffic": traffic_val}

	var id_of := _build_id_map(haven_slots, subcap_slots, platform_slots, traffic)
	var now: float = Evolution.game_time
	var travelers := {}
	if is_instance_valid(traffic) and traffic.has_method("get_live_bodies"):
		var live_bodies: Dictionary = traffic.get_live_bodies()
		for tid in live_bodies:
			var body = live_bodies[tid]
			if is_instance_valid(body) and body.is_inside_tree() and not body.get("is_wreck"):
				var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
				if skip_wing and ai != null and ai.has_method("player_role") and ai.player_role() == "wing":
					continue  # Wingmen travel in GameState.player_wing
				travelers[str(tid)] = _capture_ship_body(body, id_of)

	return {
		"saved_at": GameState.world_time,
		"beacons": beacons,
		"temp_beacons": temp_beacons,
		"haven_slots": _capture_ship_slots(haven_slots, now, id_of, skip_wing),
		"subcap_slots": _capture_ship_slots(subcap_slots, now, id_of, skip_wing),
		"platform_slots": _capture_platform_slots(platform_slots, now, id_of),
		"travelers": travelers,
		"player": _capture_player_state(id_of),
		"wrecks": _capture_wrecks(tree),
	}


static func _build_id_map(haven_slots: Array, subcap_slots: Array, platform_slots: Array, traffic) -> Dictionary:
	var id_of := {}
	if is_instance_valid(GlobalRefs.player_agent_body):
		id_of[GlobalRefs.player_agent_body.get_instance_id()] = "player"
	for i in range(haven_slots.size()):
		var body = haven_slots[i].get("body")
		if is_instance_valid(body):
			id_of[body.get_instance_id()] = "haven:%d" % i
	for i in range(subcap_slots.size()):
		var body = subcap_slots[i].get("body")
		if is_instance_valid(body):
			id_of[body.get_instance_id()] = "subcap:%d" % i
	for i in range(platform_slots.size()):
		var body = platform_slots[i].get("body")
		if is_instance_valid(body):
			id_of[body.get_instance_id()] = "platform:%d" % i
	if is_instance_valid(traffic) and traffic.has_method("get_live_bodies"):
		var live_bodies: Dictionary = traffic.get_live_bodies()
		for tid in live_bodies:
			var body = live_bodies[tid]
			if is_instance_valid(body):
				id_of[body.get_instance_id()] = "traveler:%s" % str(tid)
	return id_of


static func _vec_arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func _capture_grudges(body, id_of: Dictionary) -> Array:
	var out: Array = []
	var g = body.get("_grudges")
	if g is Dictionary:
		for iid in g:
			if id_of.has(iid):
				out.append(id_of[iid])
	return out


static func _capture_ship_body(body, id_of: Dictionary) -> Dictionary:
	var pos: Vector3 = body.global_transform.origin
	var rot: Vector3 = body.rotation_degrees
	var vel: Vector3 = body.linear_velocity if body is RigidBody else Vector3.ZERO
	var ang: Vector3 = body.angular_velocity if body is RigidBody else Vector3.ZERO
	var hull_max: float = max(float(body.get("hull_max")), 1.0)
	var power_max: float = max(float(body.get("power_max")), 1.0)
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	var dock_left: float = float(ai._dock_timer) if ai != null and ai.get("_dock_timer") != null else 0.0
	var cargo: Dictionary = body.cargo.duplicate() if body.get("cargo") is Dictionary else {}
	var bounties: Dictionary = body.bounties.duplicate() if body.get("bounties") is Dictionary else {}
	var lance_nails: Array = []
	if body.has_method("get_lances"):
		for l in body.get_lances():
			lance_nails.append(int(l.nails))
	var tool_ammo: Array = []
	var tools = body.get_node_or_null("ToolController")
	if is_instance_valid(tools) and tools.has_method("get_tool_count"):
		for i in range(tools.get_tool_count()):
			tool_ammo.append(tools.get_ammo(i))
	var tmpl = body.get("ship_template")
	var arch_name: String = str(tmpl.template_id).trim_prefix("preset_ship_archetype_") if tmpl != null and tmpl.get("template_id") != null else ""
	return {
		"alive": true,
		"archetype": arch_name,
		"pos": _vec_arr(pos),
		"rot": _vec_arr(rot),
		"vel": _vec_arr(vel),
		"ang_vel": _vec_arr(ang),
		"hull": float(body.get("hull")) / hull_max,
		"power": float(body.get("power")) / power_max,
		"cargo": cargo,
		"docked": body.get("is_docked") == true,
		"dock_left": dock_left,
		"evo_uid": str(body.get("evo_uid")) if body.get("evo_uid") != null else "",
		"faction": str(body.get("faction")) if body.get("faction") != null else "",
		"bounties": bounties,
		"grudges": _capture_grudges(body, id_of),
		"hit_by_player": body.get("_hit_by_player") == true,
		"provoked_player": body.get("_provoked_player") == true,
		"decoys": int(body.get("decoys")) if body.get("decoys") != null else 0,
		"repair_kits": int(body.get("repair_kits")) if body.get("repair_kits") != null else 0,
		"pd_ammo": int(body.get("pd_ammo")) if body.get("pd_ammo") != null else 0,
		"lance_nails": lance_nails,
		"tool_ammo": tool_ammo,
		"ai": ai.capture_snapshot_state(id_of) if ai != null and ai.has_method("capture_snapshot_state") else {},
	}


static func _capture_ship_slots(slots: Array, now: float, id_of: Dictionary, skip_wing: bool = false) -> Array:
	var out: Array = []
	for slot in slots:
		var body = slot.get("body")
		if is_instance_valid(body) and body.is_inside_tree() and not body.get("is_wreck"):
			var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			if skip_wing and ai != null and ai.has_method("player_role") and ai.player_role() == "wing":
				out.append({"alive": false, "respawn_in": 0.0})
			else:
				out.append(_capture_ship_body(body, id_of))
		else:
			out.append({
				"alive": false,
				"respawn_in": max(0.0, float(slot.get("ready_at", 0.0)) - now),
			})
	return out


static func _capture_platform_slots(slots: Array, now: float, id_of: Dictionary) -> Array:
	var out: Array = []
	for slot in slots:
		var body = slot.get("body")
		if is_instance_valid(body) and body.is_inside_tree() and not body.get("is_wreck"):
			var hull_max: float = max(float(body.get("hull_max")), 1.0)
			out.append({
				"alive": true,
				"hull": float(body.get("hull")) / hull_max,
				"grudges": _capture_grudges(body, id_of),
			})
		else:
			out.append({"alive": false, "respawn_in": max(0.0, float(slot.get("ready_at", 0.0)) - now)})
	return out


static func _capture_player_state(id_of: Dictionary) -> Dictionary:
	var player = GlobalRefs.player_agent_body
	if not is_instance_valid(player):
		return {}
	var ctrl = player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
	var ward = ctrl.get("escort_ward") if ctrl != null else null
	var sel = ctrl.get("_selected_target") if ctrl != null else null
	return {
		"vel": _vec_arr(player.linear_velocity) if player is RigidBody else [0.0, 0.0, 0.0],
		"ang_vel": _vec_arr(player.angular_velocity) if player is RigidBody else [0.0, 0.0, 0.0],
		"escort_ward_id": str(id_of.get(ward.get_instance_id(), "")) if is_instance_valid(ward) else "",
		"selected_target_id": str(id_of.get(sel.get_instance_id(), "")) if is_instance_valid(sel) else "",
	}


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
		var rot: Vector3 = body.rotation_degrees
		var salvage: Dictionary = body.salvage.duplicate() if body.get("salvage") is Dictionary else {}
		out.append({
			"pos": _vec_arr(pos),
			"rot": _vec_arr(rot),
			"faction": str(body.get("faction")),
			"ship_template_id": tmpl_id,
			"ship_variant": str(body.get("ship_variant")) if body.get("ship_variant") != null else "",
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
	var exact: bool = elapsed < Constants.SECTOR_SNAPSHOT_SCATTER_AFTER
	var by_id := {}
	if is_instance_valid(GlobalRefs.player_agent_body):
		by_id["player"] = GlobalRefs.player_agent_body
	var beacons := {}
	var stations := {}

	if is_instance_valid(layout) and is_instance_valid(layout.get("network")):
		var net = layout.network
		var saved_beacons = snapshot.get("beacons", {})
		var heat_keep: float = pow(0.5, elapsed / Constants.BEACON_HEAT_HALF_LIFE)
		var traffic_keep: float = pow(0.5, elapsed / Constants.BEACON_TRAFFIC_HALF_LIFE)
		for beacon in net.beacons:
			beacons[str(beacon.name)] = beacon
			if saved_beacons is Dictionary:
				var entry = saved_beacons.get(str(beacon.name))
				if entry is Dictionary:
					beacon.heat = float(entry.get("heat", 0.0)) * heat_keep
					beacon.traffic = float(entry.get("traffic", 0.0)) * traffic_keep
		for tb in snapshot.get("temp_beacons", []):
			if not (tb is Dictionary):
				continue
			var rem: float = float(tb.get("ttl_left", 0.0)) - elapsed
			if rem <= 0.0:
				continue
			var pos_arr = tb.get("pos", [])
			if not (pos_arr is Array and pos_arr.size() == 3):
				continue
			var pos := Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
			var b = null
			if str(tb.get("kind", "")) == "distress" and net.has_method("call_distress"):
				b = net.call_distress(str(tb.get("faction", "")), pos, str(tb.get("label", "")).trim_prefix("Mayday "))
			elif str(tb.get("kind", "")) == "discovery" and net.has_method("mark_discovery"):
				b = net.mark_discovery(pos, str(tb.get("label", "Wreck Signal")), true)
			if is_instance_valid(b):
				b.expires = float(net.time) + rem

	var tree: SceneTree = spawner.get_tree() if spawner.has_method("get_tree") else null
	if tree != null:
		for st in tree.get_nodes_in_group("faction_station"):
			if not is_instance_valid(st):
				continue
			if is_instance_valid(GlobalRefs.current_zone) and not GlobalRefs.current_zone.is_a_parent_of(st):
				continue
			var loc = st.get("location_id")
			if loc != null and str(loc) != "":
				stations[str(loc)] = st
			stations[str(st.name)] = st

	var link_entries: Array = []
	var saved_havens = snapshot.get("haven_slots", [])
	for i in range(min(haven_slots.size(), saved_havens.size())):
		var slot: Dictionary = haven_slots[i]
		var entry = saved_havens[i]
		if not (entry is Dictionary):
			continue
		if bool(entry.get("alive", false)):
			if int(slot.get("extra", 0)) > Evolution.grown_drones(str(slot.faction)):
				continue
			var body = _spawn_evo_slot(spawner, layout, slot.haven, slot.faction, entry, exact, "")
			slot.body = body
			if is_instance_valid(body):
				_apply_ship_state(body, entry, elapsed, slot.haven.station)
				by_id["haven:%d" % i] = body
				link_entries.append([body, entry])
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
			var saved_arch: String = str(entry.get("archetype", ""))
			var pick: String = saved_arch if saved_arch in slot.archetypes else str(slot.archetypes[randi() % slot.archetypes.size()])
			var body = _spawn_evo_slot(spawner, layout, slot.haven, slot.faction, entry, exact, pick)
			slot.body = body
			if is_instance_valid(body):
				_apply_ship_state(body, entry, elapsed, slot.haven.station)
				by_id["subcap:%d" % i] = body
				link_entries.append([body, entry])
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
				by_id["platform:%d" % i] = body
				link_entries.append([body, entry])
		else:
			slot.body = null
			slot.ready_at = now + max(0.0, float(entry.get("respawn_in", 0.0)) - elapsed)

	var traffic_node = spawner.get("traffic")
	var saved_travelers = snapshot.get("travelers", {})
	if exact and is_instance_valid(traffic_node) and traffic_node.has_method("spawn_from_snapshot") and saved_travelers is Dictionary:
		for tid in saved_travelers:
			var entry = saved_travelers[tid]
			if not (entry is Dictionary):
				continue
			var rec: Dictionary = {}
			for r in GameState.travelers:
				if str(r.get("id", "")) == str(tid):
					rec = r
					break
			if rec.empty() or str(rec.get("sector", "")) != GameState.current_sector_id or str(rec.get("status", "")) != "dwell":
				continue
			var body = traffic_node.spawn_from_snapshot(rec)
			if is_instance_valid(body):
				_apply_ship_state(body, entry, elapsed, null)
				by_id["traveler:%s" % str(tid)] = body
				link_entries.append([body, entry])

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
			"ship_variant": str(w.get("ship_variant", "")),
		})
		if is_instance_valid(body):
			var rot_arr = w.get("rot", [])
			if rot_arr is Array and rot_arr.size() == 3:
				body.rotation_degrees = Vector3(float(rot_arr[0]), float(rot_arr[1]), float(rot_arr[2]))
				Interp.placed(body)
			body.become_wreck(true)
			var salvage = w.get("salvage", {})
			body.salvage = salvage.duplicate() if salvage is Dictionary else {}
			body.wreck_time_ms = now_ms - int(total_age * 1000.0)

	if exact:
		_restore_links_and_player(link_entries, snapshot.get("player", {}), by_id, stations, beacons, elapsed)


static func _spawn_evo_slot(spawner: Node, layout: Node, haven: Dictionary, faction: String, entry: Dictionary, exact: bool, subcap_pick: String):
	var uid: String = str(entry.get("evo_uid", ""))
	if exact and uid != "" and Evolution.has_method("resume_life"):
		var resumed: Dictionary = Evolution.resume_life(uid)
		if not resumed.empty():
			return spawner._spawn_haven_life(layout, haven, faction, resumed)
	if subcap_pick != "":
		return spawner._spawn_haven_life(layout, haven, faction, Evolution.begin_subcapital_life(faction, haven.id, subcap_pick))
	return spawner._spawn_haven_npc(layout, haven, faction)


static func _apply_ship_state(body: RigidBody, entry: Dictionary, elapsed: float, station: Spatial) -> void:
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	var hull_share: float = clamp(float(entry.get("hull", 1.0)), 0.05, 1.0)
	var docked: bool = bool(entry.get("docked", false))
	var dock_left: float = float(entry.get("dock_left", 0.0))
	if docked and elapsed < dock_left:
		body.hull = float(body.hull_max) * hull_share
		if ai != null and ai.get("_dock_timer") != null:
			ai._dock_timer = dock_left - elapsed
		_apply_resources(body, entry)
		return
	if body.has_method("undock"):
		body.undock()
	if docked:
		body.hull = float(body.hull_max)
	else:
		body.hull = float(body.hull_max) * hull_share
		_apply_resources(body, entry)
	if ai != null and ai.has_method("_change_state"):
		ai._change_state(ai.AIState.PATROL)
	if not docked and elapsed < Constants.SECTOR_SNAPSHOT_SCATTER_AFTER:
		var pos_arr = entry.get("pos", [])
		if pos_arr is Array and pos_arr.size() == 3:
			body.global_transform.origin = Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
			var rot_arr = entry.get("rot", [])
			if rot_arr is Array and rot_arr.size() == 3:
				body.rotation_degrees = Vector3(float(rot_arr[0]), float(rot_arr[1]), float(rot_arr[2]))
			Interp.placed(body)
			if elapsed <= 0.01:
				var vel_arr = entry.get("vel", [])
				if vel_arr is Array and vel_arr.size() == 3:
					body.linear_velocity = Vector3(float(vel_arr[0]), float(vel_arr[1]), float(vel_arr[2]))
				var ang_arr = entry.get("ang_vel", [])
				if ang_arr is Array and ang_arr.size() == 3:
					body.angular_velocity = Vector3(float(ang_arr[0]), float(ang_arr[1]), float(ang_arr[2]))
	elif is_instance_valid(station):
		var scatter := Vector3(rand_range(-1, 1), rand_range(-0.3, 0.3), rand_range(-1, 1)).normalized() * rand_range(300.0, Constants.AI_PATROL_RADIUS)
		body.global_transform.origin = station.global_transform.origin + scatter
		Interp.placed(body)


static func _apply_resources(body: RigidBody, entry: Dictionary) -> void:
	if entry.has("power"):
		body.power = float(body.power_max) * clamp(float(entry.get("power", 1.0)), 0.0, 1.0)
	var bounties = entry.get("bounties")
	if bounties is Dictionary:
		body.bounties = bounties.duplicate()
	if entry.has("hit_by_player"):
		body.set("_hit_by_player", bool(entry.get("hit_by_player", false)))
	if entry.has("provoked_player"):
		body.set("_provoked_player", bool(entry.get("provoked_player", false)))
	if entry.has("decoys"):
		body.decoys = int(entry.get("decoys", body.decoys))
	if entry.has("repair_kits"):
		body.repair_kits = int(entry.get("repair_kits", body.repair_kits))
	if entry.has("pd_ammo"):
		body.pd_ammo = int(entry.get("pd_ammo", body.pd_ammo))
	var nails = entry.get("lance_nails", [])
	if nails is Array and body.has_method("get_lances"):
		var lances: Array = body.get_lances()
		for i in range(min(lances.size(), nails.size())):
			lances[i].nails = int(nails[i])
			if lances[i].has_method("_sync_seat_mesh"):
				lances[i]._sync_seat_mesh()
	var ammo = entry.get("tool_ammo", [])
	var tools = body.get_node_or_null("ToolController")
	if ammo is Array and is_instance_valid(tools) and tools.has_method("has_magazine"):
		for i in range(ammo.size()):
			if tools.has_magazine(i) and int(ammo[i]) >= 0:
				tools._set_ammo(i, int(ammo[i]))
	var cargo = entry.get("cargo", {})
	if cargo is Dictionary and body.has_method("add_cargo"):
		for cid in body.cargo.keys():
			if cid != Constants.FUEL_COMMODITY:
				body.cargo.erase(cid)
		for cid in cargo:
			body.add_cargo(str(cid), int(cargo[cid]))
	if body.has_method("_update_mass"):
		body._update_mass()


static func _restore_links_and_player(link_entries: Array, player_data, by_id: Dictionary, stations: Dictionary, beacons: Dictionary, elapsed: float) -> void:
	var interactions_active := false
	for pair in link_entries:
		var body = pair[0]
		var entry: Dictionary = pair[1]
		if not is_instance_valid(body):
			continue
		var grudges = entry.get("grudges", [])
		if grudges is Array and body.get("_grudges") is Dictionary:
			for gid in grudges:
				var foe = by_id.get(str(gid))
				if is_instance_valid(foe):
					body._grudges[foe.get_instance_id()] = true
		var ai_data = entry.get("ai", {})
		var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("restore_snapshot_state") and ai_data is Dictionary and not ai_data.empty():
			ai.restore_snapshot_state(ai_data, by_id, stations, beacons)
			if ai.has_method("player_role") and ai.player_role() != "":
				interactions_active = true

	var player = GlobalRefs.player_agent_body
	if is_instance_valid(player) and player_data is Dictionary and not player_data.empty():
		if not player.get("is_docked") and elapsed <= 0.01:
			var vel_arr = player_data.get("vel", [])
			if vel_arr is Array and vel_arr.size() == 3:
				player.linear_velocity = Vector3(float(vel_arr[0]), float(vel_arr[1]), float(vel_arr[2]))
			var ang_arr = player_data.get("ang_vel", [])
			if ang_arr is Array and ang_arr.size() == 3:
				player.angular_velocity = Vector3(float(ang_arr[0]), float(ang_arr[1]), float(ang_arr[2]))
		var ctrl = player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
		if ctrl != null:
			var ward = by_id.get(str(player_data.get("escort_ward_id", "")))
			if is_instance_valid(ward) and ctrl.has_method("set_escort_ward"):
				ctrl.set_escort_ward(ward)
				interactions_active = true
			var sel = by_id.get(str(player_data.get("selected_target_id", "")))
			if is_instance_valid(sel) and ctrl.has_method("_set_selected_target"):
				ctrl.call_deferred("_set_selected_target", sel)
	if interactions_active:
		EventBus.emit_signal("player_interactions_changed")


static func capture_player_wing(tree: SceneTree) -> Array:
	var out: Array = []
	if tree == null:
		return out
	for body in tree.get_nodes_in_group("agent_body"):
		if not is_instance_valid(body) or not body.is_inside_tree() or body.get("is_wreck"):
			continue
		if body.has_method("is_player") and body.is_player():
			continue
		var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai == null or not ai.has_method("player_role") or ai.player_role() != "wing":
			continue
		var entry: Dictionary = _capture_ship_body(body, {})
		var tmpl = body.get("ship_template")
		entry["sector"] = GameState.current_sector_id
		entry["ship_template_id"] = str(tmpl.template_id) if is_instance_valid(tmpl) and tmpl.get("template_id") != null else ""
		entry["fit"] = body.fit.duplicate(true) if body.get("fit") is Dictionary else {}
		entry["ship_variant"] = str(body.get("ship_variant")) if body.get("ship_variant") != null else ""
		entry["pilot_level"] = int(body.get("pilot_level")) if body.get("pilot_level") != null else -1
		entry["wallet"] = float(body.get("wallet")) if body.get("wallet") != null else 0.0
		entry["skill"] = float(ai.get("skill")) if ai.get("skill") != null else 0.5
		entry["judgement"] = float(ai.get("judgement")) if ai.get("judgement") != null else 0.5
		entry["behavior"] = ai.get("behavior").duplicate(true) if ai.get("behavior") is Dictionary else {}
		entry["job_override"] = str(ai.get("job_override")) if ai.get("job_override") != null else ""
		out.append(entry)
	return out


static func apply_wing_snapshot(body: RigidBody, entry: Dictionary, player: Node, restore_pose: bool = false) -> void:
	if not is_instance_valid(body):
		return
	var hull_share: float = clamp(float(entry.get("hull", 1.0)), 0.05, 1.0)
	body.hull = float(body.hull_max) * hull_share
	_apply_resources(body, entry)
	if restore_pose:
		var pos_arr = entry.get("pos", [])
		if pos_arr is Array and pos_arr.size() == 3:
			body.global_transform.origin = Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
		var rot_arr = entry.get("rot", [])
		if rot_arr is Array and rot_arr.size() == 3:
			body.rotation_degrees = Vector3(float(rot_arr[0]), float(rot_arr[1]), float(rot_arr[2]))
		Interp.placed(body)
		var vel_arr = entry.get("vel", [])
		if vel_arr is Array and vel_arr.size() == 3:
			body.linear_velocity = Vector3(float(vel_arr[0]), float(vel_arr[1]), float(vel_arr[2]))
		var ang_arr = entry.get("ang_vel", [])
		if ang_arr is Array and ang_arr.size() == 3:
			body.angular_velocity = Vector3(float(ang_arr[0]), float(ang_arr[1]), float(ang_arr[2]))
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai != null and ai.has_method("join_player_wing"):
		ai.join_player_wing(player)
