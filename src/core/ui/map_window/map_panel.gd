# MapPanel: reusable interactive sector/global map with filters, zoom, fit, projection,
# centre-on-ship, and tap-to-inspect info sidebar (used in FittingWindow's INFO tab).

extends HBoxContainer

const MapItems = preload("res://src/core/ui/map_window/map_items.gd")
const MapView = preload("res://src/core/ui/map_window/map_view.gd")
const MapWindow = preload("res://src/core/ui/map_window/map_window.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const Interactions = preload("res://src/core/systems/interactions.gd")

const SECTOR = "sector"
const GLOBAL = "global"
const FILTERS = MapWindow.FILTERS
const FILTER_HEIGHT = 48.0

var mode: String = SECTOR
var side_view: bool = false
var _shown: Dictionary = {SECTOR: {}, GLOBAL: {}}
var _fit_pending: bool = false

onready var _view: Control = $View
onready var _filters: VBoxContainer = $Side/Filters/List
onready var _info: Label = $Side/Info
onready var _projection: Button = $Side/ButtonProjection
onready var _centre: Button = $Side/ButtonCentre


func _ready() -> void:
	$Side/Zoom/ButtonZoomIn.connect("pressed", _view, "zoom", [MapView.ZOOM_STEP])
	$Side/Zoom/ButtonZoomOut.connect("pressed", _view, "zoom", [1.0 / MapView.ZOOM_STEP])
	$Side/Zoom/ButtonFit.connect("pressed", _view, "fit")
	_projection.connect("pressed", self, "toggle_projection")
	_centre.connect("pressed", self, "centre_on_ship")
	_view.connect("picked", self, "_on_picked")
	_view.connect("resized", self, "_on_view_resized")


func show_mode(which: String) -> void:
	mode = which
	_view.selected = {}
	refresh()
	_build_filters()
	_on_picked({})
	_fit_pending = true
	if _view.rect_size.x >= 1.0 and _view.rect_size.y >= 1.0:
		_fit_view()


func _fit_view() -> void:
	_fit_pending = false
	_view.fit()
	if mode == SECTOR:
		centre_on_ship()


func _on_view_resized() -> void:
	if _fit_pending and _view.rect_size.x >= 1.0 and _view.rect_size.y >= 1.0:
		_fit_view()


func refresh() -> void:
	_view.shown = _shown[mode]
	_view.labels = _shown[mode].get("labels", true)
	_view.units = mode == GLOBAL
	if mode == SECTOR:
		var hud = GlobalRefs.main_hud
		var projector = hud.get("_target_projector") if hud != null else null
		var targets: Array = projector.collect_world_projected_targets() if projector != null else []
		var layout: Dictionary = TemplateDatabase.sector_layouts.get(GameState.current_sector_id, {})
		var namer: Object = hud if hud != null and hud.has_method("_resolve_target_display_name") else null
		_view.set_items(MapItems.sector(GlobalRefs.current_zone, targets, GlobalRefs.player_agent_body, namer, float(layout.get("play_radius", INF)), side_view))
	else:
		var known: Dictionary = MapItems.global(TemplateDatabase.locations, GameState.current_sector_id)
		_view.set_items(known.sectors, known.routes)
	_projection.visible = mode == SECTOR
	_projection.text = Strings.t("map.button.view_side") if side_view else Strings.t("map.button.view_top")
	_projection.modulate = Constants.UI_SWITCH_ON_MODULATE if side_view else Constants.UI_SWITCH_OFF_MODULATE
	_centre.visible = mode == SECTOR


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
	if mode == SECTOR:
		centre_on_ship()


func centre_on_ship() -> void:
	for item in _view.items:
		if item.kind == "player":
			_view.centre_on(item.at)
			return


func toggle_filter(key: String) -> void:
	_shown[mode][key] = not _shown[mode].get(key, true)
	_view.shown = _shown[mode]
	_view.labels = _shown[mode].get("labels", true)
	_build_filters()
	_view.update()
	if not _view.selected.empty() and not _view.is_shown(_view.selected):
		_view.selected = {}
		_on_picked({})


func _build_filters() -> void:
	for child in _filters.get_children():
		_filters.remove_child(child)
		child.queue_free()
	for filter_key in FILTERS[mode]:
		var on: bool = _shown[mode].get(filter_key, true)
		var button := Button.new()
		button.name = "Filter_" + filter_key
		button.text = "%s: %s" % [Strings.t("map.filter." + filter_key), Strings.t("hud.on") if on else Strings.t("hud.off")]
		button.rect_min_size = Vector2(0, FILTER_HEIGHT)
		button.focus_mode = Control.FOCUS_NONE
		button.modulate = Constants.UI_SWITCH_ON_MODULATE if on else Constants.UI_SWITCH_OFF_MODULATE
		button.connect("pressed", self, "toggle_filter", [filter_key])
		_filters.add_child(button)


func _on_picked(item: Dictionary) -> void:
	_info.text = describe(item) if not item.empty() else (Strings.t("map.tap_thing") if mode == SECTOR else Strings.t("map.tap_sector"))


func describe(item: Dictionary) -> String:
	var lines: Array = []
	if item.kind == "sector":
		lines.append(item.label.to_upper() + ("  " + Strings.t("map.here") if item.here else ""))
		lines.append(Strings.t("map.route" if item.routes == 1 else "map.routes", [Strings.word(str(item.type).to_upper()), item.routes]))
		var here = TemplateDatabase.locations.get(GameState.current_sector_id)
		if here != null and not item.here:
			var dist: float = here.global_position.distance_to(item.at_3d) if item.has("at_3d") else Vector2(here.global_position.x, here.global_position.z).distance_to(item.at)
			lines.append(Strings.t("map.away", [MapView.units_text(dist)]))
		return PoolStringArray(lines).join("\n")
	var name: String = item.label if item.label != "" else item.get("field", "")
	lines.append(name.to_upper() if name != "" else MapWindow.kind_name(item.kind))
	var what: String = MapWindow.kind_name(item.kind)
	if item.kind == "ship" and is_instance_valid(item.ref):
		var player = GlobalRefs.player_agent_body
		what = Strings.t("map.side_ship", [Strings.word(TargetKinds.side_of(item.ref, player)).to_upper()])
		var fname: String = item.ref.get_faction_name() if item.ref.has_method("get_faction_name") else ""
		if fname != "":
			what = "%s · %s" % [fname.to_upper(), what]
		if Interactions.is_active(player, item.ref, "wing"):
			lines.append(Strings.t("map.partner.wing"))
		elif Interactions.is_active(player, item.ref, "hire"):
			lines.append(Strings.t("map.partner.hire"))
		elif Interactions.is_active(player, item.ref, "escort"):
			lines.append(Strings.t("map.partner.escort"))
		elif Interactions.is_active(player, item.ref, "caravan"):
			var ai = Interactions.ai_of(item.ref)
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
			lines.append(Strings.t("map.away", [MapView.distance_text(max(0.0, MapItems.distance_3d(other, item) - (item.radius if item.kind in ["star", "planet", "moon"] else 0.0)))]))
	return PoolStringArray(lines).join("\n")
