# YourShipView: unified single-page Diablo-like ship overview (3D hull preview, stats,
# fitted tool/module slots, carried stores, and cargo hold) used by both ShipWindow (read-only
# in flight) and FittingWindow's YOUR SHIP tab (editable when docked at home/station).

extends HBoxContainer

signal unfit_requested(kind, slot)

const Fitting = preload("res://src/core/systems/fitting.gd")
const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const ShipStats = preload("res://src/core/ui/helpers/ship_stats.gd")
const ModalWindow = preload("res://src/core/ui/helpers/modal_window.gd")
const HeadingScene = preload("res://scenes/ui/menus/fitting/fitting_heading.tscn")
const RowScene = preload("res://scenes/ui/menus/fitting/fitting_row.tscn")
const NoteScene = preload("res://scenes/ui/menus/fitting/fitting_note.tscn")
const ButtonScene = preload("res://scenes/ui/menus/fitting/fitting_button.tscn")

onready var _preview: Control = $Left/ShipPreview
onready var _stats: VBoxContainer = $Left/Stats
onready var _now_grid: GridContainer = $Left/Stats/Now
onready var _ship_grid: GridContainer = $Left/Stats/Ship
onready var _power_grid: GridContainer = $Left/Stats/Power
onready var _scroll: ScrollContainer = $Right/Scroll
onready var _list: VBoxContainer = $Right/Scroll/List


func populate(ship_body, editable: bool = false, show_now: bool = false) -> void:
	if not is_instance_valid(ship_body) or ship_body.get("fit") == null or ship_body.get("fit_stats") == null:
		visible = false
		return
	visible = true
	if _preview.ship_id != GameState.player_ship_template_id:
		_preview.show_ship(GameState.player_ship_template_id)
	_now_grid.visible = show_now
	if show_now:
		ShipStats.fill(_now_grid, ShipStats.now_entries(ship_body.hull, ship_body.hull_max, ship_body.power, ship_body.power_max,
			ship_body.linear_velocity.length(), ship_body.get_top_speed(), ship_body.get_signature(), float(ship_body.fit_stats.get("signature", 0.0))))
	ShipStats.fill(_ship_grid, ShipStats.entries(ship_body.fit_stats, ship_body.mass, ship_body.get("ship_template")))
	var flow: Dictionary = ShipStats.power_numbers(ship_body)
	ShipStats.fill(_power_grid, ShipStats.power_entries(flow.regen, flow.shroud, flow.tools_draw, flow.power_max, flow.afterburner))
	_clear_list()
	_fill_tools(ship_body, editable)
	_fill_modules(ship_body, editable)
	_fill_hold(ship_body)


func reset_scroll() -> void:
	if is_instance_valid(_scroll):
		_scroll.scroll_vertical = 0


func _fill_tools(ship_body, editable: bool) -> void:
	_add_heading(Strings.t("ship.tools"))
	var sizes: Array = ShipFit.tool_slot_sizes(ship_body.ship_template)
	var tools = ship_body.get_node_or_null("ToolController")
	var fitted_index: int = 0
	for i in range(ship_body.fit.tools.size()):
		var part_id: String = ship_body.fit.tools[i]
		var size_key: String = str(sizes[i]) if i < sizes.size() else ""
		var size_word: String = Strings.t("size." + size_key) if size_key != "" else ""
		if editable:
			var label: String = Strings.t("fit.slot.tool", [size_word, Fitting.part_name(part_id) if part_id != "" else Strings.t("fit.slot.empty")])
			_add_slot_button(label, part_id == "", "tools", i)
			continue
		if part_id == "":
			_add_row(Strings.t("ship.slot", [size_word.capitalize(), Strings.t("fit.slot.empty")]), "")
			continue
		var detail: String = ShipStats.part_detail(part_id)
		if is_instance_valid(tools) and fitted_index < tools.get_tool_count() and tools.has_magazine(fitted_index):
			detail += "\n" + Strings.t("ship.rounds", [tools.get_ammo(fitted_index), tools.get_capacity(fitted_index)])
		fitted_index += 1
		_add_row(Strings.t("ship.slot", [size_word.capitalize(), Fitting.part_name(part_id)]), detail)
	if ship_body.fit.tools.empty():
		_add_note(Strings.t("ship.no_tool_slots"))


func _fill_modules(ship_body, editable: bool) -> void:
	_add_heading(Strings.t("ship.modules"))
	var size_word: String = Strings.t("size." + str(ShipFit.module_slot_size(ship_body.ship_template)))
	for i in range(ship_body.fit.modules.size()):
		var part_id: String = ship_body.fit.modules[i]
		if editable:
			var label: String = Strings.t("fit.slot.module", [size_word, Fitting.part_name(part_id) if part_id != "" else Strings.t("fit.slot.empty")])
			_add_slot_button(label, part_id == "", "modules", i)
		else:
			_add_row(Strings.t("ship.slot", [size_word.capitalize(), Fitting.part_name(part_id) if part_id != "" else Strings.t("fit.slot.empty")]),
				ShipStats.part_detail(part_id) if part_id != "" else "")
	if ship_body.fit.modules.empty():
		_add_note(Strings.t("ship.no_module_slots"))
	var stores: Array = []
	for lance in ship_body.get_lances():
		stores.append(Strings.t("ship.lances", [lance.nails, int(lance.lance.count)]))
	if ship_body.get_decoy_capacity() > 0:
		stores.append(Strings.t("ship.decoys", [ship_body.decoys, ship_body.get_decoy_capacity()]))
	if ship_body.has_method("get_repair_kit_capacity") and ship_body.get_repair_kit_capacity() > 0:
		stores.append(Strings.t("ship.repair_kits", [ship_body.repair_kits, ship_body.get_repair_kit_capacity()]))
	if not stores.empty():
		_add_note(Strings.t("ship.carried", [PoolStringArray(stores).join(", ")]))


func _fill_hold(ship_body) -> void:
	_add_heading(Strings.t("ship.hold", [ship_body.get_cargo_units(), ship_body.cargo_capacity, int(ship_body.get_cargo_value())]))
	var ids: Array = ship_body.cargo.keys()
	ids.sort()
	for commodity_id in ids:
		if int(ship_body.cargo[commodity_id]) > 0:
			_add_row("%s  x%d" % [Fitting.part_name(commodity_id), int(ship_body.cargo[commodity_id])], "")
	if ship_body.get_cargo_units() <= 0:
		_add_note(Strings.t("fit.cargo.empty"))


func _add_heading(text: String) -> void:
	if _list.get_child_count() > 0:
		var gap := Control.new()
		gap.rect_min_size = Vector2(0, 10)
		_list.add_child(gap)
	var heading: Label = HeadingScene.instance()
	heading.text = text.to_upper()
	_list.add_child(heading)


func _add_slot_button(text: String, disabled: bool, kind: String, slot: int) -> void:
	var btn: Button = ButtonScene.instance()
	btn.text = text.to_upper()
	btn.disabled = disabled
	btn.focus_mode = FOCUS_NONE
	btn.connect("pressed", self, "_on_slot_pressed", [kind, slot])
	_list.add_child(btn)


func _on_slot_pressed(kind: String, slot: int) -> void:
	emit_signal("unfit_requested", kind, slot)


func _add_row(title: String, detail: String) -> Control:
	var panel: PanelContainer = RowScene.instance()
	var rows: int = 0
	for child in _list.get_children():
		rows = rows + 1 if child is PanelContainer else 0
	ModalWindow.stripe_row(panel, rows)
	_list.add_child(panel)
	panel.get_node("Row/Text/Name").text = title.to_upper()
	var detail_label: Label = panel.get_node("Row/Text/Detail")
	detail_label.text = detail
	detail_label.visible = detail != ""
	return panel


func _add_note(text: String) -> void:
	var note: Label = NoteScene.instance()
	note.text = text
	_list.add_child(note)


func _clear_list() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
