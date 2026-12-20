# HUD target projector: builds, positions and filters projected target brackets for MainHUD.

extends Reference
const Interp = preload("res://src/core/utils/interp.gd")

const CombatAssessment = preload("res://src/core/systems/combat_assessment.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const ScreenSpace = preload("res://src/core/ui/screen_space.gd")
const Standing = preload("res://src/core/systems/standing.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")

var _hud: Control
var _last_full_refresh_ms := -1000000  # OS ticks of the last full world-bracket refresh
var _slice_cursor: int = 0  # Next bracket of the refresh round (_refresh_bracket_slice)
var _world_bracket_list: Array = []  # Flat [button, ...] mirror of _hud._world_target_buttons (zero per-frame alloc)
var _world_bracket_keys: Array = []  # Parallel [instance_id, ...] mirror for slice iteration

func _init(hud: Control) -> void:
	_hud = hud

func get_projected_target_distance_fade_alpha(screen_pos: Vector2, viewport_rect: Rect2) -> float:
	if not _hud._is_projected_target_center_fade_enabled():
		return 1.0
	var viewport_center = viewport_rect.position + (viewport_rect.size / 2.0)
	var max_distance = max((viewport_rect.size / 2.0).length(), 1.0)
	var normalized_distance = clamp(screen_pos.distance_to(viewport_center) / max_distance, 0.0, 1.0)
	return compute_projected_target_distance_fade_alpha(normalized_distance)

func compute_projected_target_distance_fade_alpha(normalized_distance: float) -> float:
	var safe_normalized_distance = clamp(normalized_distance, 0.0, 1.0)
	return lerp(1.0, _hud.PROJECTED_TARGET_EDGE_ALPHA, pow(safe_normalized_distance, _hud.PROJECTED_TARGET_EDGE_POW))

func apply_projected_target_distance_fade(button: Control, fade_alpha: float) -> void:
	if is_instance_valid(button) and button.has_method("set_distance_fade_alpha"):
		button.call("set_distance_fade_alpha", fade_alpha)

func get_projected_target_overlay_kind(target_ref) -> String:
	if is_route_target(target_ref):
		return _hud.OVERLAY_KIND_JUMP
	if not (is_instance_valid(target_ref) and target_ref is Node):
		return ""
	if target_ref.is_in_group("jump_point"):
		return _hud.OVERLAY_KIND_JUMP
	if is_stellar_target(target_ref):
		return _hud.OVERLAY_KIND_STELLAR
	return _hud.OVERLAY_KIND_STRUCTURES

func is_projected_target_overlay_enabled(overlay_kind: String) -> bool:
	match overlay_kind:
		_hud.OVERLAY_KIND_STRUCTURES:
			return _hud._overlay_structures_enabled
		_hud.OVERLAY_KIND_STELLAR:
			return _hud._overlay_stellar_enabled
		_hud.OVERLAY_KIND_JUMP:
			return _hud._overlay_jump_enabled
		_:
			return true

# Celestial objects: stars, planets, moons, asteroids, beacons and wrecks (the stellar overlay toggle). A ship
# turns into one when it is wrecked: brackets re-check every refresh.
func is_stellar_target(target_node: Node) -> bool:
	if target_node.is_in_group("asteroid") or target_node.is_in_group("celestial") or target_node.is_in_group("beacon") or target_node.get("is_wreck"):
		return true
	if not (target_node is StaticBody):
		return false
	if target_node.is_in_group("dockable_station") or target_node.is_in_group("jump_point"):
		return false
	var lower_name = str(target_node.name).to_lower()
	for token in ["star", "planet", "moon", "sun"]:
		if lower_name.find(token) != -1:
			return true
	return false

func is_route_target(target_ref) -> bool:
	return is_instance_valid(target_ref) and target_ref.get("target_kind") == "jump_route"  # Freed bodies are not null

func is_target_valid(target_ref) -> bool:
	if not is_instance_valid(target_ref):
		return false
	if is_route_target(target_ref):
		return true
	return is_instance_valid(target_ref)

func get_projection_origin() -> Vector3:
	if is_instance_valid(GlobalRefs.player_agent_body):
		return Interp.origin(GlobalRefs.player_agent_body)
	if is_instance_valid(_hud._main_camera):
		return _hud._main_camera.global_transform.origin
	return Vector3.ZERO

func get_target_world_position(target_ref) -> Vector3:
	if is_route_target(target_ref):
		return target_ref.get_projection_world_position(
			get_projection_origin(),
			Constants.SECTOR_JUMP_ARRIVAL_RADIUS
		)
	if is_instance_valid(target_ref) and target_ref is Spatial:
		return Interp.origin(target_ref)
	return Vector3.ZERO

func clear_route_target_overlay() -> void:
	for selection_key in _hud._route_target_buttons:
		var button = _hud._route_target_buttons[selection_key]
		if is_instance_valid(button):
			button.queue_free()
	_hud._route_target_buttons.clear()
	_hud._refresh_process_state()

func clear_world_target_overlay() -> void:
	for instance_id in _hud._world_target_buttons:
		var button = _hud._world_target_buttons[instance_id]
		if is_instance_valid(button):
			button.queue_free()
	_hud._world_target_buttons.clear()
	_world_bracket_list.clear()
	_world_bracket_keys.clear()
	_slice_cursor = 0
	_hud._refresh_process_state()

func rebuild_projected_target_overlays() -> void:
	rebuild_route_target_overlay()
	rebuild_world_target_overlay()

func rebuild_route_target_overlay() -> void:
	clear_route_target_overlay()
	if not is_instance_valid(_hud.projected_target_overlay):
		return
	var current_sector_id: String = GameState.current_sector_id
	if current_sector_id == "" or not Constants.jumps_enabled:
		return
	var route_targets: Array = _hud._route_target_provider.build_targets_for_sector(current_sector_id)
	for route_target in route_targets:
		var button = _hud._instance_projected_target_bracket()
		if button == null:
			continue
		button.name = "Route_%s" % route_target.target_sector_id
		button.configure_target(route_target)
		button.connect("pressed", _hud, "_on_route_target_button_pressed", [route_target])
		_hud.projected_target_overlay.add_child(button)
		_hud._route_target_buttons[route_target.selection_key] = button
	update_route_target_selection_state()
	_hud._refresh_process_state()

# The world's brackets brought in line with the zone (a zone or sector loaded): a bracket for every
# target that has none, none for targets gone. Brackets that stay keep their state, so none blinks.
# Ships, chunks and loose lances that come and go later are added and removed one by one (MainHUD:
# agent_spawned, debris_spawned, agent_despawning), never by a sweep of the whole zone.
func rebuild_world_target_overlay() -> void:
	if not is_instance_valid(_hud.projected_target_overlay):
		clear_world_target_overlay()
		return
	var keep := {}
	for target_node in collect_world_projected_targets():
		keep[target_node.get_instance_id()] = true
		add_world_target(target_node)
	for instance_id in _hud._world_target_buttons.keys():
		if not keep.has(instance_id):
			_free_world_bracket(instance_id)
	update_world_target_selection_state()
	_hud._refresh_process_state()


# One bracket for `target_node`, unless it has one; whether it shows is worked out at once (it
# appears after HUD_BRACKET_APPEAR_DELAY, placed), not at the next refresh round.
func add_world_target(target_node: Node) -> void:
	if not is_instance_valid(_hud.projected_target_overlay):
		return
	var instance_id: int = target_node.get_instance_id()
	var existing = _hud._world_target_buttons.get(instance_id)
	if is_instance_valid(existing) and existing.target_ref == target_node:
		return
	if existing != null:
		_free_world_bracket(instance_id)  # A freed target's id, reused
	var button = _hud._instance_projected_target_bracket()
	if button == null:
		return
	button.name = "World_%s" % instance_id
	button.configure_target(target_node, _hud._resolve_target_display_name(target_node))
	button.connect("pressed", _hud, "_on_world_target_button_pressed", [target_node])
	button.visible = false  # Until placed (update_world_target_overlay, _appears)
	_hud.projected_target_overlay.add_child(button)
	_hud._world_target_buttons[instance_id] = button
	_world_bracket_list.append(button)
	_world_bracket_keys.append(instance_id)
	if target_node is Spatial and target_node.is_inside_tree():
		button.world_shown = _refresh_world_bracket(button, target_node)


# `target_node` is going (despawned, cleared): its bracket goes with it.
func remove_world_target(target_node: Node) -> void:
	if is_instance_valid(target_node):
		_free_world_bracket(target_node.get_instance_id())


# `target_node` changed what it is (a ship became a wreck): its bracket's name, colours and showing.
func restyle_world_target(target_node: Node) -> void:
	if not is_instance_valid(target_node):
		return
	var button = _hud._world_target_buttons.get(target_node.get_instance_id())
	if not is_instance_valid(button):
		add_world_target(target_node)
		return
	button.configure_target(target_node, _hud._resolve_target_display_name(target_node))
	if target_node is Spatial and target_node.is_inside_tree():
		button.world_shown = _refresh_world_bracket(button, target_node)


func _free_world_bracket(instance_id: int) -> void:
	var button = _hud._world_target_buttons.get(instance_id)
	_hud._world_target_buttons.erase(instance_id)
	var idx: int = _world_bracket_keys.find(instance_id)
	if idx >= 0:
		_world_bracket_keys.remove(idx)
		_world_bracket_list.remove(idx)
		if _slice_cursor > idx:
			_slice_cursor -= 1
	if is_instance_valid(button):
		button.queue_free()

func update_route_target_overlay() -> void:
	if not is_instance_valid(_hud._main_camera):
		return
	var camera_fwd = -_hud._main_camera.global_transform.basis.z.normalized()
	var viewport_rect = _hud.get_viewport_rect()
	for selection_key in _hud._route_target_buttons:
		var button = _hud._route_target_buttons[selection_key]
		if not is_instance_valid(button):
			continue
		var route_target = button.target_ref
		if not is_route_target(route_target):
			button.visible = false
			apply_projected_target_distance_fade(button, 1.0)
			continue
		var overlay_kind = get_projected_target_overlay_kind(route_target)
		if not is_projected_target_overlay_enabled(overlay_kind):
			button.visible = false
			apply_projected_target_distance_fade(button, 1.0)
			continue
		var target_world_position: Vector3 = get_target_world_position(route_target)
		var target_dir = (target_world_position - _hud._main_camera.global_transform.origin).normalized()
		var is_in_front = target_dir.dot(camera_fwd) >= 0
		var screen_pos = ScreenSpace.world_to_screen(_hud._main_camera, target_world_position)
		var is_on_screen = viewport_rect.has_point(screen_pos)
		var shown: bool = is_in_front and is_on_screen
		if button.visible != shown:
			button.visible = shown
		if shown:
			var at: Vector2 = screen_pos - (button.rect_size / 2.0)
			if button.rect_position.distance_squared_to(at) > 0.04:  # Unmoved (a fifth of a pixel): no relayout
				button.rect_position = at
			apply_projected_target_distance_fade(button, get_projected_target_distance_fade_alpha(screen_pos, viewport_rect))
		else:
			apply_projected_target_distance_fade(button, 1.0)

func collect_world_projected_targets() -> Array:
	var targets: Array = []
	if not is_instance_valid(GlobalRefs.current_zone):
		return targets
	append_world_projected_targets(GlobalRefs.current_zone, targets)
	return targets

func append_world_projected_targets(node: Node, targets: Array) -> void:
	if is_world_projectable_target(node):
		targets.append(node)
	for child in node.get_children():
		append_world_projected_targets(child, targets)

func is_world_projectable_target(node: Node) -> bool:
	if not (node is Spatial):
		return false
	if node == GlobalRefs.player_agent_body:
		return false
	if node.is_in_group("jump_point"):
		return false
	if node.is_in_group("beacon"):
		return node.get("player_visible") == true  # The NPCs' (Beacon.player_visible); beacons use collision_layer 0
	if node is RigidBody:
		if node.has_method("is_player") and node.is_player():
			return false
		return true
	if node is StaticBody:
		return node.name != "HitSurface" and node.collision_layer != Constants.HIT_SURFACE_LAYER and node.collision_layer != 0  # A ship's hit surface is part of the ship (even when disabled on layer 0)
	return false

# Brackets follow their targets every frame. Whether one shows at all (detection, overlay toggles)
# and its cues and colours are worked out only every Constants.HUD_BRACKET_REFRESH_INTERVAL, or at
# once with `full` (selection changes): they change slowly, and on a phone the per-frame work of
# ~50 brackets was a large share of the frame.
func update_world_target_overlay(full: bool = true) -> void:
	if not is_instance_valid(_hud._main_camera):
		return
	var now: int = OS.get_ticks_msec()
	if full:
		_last_full_refresh_ms = now
	else:
		_refresh_bracket_slice(now)
	# Per frame and per bracket, so kept lean: the camera read once; a bracket that does not show
	# (undetected, its overlay off: the slow re-check's world_shown) costs one test; one behind the
	# camera is not projected; a hidden one is not faded.
	var camera: Camera = _hud._main_camera
	var camera_transform: Transform = camera.global_transform
	var camera_origin: Vector3 = camera_transform.origin
	var camera_fwd: Vector3 = -camera_transform.basis.z
	var viewport_rect = _hud.get_viewport_rect()
	var fade_on: bool = _hud._is_projected_target_center_fade_enabled()
	var screen_scale: Vector2 = ScreenSpace._scale(camera)  # ScreenSpace.world_to_screen's scale, read once
	for button in _world_bracket_list:
		if not is_instance_valid(button):
			continue
		var target_node = button.target_ref
		if full and is_instance_valid(target_node) and target_node is Spatial:
			button.world_shown = _refresh_world_bracket(button, target_node)
		if not button.world_shown or not is_instance_valid(target_node):
			if button.visible or button.wanted_since >= 0:  # Else already hidden: nothing to do
				_hide_world_bracket(button)
			continue
		var target_world_position: Vector3 = Interp.origin(target_node)
		var wanted: bool = (target_world_position - camera_origin).dot(camera_fwd) >= 0.0
		var screen_pos := Vector2.ZERO
		if wanted:
			screen_pos = camera.unproject_position(target_world_position) * screen_scale
			wanted = viewport_rect.has_point(screen_pos)
		if not wanted:
			if button.visible or button.wanted_since >= 0:
				_hide_world_bracket(button)
			continue
		var at: Vector2 = screen_pos - (button.rect_size / 2.0)  # Placed even while it waits to appear: it shows where it belongs
		if button.rect_position.distance_squared_to(at) > 0.04:  # Unmoved (a fifth of a pixel): no relayout
			button.rect_position = at
		var shown: bool = _appears(button, true, now)
		if button.visible != shown:
			button.visible = shown
		if shown:
			button.set_distance_fade_alpha(get_projected_target_distance_fade_alpha(screen_pos, viewport_rect) if fade_on else 1.0)
	if full:
		_limit_mark_distances()  # After the loop: it goes by the fresh world_shown


func _hide_world_bracket(button) -> void:
	button.wanted_since = -1
	if button.visible:
		button.visible = false
		button.set_distance_fade_alpha(1.0)


# A bracket about to show (new, just detected, come on screen) waits HUD_BRACKET_APPEAR_DELAY first,
# placed meanwhile: it no longer flashes in the corner before its first placement and size. The wait
# runs from when it was first wanted, until it is not.
func _appears(button, wanted: bool, now: int) -> bool:
	if not wanted:
		button.wanted_since = -1
		return false
	if button.wanted_since < 0:
		button.wanted_since = now
		return false
	return now - button.wanted_since >= int(Constants.HUD_BRACKET_APPEAR_DELAY * 1000.0)

# The slow re-check of each bracket (shown, cues, colours: _refresh_world_bracket) spread over the
# frames: a slice each frame, so each comes round every HUD_BRACKET_REFRESH_INTERVAL without all of
# them in one frame (a crowd's brackets made a spike every quarter second). The distance marks are
# re-ranked as a round begins.
func _refresh_bracket_slice(now: int) -> void:
	var total: int = _world_bracket_keys.size()
	if total == 0:
		return
	var dt: float = clamp((now - _last_full_refresh_ms) / 1000.0, 0.0, Constants.HUD_BRACKET_REFRESH_INTERVAL)
	_last_full_refresh_ms = now
	var count: int = int(min(total, max(1.0, ceil(total * dt / Constants.HUD_BRACKET_REFRESH_INTERVAL))))
	for _i in range(count):
		total = _world_bracket_keys.size()
		if total == 0:
			return
		if _slice_cursor >= total:
			_slice_cursor = 0
			_limit_mark_distances()
		var key = _world_bracket_keys[_slice_cursor]
		var button = _world_bracket_list[_slice_cursor]
		_slice_cursor += 1
		if is_instance_valid(button) and is_instance_valid(button.target_ref) and button.target_ref is Spatial:
			button.world_shown = _refresh_world_bracket(button, button.target_ref)
		elif button != null:
			_free_world_bracket(key)  # Its target went without a word: the bracket goes too


# Only the nearest Constants.HUD_MARK_DISTANCES hostiles the player sees show their distance by their
# mark (the selected target always does): a crowd's numbers would stack. Only shown brackets
# (world_shown) are ranked: a hidden one shows no number, and asking every ship in the sector
# whether it is hostile made a spike of a few ms every round of the slow re-check.
func _limit_mark_distances() -> void:
	var player = GlobalRefs.player_agent_body
	if not (is_instance_valid(player) and player is Spatial and player.is_inside_tree()):
		return
	var hostiles: Array = []
	for instance_id in _hud._world_target_buttons:
		var button = _hud._world_target_buttons[instance_id]
		if not is_instance_valid(button) or button.get("mark_distance_allowed") == null:
			continue
		var target_node = button.target_ref
		var hostile: bool = button.world_shown and is_instance_valid(target_node) and target_node is Spatial and target_node.is_inside_tree() and target_node.has_method("is_enemy_of") \
			and not target_node.get("is_wreck") and target_node.is_enemy_of(player) and (not player.has_method("detects") or player.detects(target_node))
		if hostile:
			hostiles.append([player.global_transform.origin.distance_squared_to(target_node.global_transform.origin), button])
		else:
			button.mark_distance_allowed = true  # Not hostile: shows none anyway
	hostiles.sort_custom(self, "_nearer")
	for index in range(hostiles.size()):
		hostiles[index][1].mark_distance_allowed = index < Constants.HUD_MARK_DISTANCES


func _nearer(a: Array, b: Array) -> bool:
	return a[0] < b[0]


# The slow part of a world bracket: whether it shows (detected, its overlay on) and its cues and
# colours. Returns whether it shows.
func _refresh_world_bracket(button, target_node) -> bool:
	var player = GlobalRefs.player_agent_body
	var is_ship: bool = target_node.has_method("is_enemy_of")
	var is_wing: bool = is_ship and preload("res://src/core/systems/interactions.gd").is_wingman(target_node)
	if not is_wing and is_instance_valid(player) and player.has_method("detects") and not player.detects(target_node):
		return false  # Undetected ships get no bracket (same rule as for AI); wingmen are always visible
	if button.has_method("set_context_hint") and is_ship:
		# Cues change as the fight does; only the selected (labelled) bracket shows them.
		button.set_context_hint(get_projected_target_context_hint(target_node) if button.get("_is_selected") else "")
		button.refresh_style()  # Colours too: a ship turns hostile, a ship becomes a wreck
	elif button.has_method("refresh_style"):
		if target_node.get("mineable") == true:
			var worked: bool = target_node.has_method("get_deposit") and target_node.get_deposit() <= 0
			if button.get("_was_worked_out") != worked:
				button._was_worked_out = worked
				button.refresh_style()
		elif target_node.is_in_group("beacon"):
			button.refresh_style()  # A patrol beacon's standing changed
	if target_node.is_in_group("beacon") and str(target_node.get("kind")) in ["patrol", "distress"]:
		return true
	return is_projected_target_overlay_enabled(get_projected_target_overlay_kind(target_node))

func get_route_target_selection_key() -> String:
	if is_route_target(_hud._current_target):
		return _hud._current_target.selection_key
	return ""

func update_route_target_selection_state() -> void:
	var selected_key = get_route_target_selection_key()
	for selection_key in _hud._route_target_buttons:
		var button = _hud._route_target_buttons[selection_key]
		if is_instance_valid(button):
			button.set_selected_state(selection_key == selected_key)
			if button.has_method("set_context_hint"):
				button.call("set_context_hint", get_projected_target_context_hint(button.target_ref))

func get_world_target_instance_id() -> int:
	if is_instance_valid(_hud._current_target) and _hud._current_target is Spatial and not is_route_target(_hud._current_target):
		return _hud._current_target.get_instance_id()
	return -1

# Under the selected bracket's name: only how a fight with a live ship would go (EASY .. DEADLY).
# Whose side it is on and whether it sees the player the bracket's colour and brightness say; the
# rest (bounty, what it is doing, its rank) is in the debug overlay's TARGET column (get_ship_cues).
func get_projected_target_context_hint(target_ref) -> String:
	if not (is_instance_valid(target_ref) and target_ref is Node and target_ref.has_method("is_enemy_of") and not target_ref.get("is_wreck")):
		return ""
	var player = GlobalRefs.player_agent_body
	if not (is_instance_valid(player) and player.has_method("get_damage_per_second")):
		return ""
	return Strings.word(CombatAssessment.difficulty_label(CombatAssessment.duel_advantage(player, target_ref)))


# The player's read of a live ship, in words, for the debug overlay: what it is doing, whether it is
# hostile to the player, and (detailed) its bounty, rank, how tough it is and whether it can see the
# player.
func get_ship_cues(target_ref, detailed: bool = true) -> Array:
	var cues: Array = []
	var player = GlobalRefs.player_agent_body
	if not (is_instance_valid(target_ref) and target_ref is Node and target_ref.has_method("is_enemy_of") and not target_ref.get("is_wreck")):
		return cues
	if not (is_instance_valid(player) and player.has_method("get_damage_per_second")):
		return cues
	var hostile: bool = target_ref.is_enemy_of(player)
	if hostile:
		cues.append(Strings.word("HOSTILE"))
	elif Standing.label(target_ref.get("faction")) == "FRIENDLY":
		cues.append(Strings.word("FRIENDLY"))
	if detailed:
		var price: float = Bounty.claimable(player, target_ref)
		if price >= 1.0:
			cues.append(Strings.t("hud.cue.bounty", [int(round(price))]))
	var ai = target_ref.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai == null:
		ai = target_ref.get_node_or_null(Constants.PLATFORM_CONTROLLER_NODE_NAME)  # A weapon platform
	if ai != null and ai.has_method("get_activity_label") and ai.get_activity_label() != "":
		cues.append(Strings.word(ai.get_activity_label()))
	if detailed and PilotLevel.of(target_ref) >= 0:
		cues.append(Strings.word(PilotLevel.name_of(PilotLevel.of(target_ref))))
	var uid = target_ref.get("evo_uid")
	if detailed and uid != null and str(uid) != "":  # Its place in its group (Evolution ranks)
		var rank: int = Evolution.rank_of(str(uid))
		var record: Dictionary = Evolution.get_record(str(uid))
		if rank == 1 and Evolution.leader_of(target_ref.faction, str(record.get("zone", ""))) == target_ref:
			cues.append(Strings.t("hud.cue.leader"))
		elif rank > 0:
			cues.append(Strings.t("hud.cue.rank", [rank, Evolution.group_of(target_ref.faction, str(record.zone)).size()]))
	if detailed or hostile:
		cues.append(Strings.word(CombatAssessment.difficulty_label(CombatAssessment.duel_advantage(player, target_ref))))
		cues.append(Strings.t("hud.cue.sees_you") if target_ref.detects(player) else Strings.t("hud.cue.unaware"))
	return cues

# The selected bracket labelled with its cues; the one selected before back to a bare mark. Only
# brackets whose selection changes are touched (cues are worked out for the selected one alone: the
# others show none).
func update_world_target_selection_state() -> void:
	var selected_instance_id = get_world_target_instance_id()
	for instance_id in _hud._world_target_buttons:
		var button = _hud._world_target_buttons[instance_id]
		if not is_instance_valid(button):
			continue
		var selected: bool = instance_id == selected_instance_id
		if not selected and not button._is_selected:
			continue
		button.set_selected_state(selected)
		if button.has_method("set_context_hint"):
			button.set_context_hint(get_projected_target_context_hint(button.target_ref) if selected else "")
