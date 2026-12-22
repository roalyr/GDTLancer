# GameStateManager: new game reset and save/load of GameState and the world's NPCs.
# Two modes, their data kept apart (`mode`, set_mode):
# - "play", the game: saves to PLAY_SAVE_DIR; its world flies the presets only (Evolution.frozen),
#   and a save holds no evolution data, only the NPCs flying (by archetype);
# - "evolution", the arena (tools/evolution_sim.gd, started from the debug overlay): saves to
#   Constants EVOLUTION_DIR, with the whole evolution (pools, genomes, every life).
# Every save is stamped with its mode, and a mode loads only its own (a save from before the stamp
# counts as evolution's: they all carried the evolution). Saves carry SAVE_FORMAT_VERSION too;
# older ones are deleted at start. get_save_summary: what the load button says about a save.
# A play save naming content that is gone since (a hull, part, haven, commodity, faction) is put
# right as it loads (SaveRepair); what changed waits in `repair_notes` for WorldManager to announce.
# A test start (the dev tool's test_start task: `test_start=<game start id>` on the command line)
# plays that game start instead of the default, and saves to TEST_SAVE_DIR, apart from the real saves
# (TEST_FRESH_ARG as well: those saves are deleted first).

extends Node

const PartAmmo = preload("res://src/core/systems/part_ammo.gd")
const SaveRepair = preload("res://src/core/systems/save_repair.gd")

const MODE_PLAY = "play"
const MODE_EVOLUTION = "evolution"
const PLAY_SAVE_DIR = "user://savegames/"
const TEST_SAVE_DIR = "user://test_start_saves/"
const TEST_START_ARG = "test_start="
const TEST_FRESH_ARG = "test_fresh"

var mode: String = MODE_PLAY setget set_mode
var save_dir: String = PLAY_SAVE_DIR  # Set by the mode; tests point this at their own folder so real saves are never touched
var test_start_id: String = ""  # A test start's game start (TEST_START_ARG), "" in a normal run
var repair_notes: Array = []  # What SaveRepair changed in the last save loaded (taken by WorldManager)
const SAVE_FILE_PREFIX = "save_"
const SAVE_FILE_EXT = ".sav"
const SAVE_TMP_EXT = ".tmp"  # Being written (save_game)
const SAVE_BACKUP_EXT = ".bak"  # The save before the last
const SAVE_FORMAT_VERSION = 4  # 4: per-part ammo tracking in cargo and storage
# Slots: the autosave's apart from the player's own, so docking (and a new game, which starts docked)
# never writes over a game the player saved. Slot 0 is the autosave (docking, a lost ship); slots
# 1..Constants.SAVE_SLOT_COUNT are the player's, written only when they pick one. Evolution keeps
# its one save in slot 0 of its own folder.
const AUTOSAVE_SLOT = 0



func _ready() -> void:
	for arg in OS.get_cmdline_args():
		if arg.begins_with(TEST_START_ARG):
			test_start_id = arg.trim_prefix(TEST_START_ARG)
			save_dir = TEST_SAVE_DIR
	if test_start_id != "" and TEST_FRESH_ARG in OS.get_cmdline_args():
		delete_all_saves()
	delete_outdated_saves()
	if save_dir == PLAY_SAVE_DIR:
		keep_single_save()


# Before the slots, every save (the player's and docking's) went to slot 0, now the autosave's: the
# game there is copied to slot 1 once, while none of the player's slots holds a game, so the next
# docking does not write over it.
func keep_single_save() -> bool:
	if not has_save_file(AUTOSAVE_SLOT):
		return false
	for slot in manual_slots():
		if has_save_file(slot):
			return false
	var dir := Directory.new()
	if dir.copy(_get_save_path(AUTOSAVE_SLOT), _get_save_path(manual_slots()[0])) != OK:
		return false
	print("GameStateManager: the save in slot 0 (now the autosave's) copied to slot 1")
	return true


# The game start of this mode: the game's (a test start's, if one runs), or evolution's (Constants
# EVO_GAME_START_ID).
func game_start_id() -> String:
	if mode == MODE_EVOLUTION:
		return Constants.EVO_GAME_START_ID
	return test_start_id if test_start_id != "" else Constants.DEFAULT_GAME_START_ID


# The game start `id`, from TemplateDatabase or, before it is indexed, from its file; null if none.
func game_start(id: String) -> Resource:
	if TemplateDatabase.game_starts.has(id):
		return TemplateDatabase.game_starts[id]
	var path: String = Constants.GAME_STARTS_DIR.plus_file("%s.tres" % id)
	return load(path) if ResourceLoader.exists(path) else null


# The sector a run of this mode lives in: the game's home (INITIAL_SECTOR_ID) or evolution's
# arena (EVO_SECTOR_ID).
func home_sector_id() -> String:
	return Constants.EVO_SECTOR_ID if mode == MODE_EVOLUTION else Constants.INITIAL_SECTOR_ID


# Play or evolution: where saves go, which ones load, and whether the world evolves.
func set_mode(value: String) -> void:
	mode = value
	save_dir = (TEST_SAVE_DIR if test_start_id != "" else PLAY_SAVE_DIR) if mode == MODE_PLAY else Constants.EVOLUTION_DIR
	Evolution.frozen = mode == MODE_PLAY


func _process(delta: float) -> void:
	if GameState.current_sector_id != "":
		GameState.play_time += delta / max(Engine.time_scale, 0.001)
		GameState.world_time += delta


# Saves of an older format (or unreadable ones) are of no use any more: removes them.
func delete_outdated_saves() -> void:
	var dir := Directory.new()
	if dir.open(save_dir) != OK:
		return
	var outdated: Array = []
	dir.list_dir_begin(true, true)
	var file_name: String = dir.get_next()
	while file_name != "":
		if file_name.begins_with(SAVE_FILE_PREFIX) and file_name.ends_with(SAVE_FILE_EXT):
			var file := File.new()
			var data = null
			if file.open(save_dir.plus_file(file_name), File.READ) == OK:
				data = file.get_var(true)
				file.close()
			if not (data is Dictionary and _is_current_format(data)):  # Never for its mode: the other mode's save is kept
				outdated.append(file_name)
		file_name = dir.get_next()
	for name in outdated:
		dir.remove(save_dir.plus_file(name))
		print("GameStateManager: removed outdated save ", name)


# --- Public API ---

# The autosave (docking, a lost ship): its own slot, never one the player saved in.
func autosave() -> bool:
	return save_game(AUTOSAVE_SLOT)


# The player's own slots, 1..SAVE_SLOT_COUNT.
func manual_slots() -> Array:
	return range(1, Constants.SAVE_SLOT_COUNT + 1)


# A slot as the save and load pickers show it: "SLOT 2 · ELACE · 15230 WP · 2026-11-15 14:02 · 3 H 05 MIN",
# "AUTOSAVE · ...", or "SLOT 2: EMPTY".
func slot_label(slot: int) -> String:
	var name: String = Strings.t("save.autosave") if slot == AUTOSAVE_SLOT else Strings.t("save.slot", [slot])
	var summary: Dictionary = get_save_summary(slot)
	if summary.empty():
		return Strings.t("save.empty", [name])
	var played: int = int(summary.get("play_time", 0.0))
	var sector: String = str(summary.get("sector", "")).trim_prefix("sector_").replace("_", " ")
	return Strings.t("save.summary", [name, sector.to_upper(), int(summary.get("bank", 0)), summary.get("saved_at", "?"),
		played / 3600, played % 3600 / 60])


# Whether any slot (the autosave's or the player's) holds a game this mode loads.
func has_any_save() -> bool:
	for slot in [AUTOSAVE_SLOT] + manual_slots():
		if has_save_file(slot):
			return true
	return false


func delete_save(slot_id: int = 0) -> void:
	var dir := Directory.new()
	var path: String = _get_save_path(slot_id)
	for file_path in [path, path + SAVE_BACKUP_EXT, path + SAVE_TMP_EXT]:  # Its backup too, or the slot would come back from it
		if dir.file_exists(file_path):
			dir.remove(file_path)


# Every save slot.
func delete_all_saves() -> void:
	var dir := Directory.new()
	if dir.open(save_dir) != OK:
		return
	dir.list_dir_begin(true, true)
	var file_name: String = dir.get_next()
	while file_name != "":
		if file_name.begins_with(SAVE_FILE_PREFIX) and (file_name.ends_with(SAVE_FILE_EXT) or file_name.ends_with(SAVE_FILE_EXT + SAVE_BACKUP_EXT) or file_name.ends_with(SAVE_FILE_EXT + SAVE_TMP_EXT)):
			dir.remove(save_dir.plus_file(file_name))
		file_name = dir.get_next()


# The player's ship is lost (Constants RESPAWN_DELAY): the state they wake up in, docked at home in
# the start's ship. Bank, storage, home and play time stay.
func lose_ship() -> void:
	var game_start = TemplateDatabase.game_starts.get(game_start_id())
	GameState.player_ship_template_id = game_start.player_ship_template if game_start != null else Constants.FALLBACK_SHIP_TEMPLATE_ID
	GameState.player_fit = {}  # The hull's default fit
	GameState.player_hull = -1.0
	GameState.player_lance_nails = -1
	GameState.player_decoys = -1
	GameState.player_repair_kits = -1
	GameState.player_pd_ammo = -1
	GameState.player_tool_ammo = []
	GameState.player_cargo = {}  # No fuel on respawn; bank and storage stay
	GameState.player_cargo_ammo = {}
	GameState.player_hull_scars = []
	GameState.player_bounties = {}  # Lapse with the ship (a killer has collected them)
	GameState.player_bounty_claims = {}  # Unredeemed vouchers lapse with the ship
	GameState.player_patrol_time = {}
	GameState.player_patrol_factions = []
	GameState.player_wing = []
	GameState.player_docked_at = GameState.home_location_id
	GameState.current_sector_id = home_sector_id()  # The home port's sector
	GameState.player_position = Vector3.ZERO
	GameState.player_rotation = Vector3.ZERO
	GameState.player_arrived_from_sector = ""
	GameState.player_arrival_direction = Vector3.ZERO


func reset_to_defaults() -> void:
	GameState.reset_state()
	Evolution.new_run()


func save_game(slot_id: int = 0) -> bool:
	_ensure_save_dir_exists()

	# Capture current player position, rotation, and active sector state before serializing
	_capture_player_transform()
	_capture_active_sector()

	var save_data = _serialize_game_state()

	# Written whole beside the slot, then swapped in, the old save kept as .bak: a power cut mid-write
	# leaves the last good save (and _read_save_data falls back to the .bak if the slot is bad).
	var file = File.new()
	var path = _get_save_path(slot_id)
	var err = file.open(path + SAVE_TMP_EXT, File.WRITE)

	if err == OK:
		file.store_var(save_data, true)
		file.close()
		var dir = Directory.new()
		if dir.file_exists(path):
			if dir.file_exists(path + SAVE_BACKUP_EXT):
				dir.remove(path + SAVE_BACKUP_EXT)
			dir.rename(path, path + SAVE_BACKUP_EXT)
		err = dir.rename(path + SAVE_TMP_EXT, path)
		if err != OK:
			printerr("Error saving game to path: ", path, " Error code: ", err)
			return false
		if Constants.VERBOSE_RUNTIME_LOGS:
			print("Game saved successfully to: ", path)
		return true
	else:
		printerr("Error saving game to path: ", path, " Error code: ", err)
		file.close()
		return false


func load_game(slot_id: int = 0) -> bool:
	var save_data = _read_save_data(slot_id)
	if not save_data is Dictionary or not _is_save_data_valid(save_data):
		printerr("Load Error: No valid save data in slot ", slot_id)
		return false

	_deserialize_and_apply_game_state(save_data)

	EventBus.emit_signal("game_state_loaded")
	if Constants.VERBOSE_RUNTIME_LOGS:
		print("Game state loaded successfully. Emitted game_state_loaded signal.")
	return true


# Treats missing, corrupt or outdated saves as non-existent for UI purposes.
func has_save_file(slot_id: int = 0) -> bool:
	var save_data = _read_save_data(slot_id)
	return save_data is Dictionary and _is_save_data_valid(save_data)


# --- Internals ---

func _get_save_path(slot_id: int) -> String:
	return save_dir.plus_file(SAVE_FILE_PREFIX + str(slot_id) + SAVE_FILE_EXT)  # With or without a trailing / on save_dir


func _read_save_data(slot_id: int):
	var path = _get_save_path(slot_id)
	var save_data = _read_save_file(path)
	if save_data is Dictionary and _is_save_data_valid(save_data):
		return save_data
	var backup = _read_save_file(path + SAVE_BACKUP_EXT)  # The slot is missing or broken: the save before it
	if backup is Dictionary and _is_save_data_valid(backup):
		printerr("Save slot ", slot_id, " unreadable; loading its backup")
		return backup
	return save_data


func _read_save_file(path: String):
	var file = File.new()
	if not file.file_exists(path):
		return null
	if file.open(path, File.READ) != OK:
		file.close()
		return null
	var save_data = file.get_var(true)
	file.close()
	return save_data


# A save this mode loads: its own mode's, of the current format.
func _is_save_data_valid(save_data: Dictionary) -> bool:
	var saved_mode: String = str(save_data.get("mode", MODE_EVOLUTION))  # Unstamped: from before the modes, evolution's
	return saved_mode == mode and _is_current_format(save_data)


func _is_current_format(save_data: Dictionary) -> bool:
	return (
		int(save_data.get("format_version", 0)) == SAVE_FORMAT_VERSION
		and str(save_data.get("player_ship_template_id", "")) != ""
		and str(save_data.get("current_sector_id", "")) != ""
	)


func _ensure_save_dir_exists() -> void:
	var dir = Directory.new()
	if not dir.dir_exists(save_dir):
		var err = dir.make_dir_recursive(save_dir)
		if err != OK:
			printerr("GameStateManager Error: Could not create save dir: ", save_dir, " (", err, ")")


func _capture_player_transform() -> void:
	var player_body = GlobalRefs.player_agent_body
	if is_instance_valid(player_body):
		GameState.player_position = player_body.global_transform.origin
		GameState.player_rotation = player_body.rotation_degrees
		if player_body.has_meta("patrol_time") and player_body.get_meta("patrol_time") is Dictionary:
			GameState.player_patrol_time = player_body.get_meta("patrol_time").duplicate()


func _capture_active_sector() -> void:
	var spawner = GlobalRefs.agent_spawner
	if is_instance_valid(spawner) and spawner.has_method("capture_player_wing"):
		spawner.capture_player_wing()
	if is_instance_valid(spawner) and spawner.has_method("capture_active_sector"):
		spawner.capture_active_sector()


func _serialize_game_state() -> Dictionary:
	return {
		"player_ship_template_id": GameState.player_ship_template_id,
		"player_hull": GameState.player_hull,
		"player_lance_nails": GameState.player_lance_nails,
		"player_decoys": GameState.player_decoys,
		"player_repair_kits": GameState.player_repair_kits,
		"player_pd_ammo": GameState.player_pd_ammo,
		"player_tool_ammo": GameState.player_tool_ammo.duplicate(true),
		"player_cargo": GameState.player_cargo.duplicate(),
		"player_cargo_ammo": GameState.player_cargo_ammo.duplicate(true),
		"home_location_id": GameState.home_location_id,
		"player_bank": GameState.player_bank,
		"player_fit": GameState.player_fit.duplicate(true),
		"player_storage": GameState.player_storage.duplicate(),
		"player_storage_ammo": GameState.player_storage_ammo.duplicate(true),
		"player_standing": GameState.player_standing.duplicate(),
		"player_bounties": GameState.player_bounties.duplicate(),
		"player_bounty_claims": GameState.player_bounty_claims.duplicate(),
		"player_patrol_time": GameState.player_patrol_time.duplicate(),
		"player_patrol_factions": GameState.player_patrol_factions.duplicate(),
		"player_wing": GameState.player_wing.duplicate(true),
		"travelers": GameState.travelers.duplicate(true),
		"traffic_replacements": GameState.traffic_replacements.duplicate(),
		"traffic_next_id": GameState.traffic_next_id,
		"world_time": GameState.world_time,
		"station_markups": GameState.station_markups.duplicate(),
		"station_markup_until": GameState.station_markup_until.duplicate(),
		"rock_deposits": GameState.rock_deposits.duplicate(true),
		"sector_snapshots": GameState.sector_snapshots.duplicate(true),
		"player_hull_scars": GameState.player_hull_scars.duplicate(true),
		"current_sector_id": GameState.current_sector_id,
		"player_docked_at": GameState.player_docked_at,
		"weapons_safe": GameState.weapons_safe,
		"player_position": _serialize_vector3(GameState.player_position),
		"player_rotation": _serialize_vector3(GameState.player_rotation),
		"player_arrived_from_sector": GameState.player_arrived_from_sector,
		"player_arrival_direction": _serialize_vector3(GameState.player_arrival_direction),
		"play_time": GameState.play_time,
		"format_version": SAVE_FORMAT_VERSION,
		"mode": mode,
		"evolution": Evolution.serialize(),  # Play: only the NPCs flying
		"summary": _make_summary(),
	}


func _make_summary() -> Dictionary:
	var summary: Dictionary = Evolution.summary()
	var now: Dictionary = OS.get_datetime()
	summary["saved_at"] = "%04d-%02d-%02d %02d:%02d" % [now.year, now.month, now.day, now.hour, now.minute]
	summary["play_time"] = GameState.play_time
	summary["bank"] = GameState.player_bank
	summary["sector"] = GameState.current_sector_id
	return summary


# The saved game's summary (see _make_summary), or {} if there is no valid save.
func get_save_summary(slot_id: int = 0) -> Dictionary:
	var save_data = _read_save_data(slot_id)
	if not (save_data is Dictionary and _is_save_data_valid(save_data)):
		return {}
	return save_data.get("summary", {})


func _deserialize_and_apply_game_state(save_data: Dictionary) -> void:
	reset_to_defaults()
	GameState.player_ship_template_id = str(save_data.get("player_ship_template_id", ""))
	GameState.player_hull = float(save_data.get("player_hull", -1.0))
	GameState.player_lance_nails = int(save_data.get("player_lance_nails", -1))
	GameState.player_decoys = int(save_data.get("player_decoys", -1))
	GameState.player_repair_kits = int(save_data.get("player_repair_kits", -1))
	GameState.player_pd_ammo = int(save_data.get("player_pd_ammo", -1))
	var saved_ammo = save_data.get("player_tool_ammo", [])
	GameState.player_tool_ammo = saved_ammo.duplicate(true) if saved_ammo is Array else []
	GameState.home_location_id = str(save_data.get("home_location_id", ""))
	GameState.player_bank = int(save_data.get("player_bank", 0))
	var saved_fit = save_data.get("player_fit", {})
	GameState.player_fit = saved_fit if saved_fit is Dictionary else {}
	var saved_storage = save_data.get("player_storage", {})
	GameState.player_storage = saved_storage if saved_storage is Dictionary else {}
	GameState.player_storage_ammo = PartAmmo.sanitize_map(save_data.get("player_storage_ammo", {}))
	var saved_travelers = save_data.get("travelers", [])
	GameState.travelers = saved_travelers if saved_travelers is Array else []
	var saved_replacements = save_data.get("traffic_replacements", [])
	GameState.traffic_replacements = saved_replacements if saved_replacements is Array else []
	GameState.traffic_next_id = int(save_data.get("traffic_next_id", 0))
	GameState.world_time = float(save_data.get("world_time", 0.0))
	for key in ["player_standing", "player_bounties", "player_bounty_claims", "player_patrol_time", "station_markups", "station_markup_until"]:
		var saved = save_data.get(key, {})
		var values: Dictionary = {}
		if saved is Dictionary:
			for id in saved:
				values[str(id)] = float(saved[id])
		GameState.set(key, values)
	var saved_patrol_factions = save_data.get("player_patrol_factions", [])
	GameState.player_patrol_factions = []
	if saved_patrol_factions is Array:
		for f in saved_patrol_factions:
			GameState.player_patrol_factions.append(str(f))
	var saved_wing = save_data.get("player_wing", [])
	GameState.player_wing = saved_wing.duplicate(true) if saved_wing is Array else []
	var saved_rocks = save_data.get("rock_deposits", {})
	GameState.rock_deposits = {}
	if saved_rocks is Dictionary:
		for key in saved_rocks:
			var entry = saved_rocks[key]
			if entry is Array and entry.size() == 2:
				GameState.rock_deposits[str(key)] = [int(entry[0]), float(entry[1])]
	var saved_snapshots = save_data.get("sector_snapshots", {})
	GameState.sector_snapshots = saved_snapshots.duplicate(true) if saved_snapshots is Dictionary else {}
	var saved_scars = save_data.get("player_hull_scars", [])
	GameState.player_hull_scars = saved_scars if saved_scars is Array else []
	var saved_cargo = save_data.get("player_cargo", {})
	GameState.player_cargo = {}
	if saved_cargo is Dictionary:
		for commodity_id in saved_cargo:
			GameState.player_cargo[str(commodity_id)] = int(saved_cargo[commodity_id])
	GameState.player_cargo_ammo = PartAmmo.sanitize_map(save_data.get("player_cargo_ammo", {}))
	GameState.current_sector_id = str(save_data.get("current_sector_id", ""))
	GameState.player_docked_at = str(save_data.get("player_docked_at", ""))
	GameState.weapons_safe = bool(save_data.get("weapons_safe", true))
	GameState.player_position = _deserialize_vector3(save_data.get("player_position", {}))
	GameState.player_rotation = _deserialize_vector3(save_data.get("player_rotation", {}))
	GameState.player_arrived_from_sector = str(save_data.get("player_arrived_from_sector", ""))
	GameState.player_arrival_direction = _deserialize_vector3(save_data.get("player_arrival_direction", {}))
	GameState.play_time = float(save_data.get("play_time", 0.0))
	if mode == MODE_EVOLUTION and GameState.current_sector_id != Constants.EVO_SECTOR_ID:
		_rehome_in_arena()  # A save from when evolution lived in the game's sector
	var evolution = save_data.get("evolution", {})
	if evolution is Dictionary:
		Evolution.deserialize(evolution)
	repair_notes = SaveRepair.repair(game_start(game_start_id())) if mode == MODE_PLAY else []


# Evolution moved to its own sector (EVO_SECTOR_ID): the run's player is docked at its start's haven
# there, and the evolving lives resume from its havens (Evolution._haven_for).
func _rehome_in_arena() -> void:
	var start = game_start(Constants.EVO_GAME_START_ID)
	if start == null:
		return
	GameState.current_sector_id = Constants.EVO_SECTOR_ID
	GameState.player_docked_at = start.player_starting_location
	GameState.home_location_id = start.player_starting_location
	GameState.player_position = Vector3.ZERO
	GameState.player_arrived_from_sector = ""


# --- Vector3 Serialization Helpers ---
func _serialize_vector3(vec: Vector3) -> Dictionary:
	return {"x": vec.x, "y": vec.y, "z": vec.z}


func _deserialize_vector3(data) -> Vector3:
	if data is Dictionary:
		return Vector3(
			float(data.get("x", 0.0)),
			float(data.get("y", 0.0)),
			float(data.get("z", 0.0))
		)
	return Vector3.ZERO
