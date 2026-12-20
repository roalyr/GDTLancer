# SoundEffects: plays the game's sound effects from a SoundBank (`bank`; the main scene gives it
# database/sounds/sound_bank.tres). It sits in the world's viewport and listens to what the game
# already signals: EventBus (damage, wrecks, notices, radio, threats, docking, trading, targets),
# each ship (decoys), its ToolController, LanceController and harpoon cables, and every button,
# picked up as they enter the tree; the player's hull and power it watches itself. An empty slot
# costs nothing. Everything plays on the "Effects" bus (AudioBuses, set from the options here).
# World sounds are heard from the player's ship (the camera's position when there is none), turned
# the camera's way; Constants "SOUND" sets distances, the voice cap and the loops' budget: only the
# nearest SOUND_LOOP_CARRIERS ships and missiles play their loops (engine, hum, winch, leak,
# thruster), and a silent loop is stopped, not played.
# "ambient" slots loop while a state lasts (play_ambient / stop_ambient): the jump's travel, from
# jump_transition_started to jump_transition_finished, heard on through the pause the jump makes.
# To add an event: a slot in SoundBank.SLOTS (and its export there), then a play() where it happens.

extends Spatial

const SoundBank = preload("res://src/core/sound/sound_bank.gd")
const Interp = preload("res://src/core/utils/interp.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")
const ToolControllerScript = preload("res://src/core/agents/components/tool_controller.gd")
const LanceScript = preload("res://src/core/agents/components/lance_controller.gd")
const MissileScript = preload("res://src/core/agents/components/missile.gd")
const TetherScript = preload("res://src/core/agents/components/tether.gd")
const AudioBuses = preload("res://src/core/sound/audio_buses.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const LOOP_NAME = "EngineSound"
const LASER_HUM_NAME = "LaserHum"
const REEL_NAME = "HarpoonReel"
const LEAK_NAME = "FuelLeakHiss"
const WEAPON_HIT_WINDOW = 150  # ms: damage this soon after a weapon's own hit sound plays no hull_hit
const ONE_SHOT_FALLBACK = 10.0  # s a one-shot of unknown length is kept before it is freed
const PRUNE_EVERY = 1000  # ms between sweeps of the bookkeeping below
const PRUNE_AGE = 5000  # ms: a slot's last play older than this is forgotten (longer than any repeat gap)
const POWER_EMPTY_SHARE = 0.01  # The player's power at or below this share of full: run out

export(Resource) var bank = null  # The sound bank it plays (database/sounds/sound_bank.tres)

var _listener: Listener = null
var _voices: Array = []  # [player, free at (ms)]
var _last_played: Dictionary = {}  # "slot:source id" -> ms
var _ships: Array = []  # [agent body, engine loop or null, afterburner lit when last heard, {loop node name: its carried loop}]
var _missiles: Array = []  # [missile, its thruster loop]
var _weapon_hits: Dictionary = {}  # body instance id -> ms its last weapon hit sound played
var _next_prune: int = 0  # ms
var _heard: Dictionary = {}  # loop_carriers(), re-ranked every Constants.SOUND_CARRIER_INTERVAL
var _next_carriers: int = 0  # ms
var _hull_low: bool = false  # The player's hull at SOUND_HULL_CRITICAL_SHARE or below, last seen
var _power_out: bool = false  # The player's power run out, last seen
var _ambient: Dictionary = {}  # "ambient" slot -> its playing AudioStreamPlayer


func _ready() -> void:
	if bank == null:
		bank = SoundBank.new()
	_listener = Listener.new()
	_listener.name = "Listener"
	add_child(_listener)
	Interp.keep_out(_listener)
	_listener.make_current()
	_connect(EventBus, "agent_damaged", "_on_agent_damaged")
	_connect(EventBus, "agent_disabled", "_on_agent_disabled")
	_connect(EventBus, "announcement", "_on_announcement")
	_connect(EventBus, "radio_message", "_on_radio_message")
	_connect(EventBus, "hostile_detected", "_on_hostile_detected")
	_connect(EventBus, "hostile_aware", "_on_hostile_aware")
	_connect(EventBus, "dock_available", "_on_dock_available")
	_connect(EventBus, "player_docked", "_on_player_docked")
	_connect(EventBus, "player_undocked", "_on_player_undocked")
	_connect(EventBus, "agent_charged", "_on_agent_charged")
	_connect(EventBus, "player_target_selected", "_on_player_target_selected")
	_connect(EventBus, "player_traded", "_on_player_traded")
	_connect(EventBus, "player_interactions_changed", "_on_player_interactions_changed")
	_connect(EventBus, "jump_transition_started", "_on_jump_transition_started")
	_connect(EventBus, "jump_transition_finished", "_on_jump_transition_finished")
	_connect(Settings, "changed", "_on_settings_changed")
	_connect(get_tree(), "node_added", "_on_node_added")
	AudioBuses.apply()
	_sync_effects_process()


func _sync_effects_process() -> void:
	var enabled: bool = Settings == null or float(Settings.get_option("effects")) > 0.0
	set_process(enabled)
	if not enabled:
		for ship in _ships:
			if ship[1] != null and is_instance_valid(ship[1]) and ship[1].playing:
				ship[1].stop()
			for loop_player in ship[3].values():
				if is_instance_valid(loop_player) and loop_player.playing:
					loop_player.stop()
		for missile in _missiles:
			if is_instance_valid(missile[1]) and missile[1].playing:
				missile[1].stop()


func _exit_tree() -> void:
	if get_tree().is_connected("node_added", self, "_on_node_added"):
		get_tree().disconnect("node_added", self, "_on_node_added")


# Plays `slot` once: a "world" slot at `at` (a Spatial or a Vector3), a "ui" slot as it is. `source`
# (a node) keeps one source from repeating a slot faster than `gap` s (SOUND_REPEAT_GAP; a notice
# with no source passes a longer one). Returns the player, or null when nothing plays (an empty
# slot, too far, too soon, too many voices).
func play(slot: String, at = null, source: Object = null, gap: float = Constants.SOUND_REPEAT_GAP) -> Node:
	if Settings != null and float(Settings.get_option("effects")) <= 0.0:
		return null
	if SoundBank.SLOTS.get(slot) == "ambient":
		return play_ambient(slot)  # A loop while it lasts, not a one-shot
	var stream: AudioStream = bank.stream(slot)
	if stream == null:
		return null
	var now: int = OS.get_ticks_msec()
	var key: String = "%s:%d" % [slot, source.get_instance_id() if source != null else 0]
	if now - int(_last_played.get(key, -100000)) < int(gap * 1000.0):
		return null
	var player: Node
	if SoundBank.SLOTS[slot] == "ui":
		player = AudioStreamPlayer.new()
		player.pause_mode = Node.PAUSE_MODE_PROCESS
		player.bus = AudioBuses.EFFECTS
	else:
		var position: Vector3 = at.global_transform.origin if at is Spatial else (at if at is Vector3 else hearing_point())
		if position.distance_to(hearing_point()) > Constants.SOUND_MAX_DISTANCE or _voices.size() >= Constants.SOUND_MAX_VOICES:
			return null
		player = AudioStreamPlayer3D.new()
		_shape_3d(player)
		player.translation = position
	_last_played[key] = now
	player.stream = stream
	if player is AudioStreamPlayer:
		player.volume_db = Constants.SOUND_EFFECTS_VOLUME_DB
	else:
		set_volume_3d(player, Constants.SOUND_EFFECTS_VOLUME_DB)
	add_child(player)
	player.play()
	var length: float = stream.get_length()
	_voices.append([player, now + int((length if length > 0.0 else ONE_SHOT_FALLBACK) * 1000.0) + 200])
	return player


# Starts the "ambient" slot `slot` looping, fading in over SOUND_AMBIENT_FADE; it plays on while the
# game is paused, until stop_ambient. Returns its player, or null (an empty slot, or already on).
func play_ambient(slot: String) -> AudioStreamPlayer:
	if Settings != null and float(Settings.get_option("effects")) <= 0.0:
		return null
	var stream: AudioStream = bank.stream(slot) if bank != null else null
	if stream == null or is_instance_valid(_ambient.get(slot)):
		return null
	var player := AudioStreamPlayer.new()
	player.name = "Ambient_" + slot
	player.pause_mode = Node.PAUSE_MODE_PROCESS
	player.bus = AudioBuses.EFFECTS
	player.stream = stream
	player.volume_db = Constants.MUSIC_SILENT_DB
	add_child(player)
	player.play()
	_fade(player, Constants.SOUND_EFFECTS_VOLUME_DB, false)
	_ambient[slot] = player
	return player


# Fades the "ambient" slot `slot` out over SOUND_AMBIENT_FADE and lets it go.
func stop_ambient(slot: String) -> void:
	var player = _ambient.get(slot)
	_ambient.erase(slot)
	if is_instance_valid(player):
		_fade(player, Constants.MUSIC_SILENT_DB, true)


func _fade(player: AudioStreamPlayer, to_db: float, free_after: bool) -> void:
	var tween := Tween.new()
	tween.pause_mode = Node.PAUSE_MODE_PROCESS
	player.add_child(tween)
	tween.interpolate_property(player, "volume_db", player.volume_db, to_db, Constants.SOUND_AMBIENT_FADE)
	if free_after:
		tween.connect("tween_all_completed", player, "queue_free")
	else:
		tween.connect("tween_all_completed", tween, "queue_free")
	tween.start()


func _on_jump_transition_started(_target_sector_id) -> void:
	play_ambient("jump_travel")


func _on_jump_transition_finished() -> void:
	stop_ambient("jump_travel")


# Where world sounds are heard from: the player's ship, else the camera.
func hearing_point() -> Vector3:
	if is_instance_valid(GlobalRefs.player_agent_body) and GlobalRefs.player_agent_body.is_inside_tree():
		return Interp.origin(GlobalRefs.player_agent_body)
	var camera: Camera = get_viewport().get_camera() if is_inside_tree() else null
	return camera.global_transform.origin if camera != null else Vector3.ZERO


var _npc_sound_accum: float = 0.0


# Timed as the profiler's "sound" section (FrameProfiler; free when none runs).
func _process(delta: float) -> void:
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "sound")
	_mix(delta)
	FrameProfiler.end(tree, "sound")


func _mix(delta: float) -> void:
	var camera: Camera = get_viewport().get_camera()
	_listener.global_transform = Transform(camera.global_transform.basis if camera != null else Basis(), hearing_point())
	var now: int = OS.get_ticks_msec()
	for index in range(_voices.size() - 1, -1, -1):
		var voice: Array = _voices[index]
		if not is_instance_valid(voice[0]) or now >= voice[1]:
			if is_instance_valid(voice[0]):
				voice[0].queue_free()
			_voices.remove(index)
	if now >= _next_prune:
		prune(now)
	if now >= _next_carriers:
		_next_carriers = now + int(Constants.SOUND_CARRIER_INTERVAL * 1000.0)
		_heard = loop_carriers()
	var heard: Dictionary = _heard
	_npc_sound_accum += delta
	var update_npcs: bool = _npc_sound_accum >= 0.05
	var npc_dt: float = _npc_sound_accum
	if update_npcs:
		_npc_sound_accum = 0.0
	var player_body = GlobalRefs.player_agent_body
	var index := 0
	while index < _ships.size():
		var ship: Array = _ships[index]
		if not is_instance_valid(ship[0]):
			_ships.remove(index)
			continue
		index += 1
		var body: Spatial = ship[0]
		if not body.visible and ship[3].empty():
			if ship[1] != null and is_instance_valid(ship[1]) and ship[1].playing:
				ship[1].stop()
			continue
		var is_player_ship: bool = body == player_body
		if not is_player_ship and not update_npcs:
			continue
		var step_dt: float = delta if is_player_ship else npc_dt
		var on_air: bool = heard.has(body.get_instance_id())
		if ship[1] != null and is_instance_valid(ship[1]):
			_drive_engine(ship[1], body, step_dt, on_air)
		var live: bool = on_air and not body.get("is_wreck")
		var lit: bool = live and body.get("afterburner_lit") == true
		if lit and not ship[2]:
			play("afterburner_ignite", body, body)
		ship[2] = lit
		if not live and ship[3].empty():
			continue  # Off the air and no loop of its own fading: nothing to drive
		_drive_loop(body, "laser_hum", LASER_HUM_NAME, live and laser_on(body), Constants.SOUND_LASER_HUM_GAIN, step_dt, ship[3])
		_drive_loop(body, "harpoon_reel", REEL_NAME, live and winching(body), Constants.SOUND_REEL_GAIN, step_dt, ship[3])
		_drive_loop(body, "fuel_leak", LEAK_NAME, live and leaking(body), Constants.SOUND_LEAK_GAIN, step_dt, ship[3])
	for i in range(_missiles.size() - 1, -1, -1):
		var missile: Array = _missiles[i]
		if not is_instance_valid(missile[0]) or not is_instance_valid(missile[1]):
			_missiles.remove(i)
		elif heard.has(missile[0].get_instance_id()) != missile[1].playing:
			if missile[1].playing:
				missile[1].stop()
			else:
				missile[1].play()
	_watch_player()


# The ships and missiles whose loops play: {instance id: true} for the nearest
# SOUND_LOOP_CARRIERS within SOUND_MAX_DISTANCE of the hearing point (the player's own first).
func loop_carriers() -> Dictionary:
	var here: Vector3 = hearing_point()
	var near: Array = []
	for entry in _ships:
		var body = entry[0]
		if not is_instance_valid(body) or not body.is_inside_tree():
			continue
		var distance: float = body.global_transform.origin.distance_to(here)
		if distance <= Constants.SOUND_MAX_DISTANCE:
			near.append([distance, body.get_instance_id()])
	for entry in _missiles:
		var body = entry[0]
		if not is_instance_valid(body) or not body.is_inside_tree():
			continue
		var distance: float = body.global_transform.origin.distance_to(here)
		if distance <= Constants.SOUND_MAX_DISTANCE:
			near.append([distance, body.get_instance_id()])
	near.sort_custom(self, "_nearer")
	var out: Dictionary = {}
	for index in range(min(near.size(), Constants.SOUND_LOOP_CARRIERS)):
		out[near[index][1]] = true
	return out


func _nearer(a: Array, b: Array) -> bool:
	return a[0] < b[0]


# Forgets plays older than any repeat gap and weapon hits older than WEAPON_HIT_WINDOW, so neither
# table grows with every ship that ever made a sound.
func prune(now: int) -> void:
	_next_prune = now + PRUNE_EVERY
	for key in _last_played.keys():
		if now - int(_last_played[key]) > PRUNE_AGE:
			_last_played.erase(key)
	for id in _weapon_hits.keys():
		if now - int(_weapon_hits[id]) > WEAPON_HIT_WINDOW:
			_weapon_hits.erase(id)


# The player's alarms: hull_critical as the hull falls to SOUND_HULL_CRITICAL_SHARE, power_empty as
# the power runs out; each again only after it has recovered.
func _watch_player() -> void:
	var body = GlobalRefs.player_agent_body
	if not is_instance_valid(body) or not body.is_inside_tree() or body.get("is_wreck") != false:
		return
	var hull_max = body.get("hull_max")
	var power_max = body.get("power_max")
	if hull_max == null or power_max == null:
		return
	var low: bool = float(hull_max) > 0.0 and float(body.hull) <= float(hull_max) * Constants.SOUND_HULL_CRITICAL_SHARE
	if low and not _hull_low:
		play("hull_critical")
	_hull_low = low
	var out: bool = float(power_max) > 0.0 and float(body.power) <= float(power_max) * POWER_EMPTY_SHARE
	if out and not _power_out:
		play("power_empty")
	_power_out = out


# --- Hooking onto what enters the tree ---

func _on_node_added(node: Node) -> void:
	if node is AgentScript:
		_connect(node, "decoy_launched", "_on_decoy_launched", [node])
		call_deferred("_track_ship", node)
	elif node is ToolControllerScript:
		_connect(node, "tool_activated", "_on_tool_activated", [node])
		_connect(node, "tool_deactivated", "_on_tool_deactivated", [node])
		_connect(node, "hold_full", "_on_hold_full", [node])
		_connect(node, "tool_cycled", "_on_tool_cycled", [node])
		_connect(node, "tool_blocked", "_on_tool_blocked", [node])
		_connect(node, "projectile_fired", "_on_projectile_fired", [node])
		_connect(node, "missile_intercepted", "_on_missile_intercepted", [node])
		_connect(node, "salvage_stripped", "_on_salvage", [node])
		_connect(node, "ammo_recovered", "_on_salvage", [node])
		_connect(node, "lance_recovered", "_on_salvage_lance", [node])
	elif node is LanceScript:
		_connect(node, "launched", "_on_lance_launched", [node])
		_connect(node, "struck", "_on_lance_struck")
		_connect(node, "glanced", "_on_lance_glanced")
	elif node is TetherScript:
		_connect(node, "retracted", "_on_cable_retracted", [node])
	elif node is BaseButton and bank.stream("ui_press") != null:
		_connect(node, "pressed", "_on_button_pressed")


func _track_ship(body: Spatial) -> void:
	if not is_instance_valid(body) or not body.is_inside_tree():
		return
	for ship in _ships:
		if ship[0] == body:
			return
	var loop: AudioStreamPlayer3D = null
	if bank.stream("engine") != null and not body.has_node(LOOP_NAME):
		loop = _attach_loop("engine", body)
	_ships.append([body, loop, false, {}])


# A looping `slot` carried by `body` (freed with it), or null when the slot is empty.
func _attach_loop(slot: String, body: Spatial, node_name: String = LOOP_NAME) -> AudioStreamPlayer3D:
	var stream: AudioStream = bank.stream(slot)
	if stream == null:
		return null
	var loop := AudioStreamPlayer3D.new()
	loop.name = node_name
	loop.stream = stream
	_shape_3d(loop)
	set_volume_3d(loop, Constants.SOUND_EFFECTS_VOLUME_DB)
	body.add_child(loop)
	loop.play()
	return loop


# `heard`: among the loop carriers (loop_carriers); not, or a wreck, or too quiet to hear, it stops.
func _drive_engine(loop: AudioStreamPlayer3D, body: Spatial, delta: float = 0.0, heard: bool = true) -> void:
	if not heard or body.get("is_wreck"):
		if loop.playing:
			loop.stop()
		return
	var gain: float = engine_gain(body)
	set_volume_3d(loop, Constants.SOUND_EFFECTS_VOLUME_DB + linear2db(max(gain, 0.0001)))
	if gain < Constants.SOUND_LOOP_SILENT:
		if loop.playing:
			loop.stop()
	elif not loop.playing:
		loop.play()
	# The afterburner pitches the engine up (over SOUND_AFTERBURNER_PITCH_TIME s, and back down).
	var pitch: float = Constants.SOUND_AFTERBURNER_PITCH if body.get("afterburner_lit") else 1.0
	var step: float = delta / Constants.SOUND_AFTERBURNER_PITCH_TIME if delta > 0.0 else 1.0
	loop.pitch_scale = move_toward(loop.pitch_scale, pitch, (Constants.SOUND_AFTERBURNER_PITCH - 1.0) * step)


# A loop the ship carries while `on` (a laser's hum, the harpoon winch, a leak): the `slot` loop, made the
# first time as the child `node_name`, fades in over SOUND_LOOP_FADE s to `level` (linear, of the
# file's own) and out again; silent, it stops. `loops`: the ship's own {node name: loop} (the mixer
# keeps one per ship, so it looks nothing up by name); without it, the loop is found by name. A loop
# off and silent is left alone (nothing about it would change); one faded out stays in `loops`.
func _drive_loop(body: Spatial, slot: String, node_name: String, on: bool, level: float, delta: float, loops = null) -> void:
	var loop = null
	if loops == null:
		loop = body.get_node_or_null(node_name)
	elif loops.has(node_name):
		loop = loops[node_name]
		if not is_instance_valid(loop):
			loops.erase(node_name)
			loop = null
	if loop == null and not on:
		return
	if bank.stream(slot) == null:
		return
	if loop == null:
		loop = _attach_loop(slot, body, node_name)
		loop.set_meta("gain", 0.0)
		if loops != null:
			loops[node_name] = loop
	if not on and not loop.playing and float(loop.get_meta("gain", 0.0)) <= 0.0:
		return
	var gain: float = move_toward(float(loop.get_meta("gain", 0.0)), 1.0 if on else 0.0, delta / Constants.SOUND_LOOP_FADE)
	loop.set_meta("gain", gain)
	set_volume_3d(loop, Constants.SOUND_EFFECTS_VOLUME_DB + linear2db(max(gain * level, 0.0001)))
	if gain > 0.0 and not loop.playing:
		loop.play()
	elif gain <= 0.0 and loop.playing:
		loop.stop()


# Whether the ship's harpoon winch is turning: reeling a hooked body in, or a loose cable back.
static func winching(body: Node) -> bool:
	var tools = body.get_node_or_null("ToolController")
	if tools == null or not tools.has_method("get_tether"):
		return false
	for index in range(tools.get_tool_count()):
		if tools.is_retracting(index):
			return true
		var tether = tools.get_tether(index)
		if tether != null and tether.is_valid() and tether.length > tether.min_length + 0.01:
			return true
	return false


# Whether the ship is venting fuel from a leak.
static func leaking(body: Node) -> bool:
	return body.has_method("get_leak_count") and body.get_leak_count() > 0


# Whether any of the ship's lasers is on.
static func laser_on(body: Node) -> bool:
	var tools = body.get_node_or_null("ToolController")
	if tools == null or not tools.has_method("get_tool_count"):
		return false
	for index in range(tools.get_tool_count()):
		var tool_template = tools.get_tool(index)
		if tool_template != null and tool_template.tool_type == "laser" and tools.is_active(index):
			return true
	return false


# A 3D sound's loudness: `db` at most, quieter with distance. Both unit_db and max_db: the listener
# sits on the player's ship, and at no distance Godot's inverse-distance gain (unit_size / distance)
# is endless, so the sound plays at max_db (+3 dB unless set) whatever unit_db says.
static func set_volume_3d(player: AudioStreamPlayer3D, db: float) -> void:
	player.unit_db = db
	player.max_db = db


# The engine loop (baked, engine.ogg) changes only in volume, and only with speed: 0 standing
# still, SOUND_ENGINE_MAX_GAIN at top speed, in proportion between; other ships' at
# SOUND_ENGINE_OTHERS_SHARE of that.
static func engine_gain(body: Spatial) -> float:
	var velocity = body.get("linear_velocity")
	var speed: float = velocity.length() if velocity is Vector3 else 0.0
	var top: float = body.get_top_speed() if body.has_method("get_top_speed") else 0.0
	var share: float = 1.0 if body == GlobalRefs.player_agent_body else Constants.SOUND_ENGINE_OTHERS_SHARE
	return Constants.SOUND_ENGINE_MAX_GAIN * share * clamp(speed / top, 0.0, 1.0) if top > 0.0 else 0.0


func _shape_3d(player: AudioStreamPlayer3D) -> void:
	player.unit_size = Constants.SOUND_UNIT_SIZE
	player.max_distance = Constants.SOUND_MAX_DISTANCE
	player.attenuation_filter_cutoff_hz = 20500.0  # No muffling with distance: there is no air
	player.bus = AudioBuses.EFFECTS


func _connect(emitter: Object, signal_name: String, method: String, binds: Array = []) -> void:
	if not emitter.is_connected(signal_name, self, method):
		emitter.connect(signal_name, self, method, binds)


static func _owner_of(component: Node) -> Node:
	return component.get_parent()


# --- Events ---

func _on_settings_changed(key, _value) -> void:
	if AudioBuses.OPTIONS.values().has(key):
		AudioBuses.apply()
	if key == "effects":
		_sync_effects_process()


func _on_tool_activated(_index: int, _target, tools: Node) -> void:
	play("tool_on", _owner_of(tools), tools)


# Changing target is no switch; running out of rounds is a dry click instead.
func _on_tool_deactivated(_index: int, reason: String, tools: Node) -> void:
	if reason == "retarget":
		return
	play("out_of_ammo" if reason == "empty" else "tool_off", _owner_of(tools), tools)


func _on_hold_full(_index: int, tools: Node) -> void:
	if _owner_of(tools) == GlobalRefs.player_agent_body:
		play("hold_full")


func _on_cable_retracted(tether: Node) -> void:
	var holder = tether.get("holder")
	if is_instance_valid(holder) and holder.is_inside_tree():
		play("cable_retracted", holder, holder)


func _on_decoy_launched(_decoy, body: Node) -> void:
	if is_instance_valid(body) and body.is_inside_tree():
		play("decoy_launch", body, body)


func _on_tool_cycled(index: int, target, _quality, damage, tools: Node) -> void:
	var tool_template = tools.get_tool(index)
	if tool_template == null:
		return
	var body: Node = _owner_of(tools)
	match tool_template.tool_type:
		"laser":
			if float(damage) > 0.0 and is_instance_valid(target) and target is Spatial:
				_weapon_hit("laser_hit", target)  # Only the hit is heard; the shooter hums
		"harpoon":
			if tools.get_tether(index) != null and target == tools.get_target(index):
				play("harpoon_launch", body, tools)
				var tether: Node = tools.get_tether(index)
				if not tether.is_connected("hooked", self, "_on_hooked"):
					tether.connect("hooked", self, "_on_hooked", [target], CONNECT_ONESHOT)


func _on_tool_blocked(index: int, _target, blocker, tools: Node) -> void:
	var tool_template = tools.get_tool(index)
	if tool_template != null and tool_template.tool_type == "laser" and is_instance_valid(blocker) and blocker is Spatial:
		_weapon_hit("laser_hit", blocker)  # The beam lands on what is in the way


func _on_projectile_fired(_index: int, projectile: Node, tools: Node) -> void:
	var missile: bool = projectile is MissileScript
	play("missile_launch" if missile else "cannon_fire", _owner_of(tools), tools)
	_connect(projectile, "hit", "_on_projectile_hit")
	if missile and bank.stream("missile_engine") != null:
		call_deferred("_attach_missile_loop", projectile)


func _attach_missile_loop(missile: Spatial) -> void:
	if is_instance_valid(missile) and missile.is_inside_tree():
		var loop: AudioStreamPlayer3D = _attach_loop("missile_engine", missile)
		if loop != null:
			_missiles.append([missile, loop])


func _on_projectile_hit(projectile: Node, body, _damage) -> void:
	if projectile is MissileScript:
		play("missile_burst", projectile)
		_mark_weapon_hit(body)
	elif body is AgentScript:
		play("cannon_hit", projectile)
		_mark_weapon_hit(body)
	elif body != null:
		play("rock_hit", projectile)


func _on_missile_intercepted(_index: int, missile: Node, destroyed: bool, _tools: Node) -> void:
	if not is_instance_valid(missile):
		return
	play("laser_hit", missile)
	if destroyed:
		play("missile_burst", missile)


# A weapon's own hit sound at `body`, which then plays no hull_hit for the same damage.
func _weapon_hit(slot: String, body: Spatial) -> void:
	play(slot, body, body)
	_mark_weapon_hit(body)


func _mark_weapon_hit(body) -> void:
	if is_instance_valid(body) and body is Object:
		_weapon_hits[body.get_instance_id()] = OS.get_ticks_msec()


func _on_hooked(target) -> void:
	if is_instance_valid(target):
		play("harpoon_hook", target, target)


func _on_salvage(_index: int, _what, tools: Node) -> void:
	play("salvage", _owner_of(tools), tools)


func _on_salvage_lance(_index: int, tools: Node) -> void:
	play("salvage", _owner_of(tools), tools)


func _on_lance_launched(_target, lance: Node) -> void:
	play("lance_launch", _owner_of(lance), lance)


# A ship, or the biggest chunk broken off a rock.
func _on_lance_struck(target, _damage) -> void:
	if is_instance_valid(target):
		_weapon_hit("lance_strike", target)
		if not target is AgentScript:
			play("rock_break", target, target)


func _on_lance_glanced(target, _reason) -> void:
	if is_instance_valid(target):
		play("lance_glance", target, target)


# Deferred: a weapon's hit sound comes in the same frame as its damage, before or after it.
func _on_agent_damaged(body, _amount, _source) -> void:
	if is_instance_valid(body) and body is Spatial and body.is_inside_tree():
		call_deferred("_hull_hit", weakref(body))


func _hull_hit(ref: WeakRef) -> void:
	var body = ref.get_ref()
	if body == null or not body.is_inside_tree():
		return
	if OS.get_ticks_msec() - int(_weapon_hits.get(body.get_instance_id(), -100000)) < WEAPON_HIT_WINDOW:
		return  # Its weapon's own hit sound covers it
	play("hull_hit", body, body)


func _on_agent_disabled(body) -> void:
	if is_instance_valid(body) and body is Spatial and body.is_inside_tree():
		play("ship_wrecked", body, body)


func _on_announcement(_message, level) -> void:
	play("notice_" + str(level) if SoundBank.SLOTS.has("notice_" + str(level)) else "notice_info")


func _on_radio_message(_speaker, _text) -> void:
	if GameState.player_docked_at != "":
		return
	play("radio")


# A pack seen at once is one notice, not one per ship.
func _on_hostile_detected(_ship) -> void:
	play("hostile_detected", null, null, Constants.SOUND_ALERT_GAP)


func _on_hostile_aware(_ship) -> void:
	play("hostile_aware", null, null, Constants.SOUND_ALERT_GAP)


func _on_agent_charged(body, _charger) -> void:
	if body == GlobalRefs.player_agent_body:
		play("lance_warning", null, null, Constants.SOUND_ALERT_GAP)


func _on_player_target_selected(_target) -> void:
	play("target_selected")


func _on_player_traded(_what) -> void:
	play("trade")


func _on_player_interactions_changed() -> void:
	play("interaction")


func _on_dock_available(_location_id) -> void:
	play("dock_ready")


func _on_player_docked(_location_id) -> void:
	play("docked")


func _on_player_undocked() -> void:
	play("undocked")


func _on_button_pressed() -> void:
	play("ui_press")
