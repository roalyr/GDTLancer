# DebugTools: unified modal debug window (pauses the game when open).
# Tabs:
# - INFO (default): scrollable telemetry for Ship, Tools, Target, World, Render, Frame, and Radio,
#   plus quick actions (TO TARGET, REFRESH).
# - JUMP: jump to any sector immediately.
# - GO TO: current sector places, typed X/Y/Z coordinates in km, and TO TARGET.
# - REFIT: swap hull or any tool/module slot without docking.
# - MAP: embedded 3D DebugMap with compact camera controls.
# - DEV: testing cheat switches.
# - EVOLUTION: desktop evolution runner.

extends "res://src/core/ui/helpers/modal_window.gd"

const Interp = preload("res://src/core/utils/interp.gd")
const TabLook = preload("res://src/core/ui/helpers/tab_look.gd")
const PartCatalog = preload("res://src/core/systems/part_catalog.gd")
const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const Fitting = preload("res://src/core/systems/fitting.gd")
const EvolutionRunner = preload("res://src/core/evolution/evolution_runner.gd")
const MainTheme = preload("res://assets/themes/main_theme.tres")
const DebugMapScene = preload("res://scenes/ui/menus/debug_map.tscn")

const BUTTON_HEIGHT = 64
const STANDOFF_MIN = 1500.0
const TARGET_STANDOFF = 300.0
const CHEATS = [
	["no_damage", "NO DAMAGE"],
	["infinite_ammo", "INFINITE AMMO"],
	["infinite_energy", "INFINITE ENERGY"],
	["invisible", "INVISIBILITY"],
	["max_scanner", "MAXIMUM SCANNER STRENGTH"],
	["speed_x5", "MAXIMUM SPEED X5"],
]
const TOP_TABS = [
	["info", "INFO"],
	["jump", "JUMP"],
	["go_to", "GO TO"],
	["refit", "REFIT"],
	["map", "MAP"],
	["dev", "DEV"],
	["evolution", "EVOLUTION"],
]
const REFIT_TABS = [["hull", "HULL"], ["equipment", "EQUIPMENT"]]
const PLACE_GROUPS = [["dockable_station", "STATION"], ["beacon", "BEACON"], ["jump_point", "JUMP POINT"], ["celestial", "BODY"], ["megastructure", "MEGASTRUCTURE"]]

var _title: Label = null
var _top_tabs: HBoxContainer = null
var _status: Label = null
var _list: VBoxContainer = null
var _scroll: ScrollContainer = null
var _coords: HBoxContainer = null
var _tabs: HBoxContainer = null  # REFIT sub-tabs
var _info_actions: HBoxContainer = null
var _to_target_btn: Button = null
var _debug_map: Control = null

var active_tab: String = "info"
var refit_tab: String = "equipment"
var _coord_edits: Array = []
var _target: WeakRef = weakref(null)
var _evolution_pid: int = -1
var _evolution_label: Label = null
var _evolution_stop_at: float = -1.0
var _evolution_timer: Timer = null


func _ready() -> void:
	pauses_game = true
	close_on_dock = true
	theme = MainTheme
	visible = false
	anchor_right = 1.0
	anchor_bottom = 1.0

	var shade := Panel.new()
	shade.name = "Shade"
	shade.anchor_right = 1.0
	shade.anchor_bottom = 1.0
	shade.theme_type_variation = "Shade"
	add_child(shade)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.anchor_right = 1.0
	panel.anchor_bottom = 1.0
	panel.margin_left = 20
	panel.margin_top = 20
	panel.margin_right = -20
	panel.margin_bottom = -20
	add_child(panel)

	var overflow := ScrollContainer.new()
	overflow.name = "Overflow"
	overflow.theme_type_variation = "OverflowScroll"
	overflow.scroll_horizontal_enabled = false
	panel.add_child(overflow)

	var layout := VBoxContainer.new()
	layout.name = "Layout"
	layout.size_flags_horizontal = SIZE_EXPAND_FILL
	layout.size_flags_vertical = SIZE_EXPAND_FILL
	layout.add_constant_override("separation", 16)
	overflow.add_child(layout)

	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_constant_override("separation", 16)
	layout.add_child(header)

	_title = Label.new()
	_title.name = "Title"
	_title.theme_type_variation = "TitleLabel"
	_title.size_flags_horizontal = SIZE_EXPAND_FILL
	_title.valign = Label.VALIGN_CENTER
	_title.text = "DEBUG"
	header.add_child(_title)

	var close_btn: Button = _button("CLOSE", self, "close", [], 160)
	close_btn.name = "ButtonClose"
	close_btn.theme_type_variation = "CloseButton"
	header.add_child(close_btn)

	_top_tabs = HBoxContainer.new()
	_top_tabs.name = "Tabs"
	_top_tabs.add_constant_override("separation", 6)
	layout.add_child(_top_tabs)
	for tab in TOP_TABS:
		var tbtn: Button = _button(tab[1], self, "show_tab", [tab[0]])
		tbtn.name = "Tab_" + tab[0]
		tbtn.theme_type_variation = "TabButton"
		tbtn.size_flags_horizontal = SIZE_EXPAND_FILL
		_top_tabs.add_child(tbtn)

	_tabs = HBoxContainer.new()
	_tabs.name = "RefitTabs"
	_tabs.add_constant_override("separation", 8)
	layout.add_child(_tabs)
	for tab in REFIT_TABS:
		var button: Button = _button(tab[1], self, "show_refit_tab", [tab[0]])
		button.name = "Tab_" + tab[0]
		button.theme_type_variation = "TabButton"
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		_tabs.add_child(button)

	_info_actions = HBoxContainer.new()
	_info_actions.name = "InfoActions"
	_info_actions.add_constant_override("separation", 8)
	layout.add_child(_info_actions)
	_to_target_btn = _button("TO TARGET", self, "go_to_target", [], 200)
	_info_actions.add_child(_to_target_btn)
	_info_actions.add_child(_button("REFRESH", self, "open_info", [], 180))

	_status = Label.new()
	_status.name = "Status"
	_status.theme_type_variation = "NoteLabel"
	_status.autowrap = true
	layout.add_child(_status)

	_coords = HBoxContainer.new()
	_coords.name = "Coords"
	_coords.add_constant_override("separation", 8)
	layout.add_child(_coords)
	for axis in ["X", "Y", "Z"]:
		var label := Label.new()
		label.text = axis + " KM"
		label.valign = Label.VALIGN_CENTER
		_coords.add_child(label)
		var edit := LineEdit.new()
		edit.rect_min_size = Vector2(160, BUTTON_HEIGHT)
		edit.text = "0"
		_coords.add_child(edit)
		_coord_edits.append(edit)
	_coords.add_child(_button("HERE", self, "_fill_coords_here", [], 140))
	_coords.add_child(_button("GO", self, "_go_to_typed", [], 140))
	_coords.add_child(_button("TO TARGET", self, "go_to_target", [], 180))

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.scroll_horizontal_enabled = false
	layout.add_child(_scroll)

	_list = VBoxContainer.new()
	_list.name = "List"
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	_list.add_constant_override("separation", 6)
	_scroll.add_child(_list)

	_debug_map = DebugMapScene.instance()
	_debug_map.name = "DebugMap"
	_debug_map.visible = false
	layout.add_child(_debug_map)

	EventBus.connect("player_target_selected", self, "_on_target_selected")
	EventBus.connect("player_target_deselected", self, "_on_target_selected", [null])
	._ready()


func _on_open() -> void:
	show_tab(active_tab)


func close() -> void:
	if _evolution_pid > 0:
		_status.text = "EVOLUTION IS RUNNING: STOP IT FIRST"
		return
	if is_instance_valid(_debug_map) and _debug_map.visible:
		_debug_map.close()
	.close()


func show_tab(which: String) -> void:
	active_tab = which
	match which:
		"info":
			open_info()
		"jump":
			open_jump()
		"go_to":
			open_go_to()
		"refit":
			open_refit()
		"map":
			open_map()
		"dev":
			open_dev()
		"evolution":
			open_evolution()


func _button(text: String, target: Object, method: String, binds: Array = [], width: int = 0) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = FOCUS_NONE
	button.rect_min_size = Vector2(width, BUTTON_HEIGHT)
	button.clip_text = true
	button.connect("pressed", target, method, binds)
	return button


func _clear_list() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()


func _show(tab_id: String, title: String, with_coords: bool, with_refit_tabs: bool = false, with_info_actions: bool = false, with_map: bool = false) -> void:
	active_tab = tab_id
	_title.text = "DEBUG - " + title
	_status.text = ""
	_coords.visible = with_coords
	_tabs.visible = with_refit_tabs
	_info_actions.visible = with_info_actions
	_scroll.visible = not with_map
	if is_instance_valid(_debug_map):
		if with_map:
			_debug_map.open()
		elif _debug_map.visible:
			_debug_map.close()
	for tab in TOP_TABS:
		TabLook.show(_top_tabs.get_node("Tab_" + tab[0]), tab[1], tab[0] == active_tab)
	for tab in REFIT_TABS:
		TabLook.show(_tabs.get_node("Tab_" + tab[0]), tab[1], tab[0] == refit_tab)
	_clear_list()
	if not visible:
		if pauses_game:
			_was_paused = get_tree().paused
			get_tree().paused = true
		visible = true


# --- INFO ---

func open_info() -> void:
	_show("info", "INFO", false, false, true, false)
	var target = _target.get_ref()
	var ship = GlobalRefs.player_agent_body
	if is_instance_valid(_to_target_btn):
		_to_target_btn.disabled = not (target is Spatial and is_instance_valid(target) and target.is_inside_tree()) or target == ship
	var hud = GlobalRefs.main_hud
	var has_player: bool = is_instance_valid(ship) and ship.get("hull_max") != null
	var blocks: Array = []
	if is_instance_valid(hud):
		blocks.append(["Ship", hud.describe_ship_stats(ship) if has_player else "SHIP\nno ship"])
		blocks.append(["Tools", hud.describe_tool_stats(ship) if has_player else "TOOLS\nno ship"])
		blocks.append(["Target", hud.describe_target_stats(ship) if has_player else "TARGET\nno ship"])
		blocks.append(["World", hud.describe_world_stats(ship) if has_player else "WORLD\nno ship"])
		blocks.append(["Render", hud.describe_render_stats()])
		blocks.append(["Frame", hud.describe_frame_stats()])
		blocks.append(["Radio", PoolStringArray(["RADIO"] + hud.radio_lines).join("\n")])
	else:
		blocks.append(["Ship", "SHIP\nno hud"])
	for i in range(blocks.size()):
		var card := PanelContainer.new()
		card.name = "Block_" + blocks[i][0]
		stripe_row(card, i)
		var lbl := Label.new()
		lbl.name = "Text"
		lbl.theme_type_variation = "DebugLabel"
		lbl.autowrap = true
		lbl.size_flags_horizontal = SIZE_EXPAND_FILL
		lbl.text = blocks[i][1]
		lbl.add_color_override("font_color_shadow", Color(0, 0, 0, 0))
		card.add_child(lbl)
		_list.add_child(card)


# --- MAP ---

func open_map() -> void:
	_show("map", "MAP", false, false, false, true)


# --- DEV OPTIONS ---

func open_dev() -> void:
	_show("dev", "DEV OPTIONS", false)
	_status.text = "FOR TESTING. NPCS STILL JUDGE YOUR SHIP BY WHAT IT IS."
	for cheat in CHEATS:
		var on: bool = GameState.cheat(cheat[0])
		var button: Button = _button("%s: %s" % [cheat[1], "ON" if on else "OFF"], self, "toggle_cheat", [cheat[0]])
		button.modulate = Constants.UI_SWITCH_ON_MODULATE if on else Constants.UI_SWITCH_OFF_MODULATE
		_list.add_child(button)
	_list.add_child(_button("RESUPPLY AMMO", self, "resupply_ammo", []))


func toggle_cheat(name: String) -> void:
	if GameState.cheat(name):
		GameState.dev_cheats.erase(name)
	else:
		GameState.dev_cheats[name] = true
	open_dev()


func resupply_ammo() -> void:
	var player = GlobalRefs.player_agent_body
	if not is_instance_valid(player) or not player.has_method("restock_charges"):
		_status.text = "NO PLAYER SHIP"
		return
	var res: Dictionary = player.restock_charges(true, true)
	var total: int = int(res.get("rounds", 0)) + int(res.get("decoys", 0)) + int(res.get("lances", 0)) + int(res.get("repair_kits", 0))
	_status.text = "RESUPPLIED ALL AMMO & CHARGES" if total > 0 else "ALREADY FULL"


# --- JUMP ---

func open_jump() -> void:
	_show("jump", "JUMP", false)
	var ids: Array = []
	for id in TemplateDatabase.locations:
		if TemplateDatabase.locations[id].get("connections") != null:
			ids.append(id)
	ids.sort()
	for id in ids:
		var location = TemplateDatabase.locations[id]
		var name: String = str(location.get("location_name")) if location.get("location_name") != null else id
		var here: String = "  (HERE)" if id == GameState.current_sector_id else ""
		_list.add_child(_button((name + here).to_upper(), self, "jump_to", [id]))


func jump_to(sector_id: String) -> void:
	if sector_id == GameState.current_sector_id or not is_instance_valid(GlobalRefs.world_manager):
		return
	close()
	if GameState.player_docked_at != "":
		EventBus.emit_signal("player_undocked")
		yield(get_tree(), "idle_frame")
	if is_instance_valid(GlobalRefs.world_manager):
		GlobalRefs.world_manager._travel_to_sector_immediate(sector_id)


# --- GO TO ---

func open_go_to() -> void:
	_show("go_to", "GO TO", true)
	_fill_coords_here()
	for place in places():
		_list.add_child(_button("%s  %s  (%.0f KM)" % [place.kind, place.name.to_upper(), place.distance / 1000.0], self, "go_to_place", [place.node]))


func places() -> Array:
	var found: Array = []
	var from: Vector3 = _ship_position()
	for group in PLACE_GROUPS:
		for node in get_tree().get_nodes_in_group(group[0]):
			if not (node is Spatial) or not is_instance_valid(node) or not node.is_inside_tree():
				continue
			var name = node.get("station_name")
			if name == null or str(name) == "":
				name = node.get("display_name") if node.get("display_name") != null else node.name
			found.append({"node": node, "name": str(name), "kind": group[1], "distance": from.distance_to(node.global_transform.origin)})
	found.sort_custom(self, "_nearer")
	return found


func _nearer(a: Dictionary, b: Dictionary) -> bool:
	return a.distance < b.distance


func go_to_place(node: Spatial, standoff: float = STANDOFF_MIN, velocity: Vector3 = Vector3.ZERO) -> void:
	if not is_instance_valid(node):
		return
	var target: Vector3 = node.global_transform.origin
	var away: Vector3 = (_ship_position() - target).normalized()
	if away.length_squared() < 0.5:
		away = Vector3.BACK
	put_ship_at(target + away * (_size_of(node) + standoff), velocity)


# --- TO TARGET ---

func _on_target_selected(target) -> void:
	_target = weakref(target)


func go_to_target() -> bool:
	var target = _target.get_ref()
	var ship = GlobalRefs.player_agent_body
	if not (target is Spatial and is_instance_valid(target) and target.is_inside_tree()) or target == ship:
		return false
	var velocity = target.get("linear_velocity")
	go_to_place(target, TARGET_STANDOFF, velocity if velocity is Vector3 else Vector3.ZERO)
	return true


func _go_to_typed() -> void:
	var values: Array = []
	for edit in _coord_edits:
		if not edit.text.strip_edges().is_valid_float():
			_status.text = "Coordinates are numbers, in km"
			return
		values.append(float(edit.text) * 1000.0)
	put_ship_at(Vector3(values[0], values[1], values[2]))


func _fill_coords_here() -> void:
	var at: Vector3 = _ship_position()
	for index in range(3):
		_coord_edits[index].text = "%.1f" % (at[index] / 1000.0)


func put_ship_at(position: Vector3, velocity: Vector3 = Vector3.ZERO) -> void:
	var ship = GlobalRefs.player_agent_body
	if not is_instance_valid(ship):
		return
	close()
	if GameState.player_docked_at != "":
		EventBus.emit_signal("player_undocked")
		yield(get_tree(), "idle_frame")
	if not is_instance_valid(ship):
		return
	ship.global_transform.origin = position
	Interp.placed(ship)
	ship.linear_velocity = velocity
	ship.angular_velocity = Vector3.ZERO
	if velocity == Vector3.ZERO and ship.has_method("command_stop"):
		ship.command_stop()


func _ship_position() -> Vector3:
	var ship = GlobalRefs.player_agent_body
	return ship.global_transform.origin if is_instance_valid(ship) else Vector3.ZERO


static func _size_of(node: Spatial) -> float:
	for property in ["obstacle_radius", "radius"]:
		var value = node.get(property)
		if value != null and float(value) > 0.0:
			return float(value)
	var bounds := AABB()
	var found := false
	var stack: Array = [node]
	while not stack.empty():
		var item = stack.pop_back()
		stack += item.get_children()
		if item is MeshInstance and item.mesh != null:
			var box: AABB = item.global_transform.xform(item.get_aabb())
			bounds = box if not found else bounds.merge(box)
			found = true
	if not found:
		return 0.0
	return max(bounds.size.x, max(bounds.size.y, bounds.size.z)) * 0.5


# --- REFIT ---

func open_refit() -> void:
	_show("refit", "REFIT", false, true)
	var ship = GlobalRefs.player_agent_body
	if not is_instance_valid(ship):
		_status.text = "No ship"
		return
	if refit_tab == "hull":
		_list_hulls()
		return
	var sizes: Array = ShipFit.tool_slot_sizes(ship.ship_template)
	for index in range(ship.fit.tools.size()):
		var size: String = sizes[index] if index < sizes.size() else "?"
		_list.add_child(_button("TOOL %d (%s): %s" % [index + 1, size.to_upper(), _part_label(ship.fit.tools[index])], self, "_pick_part", ["tools", index]))
	for index in range(ship.fit.modules.size()):
		_list.add_child(_button("MODULE %d: %s" % [index + 1, _part_label(ship.fit.modules[index])], self, "_pick_part", ["modules", index]))


func show_refit_tab(which: String) -> void:
	refit_tab = which
	open_refit()


func _list_hulls() -> void:
	for ship_id in hulls():
		var hull = TemplateDatabase.get_template(ship_id)
		var flying: String = "  (FLYING)" if ship_id == GameState.player_ship_template_id else ""
		_list.add_child(_button("%s%s" % [_hull_label(hull, ship_id), flying], self, "swap_hull", [ship_id]))


static func hulls() -> Array:
	var ids: Array = Fitting.ship_catalog()
	var stock: Array = TemplateDatabase.assets_ships.keys()
	stock.sort()
	for ship_id in stock:
		if TemplateDatabase.assets_ships[ship_id] is ShipTemplate and not ship_id in ids:
			ids.append(ship_id)
	return ids


static func _hull_label(hull, ship_id: String) -> String:
	var name = hull.get("ship_model_name") if hull != null else null
	return (str(name) if name != null and str(name) != "" else ship_id).to_upper()


func swap_hull(ship_id: String) -> void:
	var ship = GlobalRefs.player_agent_body
	var spawner = GlobalRefs.agent_spawner
	var hull = TemplateDatabase.get_template(ship_id)
	if not is_instance_valid(ship) or not hull is ShipTemplate or not (is_instance_valid(spawner) and spawner.has_method("replace_player")):
		_status.text = "CANNOT CHANGE THE HULL HERE"
		return
	if ship_id == GameState.player_ship_template_id:
		_status.text = "ALREADY FLYING IT"
		return
	var docked: bool = GameState.player_docked_at != ""
	var at: Transform = ship.global_transform
	var velocity: Vector3 = ship.linear_velocity
	GameState.player_ship_template_id = ship_id
	GameState.player_fit = ShipFit.normalized(hull, ship.fit)
	GameState.player_hull = -1.0
	GameState.player_hull_scars = []
	spawner.replace_player()
	var new_ship = GlobalRefs.player_agent_body
	if not docked and is_instance_valid(new_ship):
		new_ship.global_transform = Transform(at.basis.orthonormalized(), at.origin)
		Interp.placed(new_ship)
		new_ship.linear_velocity = velocity
	open_refit()
	_status.text = "NOW FLYING %s" % _hull_label(hull, ship_id)


func _pick_part(kind: String, slot: int) -> void:
	var ship = GlobalRefs.player_agent_body
	if not is_instance_valid(ship):
		return
	_show("refit", "REFIT: %s %d" % ["TOOL" if kind == "tools" else "MODULE", slot + 1], false)
	_list.add_child(_button("< BACK", self, "open_refit"))
	_list.add_child(_button("EMPTY", self, "refit", [kind, slot, ""]))
	for part_id in parts_for(ship, kind, slot):
		_list.add_child(_button(_part_label(part_id), self, "refit", [kind, slot, part_id]))


static func parts_for(ship: Node, kind: String, slot: int) -> Array:
	var ids: Array = []
	if kind == "tools":
		var sizes: Array = ShipFit.tool_slot_sizes(ship.ship_template)
		for tool_id in PartCatalog.tool_ids():
			var tool_template = TemplateDatabase.get_template(tool_id)
			if tool_template != null and slot < sizes.size() and ShipFit.tool_fits_slot(tool_template, sizes[slot]):
				ids.append(tool_id)
	else:
		for module_id in PartCatalog.module_ids():
			if TemplateDatabase.get_template(module_id) != null:
				ids.append(module_id)
	ids.sort()
	return ids


func refit(kind: String, slot: int, part_id: String) -> void:
	var ship = GlobalRefs.player_agent_body
	if not is_instance_valid(ship):
		return
	var fit: Dictionary = ship.fit.duplicate(true)
	fit[kind][slot] = part_id
	ship.apply_fit(fit)
	open_refit()
	_status.text = "Fitted %s" % _part_label(part_id)


static func _part_label(part_id: String) -> String:
	return "-" if part_id == "" else Fitting.part_name(part_id).to_upper()


# --- EVOLUTION ---

func open_evolution() -> void:
	_show("evolution", "EVOLUTION", false)
	if _evolution_pid > 0:
		_show_evolution()
		return
	if not EvolutionRunner.available():
		_status.text = "EVOLUTION RUNS FROM THE PROJECT ON A DESKTOP ONLY"
		return
	_status.text = "PAUSES THE GAME AND RUNS EVOLUTION IN ITS OWN PROCESS. IT READS AND WRITES ONLY ITS OWN DATA, NEVER THIS GAME OR ITS SAVES."
	_list.add_child(_button("START EVOLUTION", self, "start_evolution"))


func start_evolution() -> void:
	_evolution_pid = EvolutionRunner.start()
	if _evolution_pid <= 0:
		_evolution_pid = -1
		_status.text = "EVOLUTION DID NOT START"
		return
	_evolution_stop_at = -1.0
	get_tree().paused = true
	_show_evolution()


func _show_evolution() -> void:
	_clear_list()
	_status.text = "EVOLUTION RUNNING (PROCESS %d). THE GAME IS PAUSED." % _evolution_pid
	_evolution_label = Label.new()
	_evolution_label.autowrap = true
	_list.add_child(_evolution_label)
	_list.add_child(_button("STOP EVOLUTION", self, "stop_evolution"))
	if _evolution_timer == null:
		_evolution_timer = Timer.new()
		_evolution_timer.wait_time = 1.0
		_evolution_timer.pause_mode = PAUSE_MODE_PROCESS
		_evolution_timer.connect("timeout", self, "_on_evolution_tick")
		add_child(_evolution_timer)
	_evolution_timer.start()
	_on_evolution_tick()


func stop_evolution() -> void:
	if _evolution_pid <= 0 or _evolution_stop_at >= 0.0:
		return
	EvolutionRunner.request_stop()
	_evolution_stop_at = OS.get_ticks_msec() / 1000.0
	_status.text = "STOPPING: EVOLUTION SAVES, THEN ENDS"


func _on_evolution_tick() -> void:
	var status: Dictionary = EvolutionRunner.status()
	var ours: bool = int(status.get("pid", -1)) == _evolution_pid
	if is_instance_valid(_evolution_label):
		_evolution_label.text = EvolutionRunner.describe(status if ours else {}, OS.get_unix_time())
	if _evolution_stop_at < 0.0:
		return
	if ours and status.get("state") == "done":
		_evolution_ended("EVOLUTION SAVED AND ENDED. THE GAME GOES ON.")
	elif OS.get_ticks_msec() / 1000.0 - _evolution_stop_at > Constants.EVOLUTION_STOP_WAIT:
		EvolutionRunner.kill(_evolution_pid)
		_evolution_ended("EVOLUTION DID NOT ANSWER AND WAS ENDED; ITS LAST SAVE HOLDS. THE GAME GOES ON.")


func _evolution_ended(message: String) -> void:
	_evolution_pid = -1
	_evolution_stop_at = -1.0
	_evolution_timer.stop()
	get_tree().paused = false
	_clear_list()
	_status.text = message
	_list.add_child(_button("START EVOLUTION", self, "start_evolution"))


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _evolution_pid > 0:
		EvolutionRunner.request_stop()
