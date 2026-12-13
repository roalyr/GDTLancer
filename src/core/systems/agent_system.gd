# AgentSystem (AgentSpawner): spawns the player and NPC agents from AgentTemplates when a zone loads.

extends Node
const Interp = preload("res://src/core/utils/interp.gd")

const Traffic = preload("res://src/core/systems/traffic.gd")
const Offscreen = preload("res://src/core/systems/offscreen.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const PlatformController = preload("res://src/modules/piloting/platform_controller.gd")
const OreChunk = preload("res://src/scenes/game_world/celestial/ore_chunk.gd")
const LooseLance = preload("res://src/core/agents/components/loose_lance.gd")
const SectorSnapshot = preload("res://src/core/systems/sector_snapshot.gd")

var populate_sectors: bool = true  # Tests switch this off to spawn only the player.
var run_traffic: bool = true  # The evolution sim switches this off: no travellers among the evolving NPCs

var _player_agent_body: RigidBody = null
var _next_agent_uid: int = 0  # Counter for generating unique agent UIDs
var _respawn_timer: Timer = null
var traffic: Node = null  # The travelling NPCs (Traffic)
var offscreen: Node = null  # Far ships resolved by rule (Offscreen)
var _haven_slots: Array = []  # [{"haven", "faction", "body", "ready_at", "extra"}], reset per sector
var _platform_slots: Array = []  # [{"haven", "at", "body", "ready_at"}]: weapon platforms round havens (HavenMarker.platforms), reset per sector
var _subcapital_slots: Array = []  # [{"faction", "haven", "archetypes", "body", "ready_at"}]: 1-per-faction timed sub-capitals
var _active_sector_id: String = ""
var _suppress_snapshot_on_unload: bool = false
var _last_spawn_was_jump_in: bool = false


func _ready():
	pause_mode = Node.PAUSE_MODE_STOP
	GlobalRefs.set_agent_spawner(self)

	# Listen for the zone_loaded / zone_unloading signals for sector spawning and snapshots.
	EventBus.connect("zone_loaded", self, "_on_Zone_Loaded")
	EventBus.connect("zone_unloading", self, "_on_zone_unloading")

	_respawn_timer = Timer.new()
	_respawn_timer.wait_time = 1.0
	_respawn_timer.connect("timeout", self, "_on_population_tick")
	add_child(_respawn_timer)
	traffic = Traffic.new()
	traffic.name = "Traffic"
	add_child(traffic)
	offscreen = Offscreen.new()
	offscreen.name = "Offscreen"
	add_child(offscreen)


func _on_population_tick() -> void:
	if populate_sectors and run_traffic and is_instance_valid(_player_agent_body):
		traffic.tick()
	_top_up_population()


func _on_Zone_Loaded(_zone_instance, _zone_path, agent_container_node):
	if is_instance_valid(agent_container_node):
		_active_sector_id = GameState.current_sector_id
		if not is_instance_valid(_player_agent_body):
			spawn_player()
		_haven_slots = []
		_platform_slots = []
		_subcapital_slots = []
		Evolution.suspend_all()  # Ships left behind with the last sector fly again when it is back
		if populate_sectors:
			_top_up_population(true)
			_respawn_timer.start()
		if is_instance_valid(_player_agent_body):
			_spawn_player_wing(_player_agent_body.global_transform.origin, _last_spawn_was_jump_in)
	else:
		printerr("AgentSpawner Error: Agent container invalid. Cannot spawn agents.")


func spawn_player():
	var container = GlobalRefs.agent_container
	if not is_instance_valid(container):
		printerr("AgentSpawner Error: GlobalRefs.agent_container invalid.")
		return

	var player_template = load(Constants.PLAYER_DEFAULT_TEMPLATE_PATH)
	if not player_template is AgentTemplate:
		printerr("AgentSpawner Error: Failed to load Player AgentTemplate.")
		return

	var player_spawn_pos = Vector3.ZERO
	var player_spawn_rot = Vector3.ZERO
	var should_apply_spawn_rotation = false
	var is_jump_in = false
	var jump_in_anchor = Vector3.ZERO
	
	# Priority 1: Use saved position if it's not zero (loaded game)
	if GameState.player_position != Vector3.ZERO:
		player_spawn_pos = GameState.player_position
		player_spawn_rot = GameState.player_rotation
		should_apply_spawn_rotation = true
	# Priority 2: If docked, spawn at station
	elif GameState.player_docked_at != "":
		var dock_pos = _get_dock_position_in_zone(GameState.player_docked_at)
		if dock_pos != null:
			player_spawn_pos = dock_pos
		else:
			GameState.player_docked_at = ""  # No such station here: spawn undocked rather than stuck
	# Priority 3: Use zone entry point (new game or jump arrival)
	else:
		var entry: Dictionary = preload("res://src/scenes/game_world/sector_layout/sector_layout.gd").entry_of(GlobalRefs.current_zone)
		var anchor_pos: Vector3 = entry.at
		
		# Arrive the entry beacon's radius (+/- 10%) from it (no radius: the sector's jump_in_distance), on
		# the side facing the system the jump came from (scattered a little), or anywhere round it on a new game.
		var base_dist: float = entry.radius if entry.radius > 0.0 else _get_jump_in_distance_for_sector(GameState.current_sector_id)
		var random_dir = Vector3(rand_range(-1, 1), rand_range(-1, 1), rand_range(-1, 1)).normalized()
		var spawn_dir = random_dir
		if GameState.player_arrival_direction != Vector3.ZERO:
			spawn_dir = (GameState.player_arrival_direction.normalized() + random_dir * Constants.JUMP_ARRIVAL_SCATTER).normalized()
		var random_dist = rand_range(base_dist * 0.9, base_dist * 1.1)
		player_spawn_pos = anchor_pos + (spawn_dir * random_dist)
		
		is_jump_in = true
		jump_in_anchor = anchor_pos
		
		if GameState.player_arrival_direction != Vector3.ZERO:
			player_spawn_rot = GameState.player_rotation
			should_apply_spawn_rotation = true
			GameState.player_arrival_direction = Vector3.ZERO
			GameState.player_arrived_from_sector = ""
		elif GameState.player_arrived_from_sector != "":
			player_spawn_rot = GameState.player_rotation
			should_apply_spawn_rotation = true
			GameState.player_arrived_from_sector = ""

	_last_spawn_was_jump_in = is_jump_in
	var player_overrides = {
		"agent_type": "player",
		"template_id": "player",
		"ship_template_id": GameState.player_ship_template_id
	}
	var agent_uid = _get_next_agent_uid()
	
	_player_agent_body = spawn_agent(
		Constants.PLAYER_AGENT_SCENE_PATH, player_spawn_pos, player_template, player_overrides, agent_uid
	)

	if is_instance_valid(_player_agent_body):
		# Keep the player's global orientation across saved loads and sector arrivals.
		if should_apply_spawn_rotation:
			_player_agent_body.rotation_degrees = player_spawn_rot
		if not GameState.player_patrol_time.empty():
			_player_agent_body.set_meta("patrol_time", GameState.player_patrol_time.duplicate())
		
		GlobalRefs.player_agent_body = _player_agent_body
		EventBus.emit_signal("camera_set_target_requested", _player_agent_body)
		EventBus.emit_signal("player_spawned", _player_agent_body)
		
		# On jump-in trigger camera aim at target origin (coord origin or Entry point)
		if is_jump_in:
			var camera = GlobalRefs.main_camera
			if is_instance_valid(camera) and camera.has_method("set_orbit_forward_direction"):
				var look_dir = (jump_in_anchor - player_spawn_pos).normalized()
				if look_dir.length_squared() > 0.001:
					camera.set_orbit_forward_direction(look_dir)
	else:
		printerr("AgentSpawner Error: Failed to spawn player agent body!")


# Swaps the player's body for a fresh one built from GameState (a new hull bought at the home
# station). The old body goes at once, so nothing it listens for reaches it any more; the new one
# spawns, and docks, where the player is docked.
func replace_player() -> void:
	var old_body = _player_agent_body
	var old_ward = null
	var followers: Array = []
	var caravan_mates: Array = []
	if is_instance_valid(old_body):
		var ctrl = old_body.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
		if ctrl != null:
			old_ward = ctrl.get("escort_ward")
		for ship in get_tree().get_nodes_in_group("agent_body"):
			if ship == old_body or not is_instance_valid(ship) or ship.get("is_wreck"):
				continue
			var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			if ai != null and ai.has_method("player_role"):
				var role: String = ai.player_role()
				if role != "":
					followers.append({"ship": ship, "wing": role == "wing"})
				elif ai.has_method("has_player_mate") and ai.has_player_mate():
					caravan_mates.append(ship)
		EventBus.emit_signal("agent_despawning", old_body)
		var old_root: Node = old_body.get_parent() if old_body.get_parent() != GlobalRefs.agent_container else old_body
		old_root.get_parent().remove_child(old_root)
		old_root.free()
	_player_agent_body = null
	GameState.player_position = Vector3.ZERO  # At the dock, not where the old body was
	spawn_player()
	if is_instance_valid(_player_agent_body):
		if is_instance_valid(old_ward) and not old_ward.get("is_wreck"):
			var new_ctrl = _player_agent_body.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
			if new_ctrl != null and new_ctrl.has_method("set_escort_ward"):
				new_ctrl.set_escort_ward(old_ward)
		for entry in followers:
			if is_instance_valid(entry.ship) and not entry.ship.get("is_wreck"):
				var ai = entry.ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
				if ai != null and ai.has_method("follow_player"):
					ai.follow_player(_player_agent_body, entry.wing)
		for mate in caravan_mates:
			if is_instance_valid(mate) and not mate.get("is_wreck"):
				var ai = mate.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
				if ai != null and ai.has_method("admit_player"):
					ai.admit_player(_player_agent_body)
		EventBus.emit_signal("player_interactions_changed")
	if GameState.player_docked_at != "":
		EventBus.emit_signal("player_docked", GameState.player_docked_at)


# Respawns the player at home in the live sector without wiping NPCs, wrecks, or asteroid timers.
# Converts the old player wreck to a non-player wreck so it remains salvageable and subject to clear_old_wrecks().
func respawn_player_in_place() -> void:
	GameState.player_wing.clear()
	var old_body = _player_agent_body
	if is_instance_valid(old_body):
		for ship in get_tree().get_nodes_in_group("agent_body"):
			if ship == old_body or not is_instance_valid(ship):
				continue
			var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			if ai != null and ai.has_method("release_player"):
				ai.release_player(true)
			if ai != null and ai.has_method("dismiss_player"):
				ai.dismiss_player(true)
		old_body.agent_type = "npc"
		var old_root: Node = old_body.get_parent() if old_body.get_parent() != GlobalRefs.agent_container else old_body
		for holder in [old_root, old_body]:
			if is_instance_valid(holder) and holder.has_node(Constants.PLAYER_INPUT_HANDLER_NAME):
				holder.get_node(Constants.PLAYER_INPUT_HANDLER_NAME).free()
	_player_agent_body = null
	EventBus.emit_signal("player_escort_changed", null)
	EventBus.emit_signal("player_interactions_changed")
	GameState.player_position = Vector3.ZERO
	spawn_player()
	if GameState.player_docked_at != "":
		EventBus.emit_signal("player_docked", GameState.player_docked_at)


func capture_player_wing() -> void:
	GameState.player_wing = SectorSnapshot.capture_player_wing(get_tree())


func _spawn_player_wing(anchor_pos: Vector3, is_jump_in: bool = false) -> void:
	if GameState.player_wing.empty() or not is_instance_valid(_player_agent_body):
		return
	var entries: Array = GameState.player_wing.duplicate(true)
	GameState.player_wing.clear()
	var base_pos: Vector3 = anchor_pos
	if GameState.player_docked_at != "":
		var st_pos = _get_dock_position_in_zone(GameState.player_docked_at)
		if st_pos != null:
			base_pos = st_pos + Vector3(300.0, 0.0, 300.0)
	var layout = _find_layout()
	var refuges := {}
	if is_instance_valid(layout):
		for other in TemplateDatabase.factions:
			refuges[other] = layout.refuges_for(other)
	for i in range(entries.size()):
		var entry: Dictionary = entries[i]
		if not (entry is Dictionary):
			continue
		var pos_arr = entry.get("pos", [])
		var same_sector_load: bool = (not is_jump_in) and str(entry.get("sector", "")) == GameState.current_sector_id and pos_arr is Array and pos_arr.size() == 3
		var spawn_pos: Vector3
		if same_sector_load:
			spawn_pos = Vector3(float(pos_arr[0]), float(pos_arr[1]), float(pos_arr[2]))
		else:
			var angle: float = float(i) * TAU / max(entries.size(), 1)
			var offset := Vector3(cos(angle) * 320.0, rand_range(-40.0, 40.0), sin(angle) * 320.0)
			spawn_pos = base_pos + offset
		var faction: String = str(entry.get("faction", ""))
		var ship_id: String = str(entry.get("ship_template_id", ""))
		if ship_id == "":
			var arch: String = str(entry.get("archetype", ""))
			if arch != "":
				ship_id = "preset_ship_archetype_" + arch
		var evo_uid: String = str(entry.get("evo_uid", ""))
		var overrides := {
			"faction": faction,
			"ship_template_id": ship_id,
			"fit": entry.get("fit", {}),
			"evo_uid": evo_uid,
			"ship_variant": str(entry.get("ship_variant", "")),
			"skill": float(entry.get("skill", 0.5)),
			"judgement": float(entry.get("judgement", 0.5)),
			"pilot_level": int(entry.get("pilot_level", -1)),
			"behavior": entry.get("behavior", {}) if entry.get("behavior") is Dictionary else {},
			"job_override": str(entry.get("job_override", "")),
			"wallet": float(entry.get("wallet", 0.0)),
			"patrol_center": spawn_pos,
			"home_point": spawn_pos,
		}
		if is_instance_valid(layout) and is_instance_valid(layout.get("network")):
			overrides["havens"] = {
				"zone_id": "",
				"stations": refuges.get(faction, []),
				"refuges": refuges,
				"centre": layout.network.play_center,
				"radius": layout.network.play_radius,
				"territorial": TemplateDatabase.factions.get(faction, {}).has("territory"),
			}
		var body = spawn_npc_from_template(Constants.NPC_BASE_TEMPLATE_PATH, spawn_pos, overrides)
		if is_instance_valid(body):
			if evo_uid != "":
				var resumed: Dictionary = Evolution.resume_life(evo_uid)
				if not resumed.empty():
					Evolution.attach_body(evo_uid, body)
			SectorSnapshot.apply_wing_snapshot(body, entry, _player_agent_body, same_sector_load)
	EventBus.emit_signal("player_interactions_changed")


func _get_dock_position_in_zone(location_id: String):
	# Prefer the actual station instance position in the current zone.
	if location_id == "":
		return null
	if is_instance_valid(GlobalRefs.current_zone):
		var stations = get_tree().get_nodes_in_group("dockable_station")
		for station in stations:
			if not is_instance_valid(station):
				continue
			if not (station is Spatial):
				continue
			# Ensure this station belongs to the currently loaded zone.
			if not GlobalRefs.current_zone.is_a_parent_of(station):
				continue
			if station.get("location_id") == location_id:
				return station.get_undock_position() if station.has_method("get_undock_position") else station.global_transform.origin

	return null


func _get_jump_in_distance_for_sector(sector_id: String) -> float:
	var sector_template = TemplateDatabase.locations.get(sector_id)
	var sector_type = "deep_space"
	var distance = -1.0
	
	if sector_template != null:
		if sector_template is Dictionary:
			if sector_template.has("jump_in_distance"):
				distance = float(sector_template["jump_in_distance"])
			if sector_template.has("sector_type"):
				sector_type = sector_template["sector_type"]
		elif sector_template is Object:
			if "jump_in_distance" in sector_template:
				distance = float(sector_template.jump_in_distance)
			if "sector_type" in sector_template:
				sector_type = sector_template.sector_type
				
	if distance > 0.0:
		return distance
		
	# Fallback based on sector type
	match sector_type.to_lower():
		"system":
			return 20000.0
		_:
			return 5000.0


# --- NPC Population: the havens (see SectorLayout, Evolution, the sector's layout scene) ---

# Every haven slot (haven, faction, index) keeps one NPC flying from Evolution's gene pool: when
# its NPC dies or retires, a replacement undocks HAVEN_RESPAWN_DELAY later. A xenohive has extra
# slots that fill as it grows (Evolution.grown_drones). Called every second
# by the respawn timer; also clears old wrecks.
func _top_up_population(_fill: bool = false) -> void:
	if not is_instance_valid(GlobalRefs.agent_container) or not is_instance_valid(_player_agent_body):
		return
	var layout = _find_layout()
	Evolution.active = layout != null and not layout.havens.empty()
	if not Evolution.active:
		clear_old_wrecks()
		return
	if _haven_slots.empty():
		_init_haven_slots(layout)
		_init_platform_slots(layout)
		_init_subcapital_slots(layout)
		if run_traffic and GameState.sector_snapshots.has(GameState.current_sector_id):
			SectorSnapshot.restore(GameState.sector_snapshots[GameState.current_sector_id], self, layout, _haven_slots, _subcapital_slots, _platform_slots)
			GameState.sector_snapshots.erase(GameState.current_sector_id)
	var now: float = Evolution.game_time
	for slot in _haven_slots:
		var body = slot.body
		if is_instance_valid(body) and body.is_inside_tree() and not body.is_wreck:
			continue
		if body != null:  # Lost or retired: the replacement waits a little
			slot.body = null
			slot.ready_at = now + Constants.HAVEN_RESPAWN_DELAY
		if slot.extra > Evolution.grown_drones(slot.faction):
			continue  # The hive has not grown that far yet
		if now >= slot.ready_at:
			slot.body = _spawn_haven_npc(layout, slot.haven, slot.faction)
	_top_up_platforms(layout, now)
	_top_up_subcapitals(layout, now)
	clear_old_wrecks()


func suppress_next_unload_snapshot() -> void:
	_suppress_snapshot_on_unload = true
	if is_instance_valid(traffic) and traffic.has_method("suppress_next_unload_sync"):
		traffic.suppress_next_unload_sync()


func capture_active_sector() -> void:
	if not run_traffic or _active_sector_id == "":
		return
	var layout = _find_layout()
	if layout != null:
		GameState.sector_snapshots[_active_sector_id] = SectorSnapshot.capture(layout, _haven_slots, _subcapital_slots, _platform_slots, get_tree(), traffic, not GameState.player_wing.empty())
	if is_instance_valid(traffic) and traffic.has_method("sync_all"):
		traffic.sync_all()


func _on_zone_unloading(zone) -> void:
	if _suppress_snapshot_on_unload:
		_suppress_snapshot_on_unload = false
		_haven_slots.clear()
		_platform_slots.clear()
		_subcapital_slots.clear()
		_active_sector_id = ""
		return
	if not run_traffic or _active_sector_id == "" or GameState.current_zone_instance != zone:
		return
	var layout = _find_layout()
	if layout != null:
		GameState.sector_snapshots[_active_sector_id] = SectorSnapshot.capture(layout, _haven_slots, _subcapital_slots, _platform_slots, get_tree(), traffic, not GameState.player_wing.empty())
	_haven_slots.clear()
	_platform_slots.clear()
	_subcapital_slots.clear()
	_active_sector_id = ""


func _init_haven_slots(layout: Node) -> void:
	for haven in layout.havens:
		for faction in haven.factions:
			for index in range(int(haven.factions[faction]) + (Constants.XENOHIVE_DRONES_MAX if bool(TemplateDatabase.factions.get(faction, {}).get("hive_growth", false)) else 0)):
				_haven_slots.append({"haven": haven, "faction": faction, "body": null, "ready_at": 0.0, "extra": int(max(0, index - int(haven.factions[faction]) + 1))})


func _init_subcapital_slots(layout: Node) -> void:
	var seen := {}
	for haven in layout.havens:
		for faction in haven.factions:
			if seen.has(faction):
				continue
			seen[faction] = true
			var archetypes: Array = FactionRoster.subcapital_archetypes(TemplateDatabase.factions.get(faction, {}))
			if not archetypes.empty():
				_subcapital_slots.append({"faction": faction, "haven": haven, "archetypes": archetypes, "body": null, "ready_at": 0.0})


func _init_platform_slots(layout: Node) -> void:
	for haven in layout.havens:
		var count: int = int(haven.get("platforms", 0))
		for index in range(count):
			var angle: float = TAU * (float(index) + 0.5) / float(count)
			var basis: Basis = haven.station.global_transform.basis.orthonormalized()
			var at: Vector3 = haven.station.global_transform.origin + basis.xform(Vector3(cos(angle), 0.0, sin(angle)) * Constants.PLATFORM_RING_RADIUS)
			_platform_slots.append({"haven": haven, "at": at, "body": null, "ready_at": 0.0})


func _top_up_subcapitals(layout: Node, now: float) -> void:
	if _subcapital_slots.empty():
		_init_subcapital_slots(layout)
	for slot in _subcapital_slots:
		var body = slot.body
		if is_instance_valid(body) and body.is_inside_tree() and not body.is_wreck:
			continue
		if body != null:
			slot.body = null
			slot.ready_at = now + Constants.SUBCAPITAL_RESPAWN_DELAY
		if now >= slot.ready_at:
			var pick: String = str(slot.archetypes[randi() % slot.archetypes.size()])
			slot.body = _spawn_haven_life(layout, slot.haven, slot.faction, Evolution.begin_subcapital_life(slot.faction, slot.haven.id, pick))


# Weapon platforms round each haven that has them, spread evenly in its station's plane
# (PLATFORM_RING_RADIUS); one lost is rebuilt after PLATFORM_RESPAWN_DELAY.
func _top_up_platforms(layout: Node, now: float) -> void:
	if _platform_slots.empty():
		_init_platform_slots(layout)
	for slot in _platform_slots:
		var body = slot.body
		if is_instance_valid(body) and body.is_inside_tree() and not body.is_wreck:
			continue
		if body != null:
			slot.body = null
			slot.ready_at = now + Constants.PLATFORM_RESPAWN_DELAY
		if now >= slot.ready_at:
			slot.body = spawn_platform(slot.haven.station, str(slot.haven.faction), slot.at)


func spawn_platform(station: Spatial, faction: String, at: Vector3) -> RigidBody:
	var built: Dictionary = PlatformController.build(faction)
	var template = load(Constants.NPC_BASE_TEMPLATE_PATH)
	var body = spawn_agent(Constants.PLATFORM_SCENE_PATH, at, template, {
		"agent_type": "npc", "template_id": "platform", "faction": faction, "platform": true,
		"ship_template_id": built.ship_template_id, "fit": built.fit, "wallet": 0.0,
	}, _get_next_agent_uid())
	if is_instance_valid(body):
		body.look_at(station.global_transform.origin + (at - station.global_transform.origin) * 2.0, station.global_transform.basis.y)  # Facing out
		body.get_node(Constants.PLATFORM_CONTROLLER_NODE_NAME).setup(station)
	return body


# A new life for a haven slot, spawned docked at its haven. It may dock wherever it is welcome
# (SectorLayout.refuges_for) and roams the sector's play area by its beacons.
func _spawn_haven_npc(layout: Node, haven: Dictionary, faction: String) -> RigidBody:
	return _spawn_haven_life(layout, haven, faction, Evolution.begin_life(faction, haven.id))


func _spawn_haven_life(layout: Node, haven: Dictionary, faction: String, life: Dictionary) -> RigidBody:
	if life.empty():
		return null
	var station: Spatial = haven.station
	var refuges := {}
	for other in TemplateDatabase.factions:
		refuges[other] = layout.refuges_for(other)
	var npc = spawn_npc_from_template(Constants.NPC_BASE_TEMPLATE_PATH, station.get_undock_position(), {
		"faction": faction,
		"ship_template_id": life.ship_template_id,
		"fit": life.fit,
		"evo_uid": life.uid,
		"ship_variant": str(life.get("variant", "")),
		"skill": life.skill,
		"pilot_level": int(life.get("level", -1)),
		"behavior": life.behavior,
		"job_override": str(life.get("job_override", "")),
		"patrol_center": station.global_transform.origin,
		"home_point": station.global_transform.origin,
		"havens": {"zone_id": haven.id, "stations": refuges[faction], "refuges": refuges,
			"centre": layout.network.play_center, "radius": layout.network.play_radius, "territorial": TemplateDatabase.factions.get(faction, {}).has("territory")},
		"docked_at": station,
	})
	if is_instance_valid(npc):
		Evolution.attach_body(life.uid, npc)
	return npc


func _find_layout() -> Node:
	for layout in get_tree().get_nodes_in_group("sector_layout"):
		if is_instance_valid(GlobalRefs.current_zone) and GlobalRefs.current_zone.is_a_parent_of(layout):
			return layout
	return null


# Past WRECK_LOOTED_CAP wrecks, removes the oldest stripped ones; past WRECK_MAX, the oldest of
# any; past LANCE_LOOSE_MAX loose lances, the oldest; past ORE_CHUNK_MAX ore chunks, the oldest
# (OreChunk.trim; they are not counted as wrecks). Ones someone is harpooning, and the player's
# own wreck, stay.
func clear_old_wrecks() -> void:
	var wrecks: Array = []
	var held := {}
	for body in get_tree().get_nodes_in_group("agent_body"):
		if body.get("is_wreck"):
			if body.is_in_group("loose_lance") or body.is_in_group("ore_chunk"):
				continue  # Capped apart (LANCE_LOOSE_MAX, ORE_CHUNK_MAX, below)
			elif not body.is_player():
				wrecks.append(body)
			continue
		var tools = body.get_node_or_null("ToolController")
		if tools != null:
			for index in range(tools.get_tool_count()):
				if is_instance_valid(tools.get_target(index)):
					held[tools.get_target(index)] = true
	OreChunk.trim(get_tree(), Constants.ORE_CHUNK_MAX)
	LooseLance.trim(get_tree(), Constants.LANCE_LOOSE_MAX)
	var max_wrecks: int = Constants.WRECK_MAX
	var looted_cap: int = int(min(Constants.WRECK_LOOTED_CAP, max_wrecks))
	var excess: int = wrecks.size() - looted_cap
	if excess > 0:
		wrecks.sort_custom(self, "_older_wreck_first")
		for wreck in wrecks.duplicate():
			if excess <= 0:
				break
			if wreck.get_salvage_units() <= 0 and not held.has(wreck):
				wrecks.erase(wreck)
				wreck.despawn()
				excess -= 1
	excess = wrecks.size() - max_wrecks
	if excess > 0:
		wrecks.sort_custom(self, "_older_wreck_first")
		for wreck in wrecks:
			if excess <= 0:
				break
			if not held.has(wreck):
				wreck.despawn()
				excess -= 1


func _older_wreck_first(a, b) -> bool:
	return a.wreck_time_ms < b.wreck_time_ms


# Spawns an NPC using a specific AgentTemplate resource path.
# This is used for encounter-driven spawns where a fixed template is desired.
func spawn_npc_from_template(agent_template_path: String, position: Vector3 = Vector3.ZERO, overrides: Dictionary = {}) -> RigidBody:
	if not agent_template_path or agent_template_path.empty():
		printerr("AgentSpawner Error: spawn_npc_from_template invalid template path.")
		return null

	var npc_template = load(agent_template_path)
	if not npc_template is AgentTemplate:
		printerr("AgentSpawner Error: Failed to load AgentTemplate at: ", agent_template_path)
		return null

	var npc_overrides := overrides.duplicate(true)
	if not npc_overrides.has("agent_type"):
		npc_overrides["agent_type"] = "npc"
	if not npc_overrides.has("template_id"):
		npc_overrides["template_id"] = "npc"

	var agent_uid = _get_next_agent_uid()
	return spawn_agent(Constants.NPC_AGENT_SCENE_PATH, position, npc_template, npc_overrides, agent_uid)


# --- UID Generation ---
func _get_next_agent_uid() -> int:
	var uid = _next_agent_uid
	_next_agent_uid += 1
	return uid


func spawn_agent(
	agent_scene_path: String,
	position: Vector3,
	agent_template: AgentTemplate,
	overrides: Dictionary = {},
	agent_uid: int = -1
) -> RigidBody:
	var final_overrides = overrides.duplicate(true)
	var container = GlobalRefs.agent_container
	if not is_instance_valid(container):
		printerr("AgentSpawner Spawn Error: Invalid GlobalRefs.agent_container.")
		return null
	if not agent_template is AgentTemplate:
		printerr("AgentSpawner Spawn Error: Invalid AgentTemplate Resource.")
		return null

	var agent_scene = load(agent_scene_path)
	if not agent_scene:
		printerr("AgentSpawner Spawn Error: Failed to load agent scene: ", agent_scene_path)
		return null

	var agent_root_instance = agent_scene.instance()
	# agent_node is the "AgentBody" RigidBody within the scene instance
	var agent_node = agent_root_instance.get_node_or_null(Constants.AGENT_BODY_NODE_NAME)

	if not (agent_node and agent_node is RigidBody):
		printerr("AgentSpawner Spawn Error: Invalid agent body node in scene: ", agent_scene_path)
		agent_root_instance.queue_free()
		return null

	var instance_name = agent_template.agent_type + "_" + str(agent_root_instance.get_instance_id())
	
	agent_root_instance.name = instance_name

	container.add_child(agent_root_instance)
	agent_node.global_transform.origin = position
	Interp.placed(agent_node)

	if agent_node.has_method("initialize"):
		agent_node.initialize(agent_template, final_overrides, agent_uid)

	EventBus.emit_signal(
		"agent_spawned", agent_node, {"template": agent_template, "overrides": final_overrides, "agent_uid": agent_uid}
	)

	return agent_node
