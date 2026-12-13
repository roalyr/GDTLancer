# MapWindow: the MAP button's window, two tabs. SECTOR: the current sector from above, what the
# HUD's brackets would show (MapItems.sector) and its geography. GLOBAL: the sectors and their
# routes (MapItems.global). The side bar's filters show or hide each kind of thing (kept while the
# game runs), its buttons zoom, fit and centre on the ship; a tap on the map picks a thing and the
# side bar describes it, TARGET makes a picked thing the HUD's target. Open, it pauses the game,
# as the other windows do; docking closes it.

extends Control

const TabLook = preload("res://src/core/ui/helpers/tab_look.gd")

const MapItems = preload("res://src/core/ui/map_window/map_items.gd")
const MapView = preload("res://src/core/ui/map_window/map_view.gd")
const RouteTargetProvider = preload("res://src/core/targeting/route_target_provider.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const TradeRoutesView = preload("res://src/core/ui/helpers/trade_routes_view.gd")

const SECTOR = "sector"
const GLOBAL = "global"
const RADIO = "radio"
const TRADES = "trades"
const FILTERS = {  # Per tab, the side bar's switches: filter keys (MapItems')
	SECTOR: ["stars", "planets", "moons", "belts", "rocks",
		"stations", "ships", "wrecks", "beacons", "pickups",
		"hazards", "area", "labels"],
	GLOBAL: ["routes", "labels"],
}
const TARGETABLE = ["ship", "platform", "station", "beacon", "distress", "wreck", "pickup", "rock", "star", "planet", "moon"]
const FILTER_HEIGHT = 48.0

var tab: String = SECTOR
var side_view: bool = false
var _was_paused: bool = false
var _shown: Dictionary = {SECTOR: {}, GLOBAL: {}}  # Filter key -> on, per tab
var _fit_pending: bool = false  # Fit the view once it has its size (laid out)

onready var _view: Control = $Panel/Overflow/Layout/Body/View
onready var _title: Label = $Panel/Overflow/Layout/Header/Title
onready var _filters: VBoxContainer = $Panel/Overflow/Layout/Body/Side/Filters/List
onready var _info: Label = $Panel/Overflow/Layout/Body/Side/Info
onready var _target: Button = $Panel/Overflow/Layout/Body/Side/ButtonTarget
onready var _projection: Button = $Panel/Overflow/Layout/Body/Side/ButtonProjection
onready var _centre: Button = $Panel/Overflow/Layout/Body/Side/ButtonCentre


var _travel: Button = null
var _radio_panel: VBoxContainer = null
var _radio_title: Label = null
var _radio_box: VBoxContainer = null
var _radio_empty: Label = null
var _radio_log_label: Label = null
var _trades_panel: TradeRoutesView = null
var _radio_source_override = null  # Optional Array or object with .radio_history for tests


func _ready() -> void:
	pause_mode = PAUSE_MODE_PROCESS
	var header = $Panel/Overflow/Layout/Header
	header.get_node("ButtonClose").connect("pressed", self, "close")
	header.get_node("TabSector").connect("pressed", self, "show_tab", [SECTOR])
	header.get_node("TabGlobal").connect("pressed", self, "show_tab", [GLOBAL])
	header.get_node("TabRadio").connect("pressed", self, "show_tab", [RADIO])
	header.get_node("TabTrades").connect("pressed", self, "show_tab", [TRADES])
	var side = $Panel/Overflow/Layout/Body/Side
	_travel = side.get_node("ButtonTravel")
	_travel.connect("pressed", self, "travel_picked")
	_build_extra_tabs()
	side.get_node("Zoom/ButtonZoomIn").connect("pressed", _view, "zoom", [MapView.ZOOM_STEP])
	side.get_node("Zoom/ButtonZoomOut").connect("pressed", _view, "zoom", [1.0 / MapView.ZOOM_STEP])
	side.get_node("Zoom/ButtonFit").connect("pressed", _view, "fit")
	_projection.connect("pressed", self, "toggle_projection")
	_centre.connect("pressed", self, "centre_on_ship")
	_target.connect("pressed", self, "target_picked")
	_view.connect("picked", self, "_on_picked")
	_view.connect("resized", self, "_on_view_resized")
	EventBus.connect("player_docked", self, "_on_player_docked")


func open() -> void:
	if not visible:
		_was_paused = get_tree().paused
		get_tree().paused = true
		visible = true
	show_tab(tab)


func close() -> void:
	if not visible:
		return
	visible = false
	get_tree().paused = _was_paused


func toggle() -> void:
	if visible:
		close()
	else:
		open()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_tree().set_input_as_handled()


func _on_player_docked(_location_id) -> void:
	close()


# Shows `which` tab: its things read afresh, its filters, the view fitted to them (the sector
# map: centred on the ship).
func show_tab(which: String) -> void:
	tab = which
	var header = $Panel/Overflow/Layout/Header
	TabLook.show(header.get_node("TabSector"), Strings.t("map.tab.sector"), tab == SECTOR)
	TabLook.show(header.get_node("TabGlobal"), Strings.t("map.tab.global"), tab == GLOBAL)
	TabLook.show(header.get_node("TabRadio"), Strings.t("map.tab.radio"), tab == RADIO)
	TabLook.show(header.get_node("TabTrades"), Strings.t("map.tab.trades"), tab == TRADES)
	var is_map: bool = tab == SECTOR or tab == GLOBAL
	_view.visible = is_map
	$Panel/Overflow/Layout/Body/Side.visible = is_map
	$Panel/Overflow/Layout/Note.visible = is_map
	if is_instance_valid(_radio_panel):
		_radio_panel.visible = tab == RADIO
	if is_instance_valid(_trades_panel):
		_trades_panel.visible = tab == TRADES
	if tab == RADIO:
		_refresh_radio()
		return
	if tab == TRADES:
		_trades_panel.refresh()
		return
	_view.selected = {}
	refresh()
	_build_filters()
	_on_picked({})
	_fit_pending = true
	if _view.rect_size.x >= 1.0 and _view.rect_size.y >= 1.0:
		_fit_view()


# The view fitted to this tab's things; the sector map centred on the ship.
func _fit_view() -> void:
	_fit_pending = false
	_view.fit()
	if tab == SECTOR:
		centre_on_ship()


func _on_view_resized() -> void:
	if _fit_pending and _view.rect_size.x >= 1.0 and _view.rect_size.y >= 1.0:
		_fit_view()


func refresh() -> void:
	_view.shown = _shown[tab]
	_view.labels = _shown[tab].get("labels", true)
	_view.units = tab == GLOBAL
	if tab == SECTOR:
		var hud: Node = get_parent()
		var projector = hud.get("_target_projector") if hud != null else null
		var targets: Array = projector.collect_world_projected_targets() if projector != null else []
		var layout: Dictionary = TemplateDatabase.sector_layouts.get(GameState.current_sector_id, {})
		var namer: Object = hud if hud != null and hud.has_method("_resolve_target_display_name") else null
		_view.set_items(MapItems.sector(GlobalRefs.current_zone, targets, GlobalRefs.player_agent_body, namer, float(layout.get("play_radius", INF)), side_view))
		var location = TemplateDatabase.locations.get(GameState.current_sector_id)
		_title.text = Strings.t("map.title", [str(location.location_name).to_upper() if location != null else GameState.current_sector_id.to_upper()])
	else:
		var known: Dictionary = MapItems.global(TemplateDatabase.locations, GameState.current_sector_id)
		_view.set_items(known.sectors, known.routes)
		_title.text = Strings.t("map.title_sectors", [known.sectors.size()])
	_projection.visible = tab == SECTOR
	_projection.text = Strings.t("map.button.view_side") if side_view else Strings.t("map.button.view_top")
	_projection.modulate = Constants.UI_SWITCH_ON_MODULATE if side_view else Constants.UI_SWITCH_OFF_MODULATE
	_centre.visible = tab == SECTOR


func toggle_projection() -> void:
	side_view = not side_view
	var prev_ref = _view.selected.get("ref") if not _view.selected.empty() else null
	refresh()
	if prev_ref != null:
		var reselected: Dictionary = {}
		for item in _view.items:
			if item.get("ref") == prev_ref:
				reselected = item
				break
		_view.selected = reselected
		_on_picked(reselected)
	if tab == SECTOR:
		centre_on_ship()


func centre_on_ship() -> void:
	for item in _view.items:
		if item.kind == "player":
			_view.centre_on(item.at)
			return


# Flips one filter of this tab.
func toggle_filter(key: String) -> void:
	_shown[tab][key] = not _shown[tab].get(key, true)
	_view.shown = _shown[tab]
	_view.labels = _shown[tab].get("labels", true)
	_build_filters()
	_view.update()
	if not _view.selected.empty() and not _view.is_shown(_view.selected):
		_view.selected = {}
		_on_picked({})


func _build_filters() -> void:
	for child in _filters.get_children():
		_filters.remove_child(child)
		child.queue_free()
	for filter_key in FILTERS[tab]:
		var on: bool = _shown[tab].get(filter_key, true)
		var button := Button.new()
		button.name = "Filter_" + filter_key
		button.text = "%s: %s" % [Strings.t("map.filter." + filter_key), Strings.t("hud.on") if on else Strings.t("hud.off")]
		button.rect_min_size = Vector2(0, FILTER_HEIGHT)
		button.focus_mode = Control.FOCUS_NONE
		button.modulate = Constants.UI_SWITCH_ON_MODULATE if on else Constants.UI_SWITCH_OFF_MODULATE
		button.connect("pressed", self, "toggle_filter", [filter_key])
		_filters.add_child(button)


# Makes the picked thing the HUD's target (as tapping its bracket does).
func target_picked() -> void:
	var item: Dictionary = _view.selected
	if item.empty() or not is_instance_valid(item.get("ref")) or not item.kind in TARGETABLE:
		return
	EventBus.emit_signal("player_target_selection_requested", item.ref)
	_info.text = describe(item) + "\n" + Strings.t("map.target_set")


func _on_picked(item: Dictionary) -> void:
	_info.text = describe(item) if not item.empty() else (Strings.t("map.tap_thing") if tab == SECTOR else Strings.t("map.tap_sector"))
	_target.visible = tab == SECTOR and not item.empty() and item.kind in TARGETABLE and is_instance_valid(item.get("ref"))
	if is_instance_valid(_travel):
		_travel.visible = tab == GLOBAL and GameState.player_docked_at == "" and not item.empty() and _is_adjacent_sector(str(item.get("ref", "")))


func _is_adjacent_sector(sector_id: String) -> bool:
	if sector_id == "" or sector_id == GameState.current_sector_id:
		return false
	return sector_id in TemplateDatabase.get_sector_connections(GameState.current_sector_id)


func travel_picked() -> void:
	if tab != GLOBAL or GameState.player_docked_at != "" or _view.selected.empty():
		return
	var sector_id: String = str(_view.selected.get("ref", ""))
	if not _is_adjacent_sector(sector_id):
		return
	var targets: Array = RouteTargetProvider.new().build_targets_for_sector(GameState.current_sector_id)
	var found: bool = false
	for rt in targets:
		if rt.target_sector_id == sector_id:
			EventBus.emit_signal("player_target_selection_requested", rt)
			found = true
			break
	if not found:
		return
	close()
	EventBus.emit_signal("player_dock_pressed")


func _build_extra_tabs() -> void:
	var body = $Panel/Overflow/Layout/Body
	_radio_panel = VBoxContainer.new()
	_radio_panel.name = "RadioPanel"
	_radio_panel.visible = false
	_radio_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_radio_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_radio_panel.add_constant_override("separation", 10)
	body.add_child(_radio_panel)

	_radio_title = Label.new()
	_radio_title.text = Strings.t("map.radio.title")
	_radio_panel.add_child(_radio_title)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_radio_panel.add_child(scroll)

	_radio_box = VBoxContainer.new()
	_radio_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_radio_box.add_constant_override("separation", 6)
	scroll.add_child(_radio_box)

	_radio_empty = Label.new()
	_radio_empty.text = Strings.t("map.radio.empty")
	_radio_empty.visible = false
	_radio_box.add_child(_radio_empty)

	_radio_log_label = Label.new()
	_radio_log_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_radio_log_label.autowrap = true
	_radio_log_label.visible = false
	_radio_box.add_child(_radio_log_label)

	_trades_panel = TradeRoutesView.new()
	_trades_panel.name = "TradesPanel"
	_trades_panel.visible = false
	body.add_child(_trades_panel)


func _refresh_radio() -> void:
	if not is_instance_valid(_radio_log_label):
		return
	if is_instance_valid(_radio_title):
		_radio_title.text = Strings.t("map.radio.title")
	_radio_empty.text = Strings.t("map.radio.empty")
	var lines: Array = _get_radio_history()
	_radio_empty.visible = lines.empty()
	_radio_log_label.visible = not lines.empty()
	if lines.empty():
		_radio_log_label.text = ""
		return
	var reversed := PoolStringArray()
	for i in range(lines.size() - 1, -1, -1):
		reversed.append(str(lines[i]))
	_radio_log_label.text = reversed.join("\n")


func _get_radio_history() -> Array:
	if _radio_source_override is Array:
		return _radio_source_override
	if is_instance_valid(GlobalRefs.main_hud) and "radio_history" in GlobalRefs.main_hud:
		return GlobalRefs.main_hud.radio_history
	return []


# The side bar's lines on a picked item: its name, what it is, how far.
func describe(item: Dictionary) -> String:
	var lines: Array = []
	if item.kind == "sector":
		lines.append(item.label.to_upper() + ("  " + Strings.t("map.here") if item.here else ""))
		lines.append(Strings.t("map.route" if item.routes == 1 else "map.routes", [Strings.word(str(item.type).to_upper()), item.routes]))
		var here = TemplateDatabase.locations.get(GameState.current_sector_id)
		if here != null and not item.here:
			var from: Vector2 = Vector2(here.global_position.x, here.global_position.z)
			lines.append(Strings.t("map.away", [MapView.units_text(from.distance_to(item.at))]))
		return PoolStringArray(lines).join("\n")
	var name: String = item.label if item.label != "" else item.get("field", "")
	lines.append(name.to_upper() if name != "" else kind_name(item.kind))
	var what: String = kind_name(item.kind)
	if item.kind == "ship" and is_instance_valid(item.ref):
		var player = GlobalRefs.player_agent_body
		what = Strings.t("map.side_ship", [Strings.word(TargetKinds.side_of(item.ref, player)).to_upper()])
		var fname: String = item.ref.get_faction_name() if item.ref.has_method("get_faction_name") else ""
		if fname != "":
			what = "%s · %s" % [fname.to_upper(), what]
		var interactions = preload("res://src/core/systems/interactions.gd")
		if interactions.is_active(player, item.ref, "wing"):
			lines.append(Strings.t("map.partner.wing"))
		elif interactions.is_active(player, item.ref, "hire"):
			lines.append(Strings.t("map.partner.hire"))
		elif interactions.is_active(player, item.ref, "escort"):
			lines.append(Strings.t("map.partner.escort"))
		elif interactions.is_active(player, item.ref, "caravan"):
			var ai = interactions.ai_of(item.ref)
			var dest = ai.bound_for() if ai != null and ai.has_method("bound_for") else null
			var dname: String = str(dest.get("station_name")) if is_instance_valid(dest) and dest.get("station_name") != null else ""
			lines.append(Strings.t("map.partner.caravan_to", [dname]) if dname != "" else Strings.t("map.partner.caravan"))
	elif item.kind == "beacon" and is_instance_valid(item.ref) and str(item.ref.get("kind")) == "patrol":
		var b_faction: String = str(item.ref.get("faction"))
		var b_fname: String = TemplateDatabase.factions.get(b_faction, {}).get("name", b_faction)
		if b_fname != "":
			what = "%s · %s" % [b_fname.to_upper(), Strings.t("map.patrol_picket")]
	elif item.kind == "belt":
		what = Strings.t("map.rock_field") if item.has("field") else Strings.t("map.belt_rocks", [item.get("rocks", 0)])
	if item.radius > 0.0:
		what += ", " + Strings.t("map.across", [MapView.distance_text(item.radius * 2.0)])
	lines.append(what)
	for other in _view.items:
		if other.kind == "player":
			lines.append(Strings.t("map.away", [MapView.distance_text(max(0.0, other.at.distance_to(item.at) - (item.radius if item.kind in ["star", "planet", "moon"] else 0.0)))]))
	return PoolStringArray(lines).join("\n")


static func kind_name(kind: String) -> String:
	return Strings.t("map.kind." + kind) if Strings.has("map.kind." + kind) else kind.to_upper()
