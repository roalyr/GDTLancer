# ProjectedTargetBracket: on-screen bracket for a world or jump-route target, with label, distance and selection.
# Visual only: it never takes the mouse. PointerRouter hit-tests brackets and emits "pressed".
# Distance: the selected target's, in the large font (font_large.tres); a live hostile ship shows
# its own while unselected too, beside its mark. Distances are never dimmed for awareness.
# A ship in an interaction with the player (Interactions: escorting, escorted, in its wing or
# caravan) has its diamond filled in its side's colour, as a hostile that has seen the player does.
# A live hostile ship's mark carries its pilot level as pips (TargetMarker, PilotLevel).
# Selected, a ship's or station's cross and circle (and distance) take its side's colour; anything
# else's stay yellow.

extends Button

const BRACKET_TEXTURE_RECT_SIZE = Vector2(150, 150)
const TargetMarker = preload("res://src/core/ui/main_hud/target_marker.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const DISTANCE_KILOUNIT_SCALE = 1000.0
const DISTANCE_PLAIN_THRESHOLD = 2000.0
const DISTANCE_DECIMAL_K_THRESHOLD = 10000.0
const DISTANCE_SINGLE_DECIMAL_K_THRESHOLD = 100000.0
const DISTANCE_FAR_THRESHOLD = 1000000.0
const DISTANCE_RECT_SELECTED = Rect2(12, -62, 130, 50)  # The distance's box, from the bracket's centre
const DISTANCE_RECT_MARK = Rect2(10, -38, 90, 30)  # Beside an unselected mark
const PING_PULSE_DURATION = 0.65  # s a bracket gently grows and returns when its ship pings
const PING_PULSE_EXTRA_SCALE = 0.65

var target_ref = null
var world_shown: bool = false  # HUDTargetProjector's slow re-check: shows at all (detected, its overlay on)
var wanted_since: int = -1  # HUDTargetProjector: ms it has been wanted on screen since (-1 not), for its appear delay
var _is_selected: bool = false
var _normal_bracket: TextureRect = null  # Holds the unselected mark (TargetMarker) and tints it
var _marker: Control = null
var _selected_bracket: TextureRect = null
var _distance_panel: Control = null
var _distance_label: Label = null
var _label_synced := false  # What the label shows now (_sync_label): text, and colour if any
var _shown_text := ""
var _shown_color = null
var _info_panel: Control = null
var _info_label: Label = null
var _target_label: String = ""
var _context_hint: String = ""
var _distance_fade_alpha: float = 1.0
var _shows_mark_distance: bool = false  # Unselected, a live hostile ship: its distance shown
var mark_distance_allowed: bool = true setget set_mark_distance_allowed  # The projector: one of the nearest HUD_MARK_DISTANCES hostiles
var _distance_style = null  # [selected, colour] the distance label was last styled with
var _ping_pulse_left: float = 0.0


func _ready() -> void:
	add_to_group("projected_target_bracket")
	flat = true
	focus_mode = Control.FOCUS_NONE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect_min_size = BRACKET_TEXTURE_RECT_SIZE
	_cache_scene_nodes()
	_apply_bracket_style()
	_apply_distance_fade_alpha()
	_sync_label()
	_sync_distance_label()
	_refresh_distance_process_state()
	if not EventBus.is_connected("scanner_pinged", self, "_on_scanner_pinged"):
		EventBus.connect("scanner_pinged", self, "_on_scanner_pinged")


func _process(delta: float) -> void:
	if _is_selected:
		_apply_selected_color()  # A hostile can become a wreck while selected
	if _is_selected or _shows_mark_distance:
		_sync_distance_label()
	if _ping_pulse_left > 0.0:
		_ping_pulse_left = max(0.0, _ping_pulse_left - delta)
		var t: float = 1.0 - (_ping_pulse_left / PING_PULSE_DURATION)
		var s: float = 1.0 + PING_PULSE_EXTRA_SCALE * sin(PI * t) if _ping_pulse_left > 0.0 else 1.0
		_set_bracket_pulse_scale(s)
		if _ping_pulse_left <= 0.0:
			_refresh_distance_process_state()


func _on_scanner_pinged(agent_body) -> void:
	if visible and is_instance_valid(target_ref) and agent_body == target_ref:
		trigger_ping_pulse()


func trigger_ping_pulse() -> void:
	_ping_pulse_left = PING_PULSE_DURATION
	_refresh_distance_process_state()


func _set_bracket_pulse_scale(s: float) -> void:
	for node in [_normal_bracket, _selected_bracket]:
		if is_instance_valid(node):
			node.rect_pivot_offset = node.rect_size * 0.5
			node.rect_scale = Vector2(s, s)


var _cached_mark_scale: float = 1.0


func configure_target(new_target_ref, new_target_label: String = "") -> void:
	target_ref = new_target_ref
	_target_label = new_target_label
	_cached_mark_scale = TargetMarker.ship_scale_for(target_ref) if TargetKinds.kind_of(target_ref) == "ship" else 1.0
	_apply_bracket_style()
	_sync_label()
	_sync_distance_label()
	_refresh_distance_process_state()


func set_selected_state(is_selected: bool) -> void:
	if _is_selected == is_selected:
		return
	_is_selected = is_selected
	_apply_bracket_style()
	_sync_label()
	_sync_distance_label()
	_refresh_distance_process_state()


func set_mark_distance_allowed(allowed: bool) -> void:
	if mark_distance_allowed == allowed:
		return
	mark_distance_allowed = allowed
	_apply_bracket_style()


func set_context_hint(new_context_hint: String = "") -> void:
	if _context_hint == new_context_hint:
		return
	_context_hint = new_context_hint
	_sync_label()


func set_distance_fade_alpha(distance_fade_alpha: float) -> void:
	var safe_alpha = clamp(distance_fade_alpha, 0.0, 1.0)
	if is_equal_approx(_distance_fade_alpha, safe_alpha):
		return
	_distance_fade_alpha = safe_alpha
	_apply_distance_fade_alpha()


# How strong an unselected mark is at `distance` m from the player: full within HUD_MARK_FADE_NEAR,
# fading to HUD_MARK_FADE_MIN (never gone) by HUD_MARK_FADE_FAR.
static func mark_fade(distance: float) -> float:
	var t: float = clamp((distance - Constants.HUD_MARK_FADE_NEAR) / (Constants.HUD_MARK_FADE_FAR - Constants.HUD_MARK_FADE_NEAR), 0.0, 1.0)
	return lerp(1.0, Constants.HUD_MARK_FADE_MIN, t)


func _cache_scene_nodes() -> void:
	_normal_bracket = get_node_or_null("BracketNormal")
	_selected_bracket = get_node_or_null("BracketSelected")
	_distance_panel = get_node_or_null("DistancePanel")
	_distance_label = get_node_or_null("DistancePanel/DistanceLabel")
	_info_panel = get_node_or_null("InfoPanel")
	_info_label = get_node_or_null("InfoPanel/InfoLabel")

	if is_instance_valid(_normal_bracket):
		_normal_bracket.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_normal_bracket.focus_mode = Control.FOCUS_NONE
		_normal_bracket.texture = null  # A cross cluttered the view: a TargetMarker instead
		_marker = TargetMarker.new()
		_marker.name = "Marker"
		_normal_bracket.add_child(_marker)

	if is_instance_valid(_selected_bracket):
		_selected_bracket.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_selected_bracket.focus_mode = Control.FOCUS_NONE

	if is_instance_valid(_distance_panel):
		_distance_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_distance_panel.focus_mode = Control.FOCUS_NONE

	if is_instance_valid(_distance_label):
		_distance_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_distance_label.focus_mode = Control.FOCUS_NONE

	if is_instance_valid(_info_panel):
		_info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_info_panel.focus_mode = Control.FOCUS_NONE

	if is_instance_valid(_info_label):
		_info_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_info_label.focus_mode = Control.FOCUS_NONE


func _apply_bracket_style() -> void:
	if is_instance_valid(_normal_bracket):
		_normal_bracket.visible = not _is_selected
		var kind: String = TargetKinds.kind_of(target_ref)
		if _is_route_target(target_ref) or _is_jump_point_target(target_ref):
			_normal_bracket.modulate = _get_jump_route_color()
		elif _is_live_ship():
			_normal_bracket.modulate = _awareness_shade(_get_ship_color())
		else:
			_normal_bracket.modulate = _get_ship_color()
			if kind in ["rock", "body"]:
				_normal_bracket.modulate.a *= Constants.UI_CELESTIAL_ALPHA
			if kind == "rock" and is_worked_out(target_ref):
				_normal_bracket.modulate.a *= Constants.UI_WORKED_OUT_ALPHA
		var hostile: bool = kind in ["ship", "platform", "station"] and TargetKinds.side_of(target_ref, GlobalRefs.player_agent_body) == "hostile"
		if is_instance_valid(_marker):
			var partner: bool = kind == "ship" and _is_partner()  # In an interaction with the player: filled in its side's colour
			var level: int = PilotLevel.of(target_ref) if kind == "ship" and hostile and _is_live_ship() else -1  # Pips: a hostile's pilot level
			var is_filled: bool = (kind == "ship" and (partner or hostile and _is_live_ship() and _sees_player())) or (kind == "platform" and hostile and _sees_player())
			var scale_factor: float = _cached_mark_scale if kind == "ship" else 1.0
			_marker.set_mark(kind, hostile, is_filled, level, scale_factor)
			var player = GlobalRefs.player_agent_body
			var near: bool = not (target_ref is Spatial and is_instance_valid(player) and player.is_inside_tree() and target_ref.is_inside_tree())
			_marker.modulate.a = 1.0 if near else mark_fade(player.global_transform.origin.distance_to(target_ref.global_transform.origin))
	if is_instance_valid(_selected_bracket):
		_selected_bracket.visible = _is_selected
		_apply_selected_color()
	var is_wing: bool = preload("res://src/core/systems/interactions.gd").is_wingman(target_ref)
	var player = GlobalRefs.player_agent_body
	var ctrl = player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(player) else null
	var is_ward: bool = ctrl != null and ctrl.get("escort_ward") == target_ref
	var shows_mark_distance: bool = not _is_selected and mark_distance_allowed and (_is_hostile_to_player() or is_wing or is_ward)
	if shows_mark_distance != _shows_mark_distance:
		_shows_mark_distance = shows_mark_distance
		_sync_distance_label()
		_refresh_distance_process_state()


# The selected bracket (cross and circle): a live ship or a station in its side's colour, as its mark
# (red hostile, green allied, white-grey neutral; the xenohive's purple), a ship's dim while it has
# not detected the player; anything else yellow (wrecks, beacons, rocks, celestials, routes).
func _apply_selected_color() -> void:
	if not is_instance_valid(_selected_bracket):
		return
	_selected_bracket.modulate = _selected_color()


func _selected_color() -> Color:
	var kind: String = TargetKinds.kind_of(target_ref)
	if kind == "ship" and _is_live_ship():
		return _awareness_shade(_get_ship_color())
	if kind in ["station", "platform"]:
		return _get_ship_color()
	return TargetKinds.graded(Constants.COLOR_UI_TARGET_SELECTED)


func _hostile_color() -> Color:
	return TargetKinds.graded(Constants.COLOR_UI_XENOHIVE if TargetKinds.is_xenohive(target_ref) else Constants.COLOR_UI_TARGET_HOSTILE)


# Whether the target (a ship) has detected the player; true for anything that cannot tell.
func _sees_player() -> bool:
	if preload("res://src/core/systems/interactions.gd").is_wingman(target_ref):
		return true
	var player = GlobalRefs.player_agent_body
	return not target_ref.has_method("detects") or not is_instance_valid(player) or target_ref.detects(player)


# A mineable rock with no ore left (Asteroid.get_deposit): its mark is fainter.
static func is_worked_out(target) -> bool:
	return is_instance_valid(target) and target.get("mineable") == true and target.has_method("get_deposit") and target.get_deposit() <= 0


func refresh_style() -> void:
	_apply_bracket_style()
	if _is_live_ship() or is_instance_valid(target_ref) and (target_ref.get("is_wreck") or _is_dockable_target(target_ref)):
		_sync_label()  # Label colour follows the bracket's


# Unselected (TargetKinds.color_of): ships and stations green, blue or red by their side to the
# player, everything else by its kind. A ship's mark dims while it has not detected the player
# (_awareness_shade); its label does not.
func _get_ship_color() -> Color:
	if not is_instance_valid(target_ref):
		return Constants.COLOR_UI_TARGET_NEUTRAL
	if preload("res://src/core/systems/interactions.gd").is_wingman(target_ref):
		return Constants.COLOR_UI_WING
	return TargetKinds.color_of(target_ref, GlobalRefs.player_agent_body)


# `color` as it is if the ship detects the player, dimmed (Constants UI_UNAWARE_*) if not.
func _awareness_shade(color: Color) -> Color:
	if _sees_player():
		return color
	return Color(color.r * Constants.UI_UNAWARE_DIM, color.g * Constants.UI_UNAWARE_DIM, color.b * Constants.UI_UNAWARE_DIM, color.a * Constants.UI_UNAWARE_ALPHA)


# Whether the player is in an interaction with the target (Interactions; MainHUD keeps the list).
func _is_partner() -> bool:
	var hud = GlobalRefs.main_hud
	return is_instance_valid(hud) and hud.has_method("is_partner") and hud.is_partner(target_ref)


func _is_live_ship() -> bool:
	return is_instance_valid(target_ref) and target_ref.has_method("get_faction_color") and not target_ref.get("is_wreck")


func _is_hostile_to_player() -> bool:
	var player = GlobalRefs.player_agent_body
	return is_instance_valid(target_ref) and target_ref.has_method("is_enemy_of") and not target_ref.get("is_wreck") and target_ref.is_enemy_of(player)


func _apply_distance_fade_alpha() -> void:
	modulate = Color(1, 1, 1, _distance_fade_alpha)


# Changes the label only when its text or colour changes: setting a Label's text lays it out again,
# and brackets are restyled every frame.
func _sync_label() -> void:
	if not is_instance_valid(_info_label):
		return
	var label_text: String = _build_label_text()
	var color = null  # Color, or null for the theme's
	if _is_route_target(target_ref) or _is_jump_point_target(target_ref):
		color = _get_jump_route_color()
	elif _is_live_ship() or _is_dockable_target(target_ref):
		color = _get_ship_color()  # Sides read at a glance
	if _label_synced and label_text == _shown_text and typeof(color) == typeof(_shown_color) and (typeof(color) == TYPE_NIL or color == _shown_color):
		return
	_label_synced = true
	_shown_text = label_text
	_shown_color = color
	_info_label.text = label_text
	if color is Color:
		_info_label.add_color_override("font_color", color)
	else:
		_info_label.remove_color_override("font_color")
	if is_instance_valid(_info_panel):
		_info_panel.visible = label_text != ""


func _sync_distance_label() -> void:
	if not is_instance_valid(_distance_label):
		return
	var text: String = _build_distance_label_text()
	if _distance_label.text != text:
		_distance_label.text = text
	var color: Color = TargetKinds.graded(Constants.COLOR_UI_TARGET_SELECTED)
	if _is_selected:
		var kind: String = TargetKinds.kind_of(target_ref)
		if kind == "ship" and _is_live_ship() or kind in ["station", "platform"]:
			color = _get_ship_color()  # As its bracket, at full strength: never dimmed for awareness
	elif _is_hostile_to_player():
		color = _hostile_color()
	var style: Array = [_is_selected, color]
	if style == _distance_style:
		return
	_distance_style = style
	_distance_label.add_color_override("font_color", color)  # Full strength: never dimmed for awareness
	_distance_label.theme_type_variation = "LargeLabel" if _is_selected else ""  # main_theme's looks: larger while selected
	if is_instance_valid(_distance_panel):
		var box: Rect2 = DISTANCE_RECT_SELECTED if _is_selected else DISTANCE_RECT_MARK
		_distance_panel.margin_left = box.position.x
		_distance_panel.margin_top = box.position.y
		_distance_panel.margin_right = box.end.x
		_distance_panel.margin_bottom = box.end.y


func _build_distance_label_text() -> String:
	if not (_is_selected or _shows_mark_distance):
		return ""
	if _is_route_target(target_ref):
		return Strings.t("hud.cannon.far")
	if not (is_instance_valid(target_ref) and target_ref is Spatial):
		return ""
	if target_ref.is_in_group("jump_point"):
		return Strings.t("hud.cannon.far")
	if not target_ref.is_inside_tree():
		return ""
	var player_agent = GlobalRefs.player_agent_body
	if not (is_instance_valid(player_agent) and player_agent is Spatial):
		return ""
	var distance_units = player_agent.global_transform.origin.distance_to(target_ref.global_transform.origin)
	return _format_distance_label(distance_units)


func _format_distance_label(distance_units: float) -> String:
	return format_distance(distance_units)


# A distance as the HUD writes it: metres under 2 km, then km to two, one or no decimals; FAR past 1000 km.
static func format_distance(distance_units: float) -> String:
	var safe_distance_units = max(0.0, distance_units)
	if safe_distance_units >= DISTANCE_FAR_THRESHOLD:
		return Strings.t("hud.cannon.far")
	if safe_distance_units < DISTANCE_PLAIN_THRESHOLD:
		return str(int(round(safe_distance_units)))

	var distance_kilounits = safe_distance_units / DISTANCE_KILOUNIT_SCALE
	if safe_distance_units < DISTANCE_DECIMAL_K_THRESHOLD:
		return "%sk" % trim_trailing_decimal_zeros("%.2f" % distance_kilounits)
	if safe_distance_units < DISTANCE_SINGLE_DECIMAL_K_THRESHOLD:
		return "%sk" % trim_trailing_decimal_zeros("%.1f" % distance_kilounits)
	return "%dk" % int(floor(distance_kilounits))


static func trim_trailing_decimal_zeros(value_text: String) -> String:
	var trimmed_text = value_text
	while trimmed_text.find(".") != -1 and trimmed_text.ends_with("0"):
		trimmed_text = trimmed_text.substr(0, trimmed_text.length() - 1)
	if trimmed_text.ends_with("."):
		trimmed_text = trimmed_text.substr(0, trimmed_text.length() - 1)
	return trimmed_text


# Its per-frame work (the selected colour, a distance label) only while it has some: of a crowd of
# brackets most are idle marks, and each processing one is a script call a frame.
func _refresh_distance_process_state() -> void:
	set_process(_is_selected or _shows_mark_distance or _ping_pulse_left > 0.0)


func _build_label_text() -> String:
	# Only the selected target is labelled: the rest show the bare bracket (colour says whose), which
	# keeps a crowded battlefield readable and spares a label's draw calls per bracket.
	if not _is_selected:
		return ""
	if _strip_shows_target():
		return ""  # The top strip names it (and says how a fight would go)
	var primary_text = _resolve_primary_label()
	var secondary_text = _resolve_secondary_label()
	if primary_text == "":
		return secondary_text
	if secondary_text == "":
		return primary_text
	return "%s\n%s" % [primary_text, secondary_text]


# Whether the HUD's top strip (AwarenessZone) is up: it then carries the selected target's name and
# threat word, and the bracket keeps only its distance.
func _strip_shows_target() -> bool:
	if not is_inside_tree():
		return false
	for zone in get_tree().get_nodes_in_group("hud_awareness_zone"):
		if not zone.suppressed:
			return true
	return false


func _resolve_primary_label() -> String:
	if _target_label != "":
		return _target_label
	if not is_instance_valid(target_ref):
		return ""
	if target_ref.get("display_name") != null and str(target_ref.get("display_name")) != "":
		return str(target_ref.get("display_name"))
	if target_ref.get("station_name") != null and str(target_ref.get("station_name")) != "":
		return str(target_ref.get("station_name"))
	if target_ref.get("agent_name") != null and str(target_ref.get("agent_name")) != "":
		return str(target_ref.get("agent_name"))
	if target_ref.get("name") != null and str(target_ref.get("name")) != "":
		return str(target_ref.get("name")).replace("_", " ")
	if target_ref.get("target_sector_id") != null and str(target_ref.get("target_sector_id")) != "":
		return str(target_ref.get("target_sector_id"))
	return ""


func _resolve_secondary_label() -> String:
	if _context_hint != "":
		return _context_hint
	return ""  # Essentials only: the rest is in the debug overlay


func _is_route_target(target_candidate) -> bool:
	return is_instance_valid(target_candidate) and target_candidate.get("target_kind") == "jump_route"


func _is_dockable_target(target_candidate) -> bool:
	return is_instance_valid(target_candidate) and target_candidate is Node and target_candidate.is_in_group("dockable_station")


func _is_jump_point_target(target_candidate) -> bool:
	return is_instance_valid(target_candidate) and target_candidate is Node and target_candidate.is_in_group("jump_point")


func _get_jump_route_color() -> Color:
	var sector_type = ""
	if is_instance_valid(target_ref):
		var dest_id = ""
		if target_ref.get("target_sector_id") != null:
			dest_id = str(target_ref.get("target_sector_id"))
		elif "target_sector_id" in target_ref:
			dest_id = str(target_ref.target_sector_id)
			
		if dest_id != "":
			sector_type = TemplateDatabase.get_sector_type(dest_id, "")
	return Constants.get_jump_type_color(sector_type)
