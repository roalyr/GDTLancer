# YourShipView: self-sufficient 3-column Diablo-like ship view:
# - Left: 3D hull preview + live/fitted ship stats & power flow.
# - Fitted: tool & module slots (UNFIT when editable, read-only with ammo/stores in flight).
# - Cargo: unified ship hold (equipment parts + commodities; FIT button on parts when editable).

extends HBoxContainer

signal unfit_requested(kind, slot)
signal fit_requested(part_id)

const Fitting = preload("res://src/core/systems/fitting.gd")
const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const PartAmmo = preload("res://src/core/systems/part_ammo.gd")
const ShipStats = preload("res://src/core/ui/helpers/ship_stats.gd")
const ModalWindow = preload("res://src/core/ui/helpers/modal_window.gd")
const HeadingScene = preload("res://scenes/ui/menus/fitting/fitting_heading.tscn")
const RowScene = preload("res://scenes/ui/menus/fitting/fitting_row.tscn")
const NoteScene = preload("res://scenes/ui/menus/fitting/fitting_note.tscn")
const RowButtonScene = preload("res://scenes/ui/menus/fitting/fitting_row_button.tscn")

onready var _preview: Control = $Left/ShipPreview
onready var _now_grid: Control = $Left/Stats/Now
onready var _ship_grid: Control = $Left/Stats/Ship
onready var _power_grid: Control = $Left/Stats/Power
onready var _fitted_scroll: ScrollContainer = $Fitted/Scroll
onready var _fitted_list: VBoxContainer = $Fitted/Scroll/List
onready var _cargo_heading: Label = $Cargo/Heading
onready var _cargo_scroll: ScrollContainer = $Cargo/Scroll
onready var _cargo_list: VBoxContainer = $Cargo/Scroll/List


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
	_clear_list(_fitted_list)
	_clear_list(_cargo_list)
	_fill_tools(ship_body, editable)
	_fill_modules(ship_body, editable)
	_fill_hold(ship_body, editable)


func reset_scroll() -> void:
	if is_instance_valid(_fitted_scroll):
		_fitted_scroll.scroll_vertical = 0
	if is_instance_valid(_cargo_scroll):
		_cargo_scroll.scroll_vertical = 0


func _fill_tools(ship_body, editable: bool) -> void:
	_add_heading(_fitted_list, Strings.t("ship.tools"))
	var sizes: Array = ShipFit.tool_slot_sizes(ship_body.ship_template)
	var tools = ship_body.get_node_or_null("ToolController")
	var fitted_index: int = 0
	for i in range(ship_body.fit.tools.size()):
		var part_id: String = ship_body.fit.tools[i]
		var size_key: String = str(sizes[i]) if i < sizes.size() else ""
		var size_word: String = Strings.t("size." + size_key) if size_key != "" else ""
		var detail: String = ShipStats.part_detail(part_id) if part_id != "" else ""
		if part_id != "":
			if is_instance_valid(tools) and fitted_index < tools.get_tool_count() and tools.has_magazine(fitted_index):
				detail += "\n" + PartAmmo.format_charge(part_id, tools.get_ammo(fitted_index), tools.get_capacity(fitted_index))
			fitted_index += 1
		if editable:
			var label: String = Strings.t("fit.slot.tool", [size_word, Fitting.part_name(part_id) if part_id != "" else Strings.t("fit.slot.empty")])
			_add_slot_row(label, detail, part_id == "", "tools", i)
			continue
		if part_id == "":
			_add_row(_fitted_list, Strings.t("ship.slot", [size_word.capitalize(), Strings.t("fit.slot.empty")]), "")
			continue
		_add_row(_fitted_list, Strings.t("ship.slot", [size_word.capitalize(), Fitting.part_name(part_id)]), detail)
	if ship_body.fit.tools.empty():
		_add_note(_fitted_list, Strings.t("ship.no_tool_slots"))


func _fill_modules(ship_body, editable: bool) -> void:
	_add_heading(_fitted_list, Strings.t("ship.modules"))
	var size_word: String = Strings.t("size." + str(ShipFit.module_slot_size(ship_body.ship_template)))
	for i in range(ship_body.fit.modules.size()):
		var part_id: String = ship_body.fit.modules[i]
		var detail: String = ShipStats.part_detail(part_id) if part_id != "" else ""
		if part_id != "" and PartAmmo.has_ammo(part_id) and ship_body.has_method("get_fitted_module_display_ammo"):
			detail += "\n" + PartAmmo.format_charge(part_id, ship_body.get_fitted_module_display_ammo(i))
		if editable:
			var label: String = Strings.t("fit.slot.module", [size_word, Fitting.part_name(part_id) if part_id != "" else Strings.t("fit.slot.empty")])
			_add_slot_row(label, detail, part_id == "", "modules", i)
		else:
			_add_row(_fitted_list, Strings.t("ship.slot", [size_word.capitalize(), Fitting.part_name(part_id) if part_id != "" else Strings.t("fit.slot.empty")]), detail)
	if ship_body.fit.modules.empty():
		_add_note(_fitted_list, Strings.t("ship.no_module_slots"))
	var stores: Array = []
	for lance in ship_body.get_lances():
		stores.append(Strings.t("ship.lances", [lance.nails, int(lance.lance.count)]))
	if ship_body.get_decoy_capacity() > 0:
		stores.append(Strings.t("ship.decoys", [ship_body.decoys, ship_body.get_decoy_capacity()]))
	if ship_body.has_method("get_repair_kit_capacity") and ship_body.get_repair_kit_capacity() > 0:
		stores.append(Strings.t("ship.repair_kits", [ship_body.repair_kits, ship_body.get_repair_kit_capacity()]))
	if ship_body.has_method("get_pd_ammo_capacity") and ship_body.get_pd_ammo_capacity() > 0:
		stores.append(Strings.t("ship.pd_ammo", [ship_body.pd_ammo, ship_body.get_pd_ammo_capacity()]))
	if not stores.empty():
		_add_note(_fitted_list, Strings.t("ship.carried", [PoolStringArray(stores).join(", ")]))


func _fill_hold(ship_body, editable: bool) -> void:
	var ammo_map: Dictionary = ship_body.cargo_ammo if ship_body.get("cargo_ammo") is Dictionary else {}
	_cargo_heading.text = Strings.t("ship.hold", [ship_body.get_cargo_units(), ship_body.cargo_capacity, Fitting.inventory_value(ship_body.cargo, ammo_map)]).to_upper()
	var ids: Array = ship_body.cargo.keys()
	ids.sort()
	var any := false
	for item_id in ids:
		var count: int = int(ship_body.cargo[item_id])
		if count <= 0:
			continue
		any = true
		var is_equip: bool = Fitting.is_part(item_id)
		var detail: String = ShipStats.part_detail(item_id) if is_equip else ""
		if is_equip and PartAmmo.has_ammo(item_id):
			detail += "\n" + PartAmmo.format_stack(item_id, count, ammo_map)
		var panel: Control = _add_row(_cargo_list, "%s  x%d" % [Fitting.part_name(item_id), count], detail)
		if editable and is_equip:
			var btn: Button = RowButtonScene.instance()
			btn.text = Strings.t("fit.button.fit").to_upper()
			btn.focus_mode = FOCUS_NONE
			btn.connect("pressed", self, "_on_fit_pressed", [item_id])
			panel.get_node("Row").add_child(btn)
	if not any:
		_add_note(_cargo_list, Strings.t("fit.cargo.empty"))


func _add_heading(container: VBoxContainer, text: String) -> void:
	if container.get_child_count() > 0:
		var gap := Control.new()
		gap.rect_min_size = Vector2(0, 8)
		container.add_child(gap)
	var heading: Label = HeadingScene.instance()
	heading.text = text.to_upper()
	container.add_child(heading)


func _add_slot_row(title: String, detail: String, empty: bool, kind: String, slot: int) -> void:
	var panel: Control = _add_row(_fitted_list, title, detail)
	if not empty:
		var btn: Button = RowButtonScene.instance()
		btn.text = Strings.t("fit.button.unfit").to_upper()
		btn.focus_mode = FOCUS_NONE
		btn.connect("pressed", self, "_on_slot_pressed", [kind, slot])
		panel.get_node("Row").add_child(btn)


func _on_slot_pressed(kind: String, slot: int) -> void:
	emit_signal("unfit_requested", kind, slot)


func _on_fit_pressed(part_id: String) -> void:
	emit_signal("fit_requested", part_id)


func _add_row(container: VBoxContainer, title: String, detail: String) -> Control:
	var panel: PanelContainer = RowScene.instance()
	ModalWindow.stripe_row(panel, 0)
	container.add_child(panel)
	panel.get_node("Row/Text/Name").text = title.to_upper()
	var detail_label: Label = panel.get_node("Row/Text/Detail")
	detail_label.text = detail
	detail_label.visible = detail != ""
	return panel


func _add_note(container: VBoxContainer, text: String) -> void:
	var note: Label = NoteScene.instance()
	note.text = text
	container.add_child(note)


func _clear_list(container: VBoxContainer) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
