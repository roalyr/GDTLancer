# Filterable table of commodity buy/sell prices across all known stations,
# showing sector, station, and player standing with the station's faction.
# Embedded in both MapWindow (TRADES tab) and FittingWindow (TRADES tab).
extends VBoxContainer

const Market = preload("res://src/core/systems/market.gd")
const Standing = preload("res://src/core/systems/standing.gd")

var sector_filter: String = ""
var commodity_filter: String = ""
var welcome_only: bool = false
var sort_col: String = "sector"
var sort_asc: bool = true

var _sector_btn: Button = null
var _commodity_btn: Button = null
var _access_btn: Button = null
var _reset_btn: Button = null
var _rows_box: VBoxContainer = null
var _empty_label: Label = null
var _all_rows: Array = []
var _standing_sig: String = ""
var _header_buttons: Array = []
var _row_pool: Array = []  # [{"card": PanelContainer, "cells": [Label x6]}]

const SORT_COLUMNS = ["commodity", "buy", "sell", "sector", "station", "standing"]
const COL_STRETCH = [2.0, 1.1, 1.1, 1.4, 1.7, 1.3]
const COL_ALIGN = [Label.ALIGN_CENTER, Label.ALIGN_CENTER, Label.ALIGN_CENTER, Label.ALIGN_CENTER, Label.ALIGN_CENTER, Label.ALIGN_CENTER]


class _RowSorter:
	var col: String = "sector"
	var asc: bool = true

	func _tie_break(a: Dictionary, b: Dictionary) -> bool:
		if a.sector_name != b.sector_name:
			return a.sector_name < b.sector_name
		if a.station_name != b.station_name:
			return a.station_name < b.station_name
		return a.commodity_name < b.commodity_name

	func compare(a: Dictionary, b: Dictionary) -> bool:
		if col == "buy" or col == "sell":
			var av: int = int(a[col])
			var bv: int = int(b[col])
			if (av > 0) != (bv > 0):
				return av > 0
			if av != bv:
				return av < bv if asc else av > bv
			return _tie_break(a, b)
		var ak := ""
		var bk := ""
		match col:
			"commodity":
				ak = a.commodity_name
				bk = b.commodity_name
			"station":
				ak = a.station_name
				bk = b.station_name
			"standing":
				ak = a.standing_word if a.welcome else "zzz"
				bk = b.standing_word if b.welcome else "zzz"
			_:
				ak = a.sector_name
				bk = b.sector_name
		if ak != bk:
			return ak < bk if asc else ak > bk
		return _tie_break(a, b)


func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	add_constant_override("separation", 10)

	var filters := HBoxContainer.new()
	filters.add_constant_override("separation", 10)
	add_child(filters)

	_sector_btn = _make_filter_button()
	_sector_btn.connect("pressed", self, "_cycle_sector")
	filters.add_child(_sector_btn)

	_commodity_btn = _make_filter_button()
	_commodity_btn.connect("pressed", self, "_cycle_commodity")
	filters.add_child(_commodity_btn)

	_access_btn = _make_filter_button()
	_access_btn.connect("pressed", self, "_toggle_access")
	filters.add_child(_access_btn)

	_reset_btn = _make_filter_button()
	_reset_btn.rect_min_size = Vector2(120, 52)
	_reset_btn.size_flags_horizontal = 0
	_reset_btn.connect("pressed", self, "_reset_filters")
	filters.add_child(_reset_btn)

	var header := _make_row_container()
	add_child(header)
	for i in range(SORT_COLUMNS.size()):
		var col_id: String = SORT_COLUMNS[i]
		var btn := Button.new()
		btn.theme_type_variation = "HeadingButton"
		btn.rect_min_size = Vector2(0, 44)
		btn.size_flags_horizontal = SIZE_EXPAND_FILL
		btn.size_flags_stretch_ratio = COL_STRETCH[i]
		btn.focus_mode = FOCUS_NONE
		btn.clip_text = true
		btn.align = Button.ALIGN_CENTER
		btn.connect("pressed", self, "_on_sort_pressed", [col_id])
		header.add_child(btn)
		_header_buttons.append(btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.scroll_horizontal_enabled = false
	add_child(scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.size_flags_horizontal = SIZE_EXPAND_FILL
	_rows_box.add_constant_override("separation", 6)
	scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.align = Label.ALIGN_CENTER
	_empty_label.theme_type_variation = "NoteLabel"
	_empty_label.text = Strings.t("trade.empty")
	_empty_label.visible = false
	_rows_box.add_child(_empty_label)


func refresh() -> void:
	if sector_filter != "" and not (sector_filter in _visible_sectors()):
		sector_filter = ""
	var header_keys := ["trade.col.commodity", "trade.col.buy", "trade.col.sell", "trade.col.sector", "trade.col.station", "trade.col.standing"]
	for i in range(min(_header_buttons.size(), header_keys.size())):
		var col_id: String = SORT_COLUMNS[i]
		var label_text: String = Strings.t(header_keys[i])
		var active_sort: bool = col_id == sort_col
		if active_sort:
			label_text += " ^" if sort_asc else " v"
		_header_buttons[i].text = label_text
		_header_buttons[i].modulate = Constants.UI_SWITCH_ON_MODULATE if active_sort else Color.white
	_empty_label.text = Strings.t("trade.empty")
	var sec_label: String = Strings.t("trade.filter.sector_all") if sector_filter == "" else _location_name(sector_filter)
	_sector_btn.text = Strings.t("trade.filter.sector", [sec_label])
	_sector_btn.modulate = Constants.UI_SWITCH_ON_MODULATE if sector_filter != "" else Constants.UI_SWITCH_OFF_MODULATE
	var com_label: String = Strings.t("trade.filter.commodity_all") if commodity_filter == "" else _commodity_name(commodity_filter)
	_commodity_btn.text = Strings.t("trade.filter.commodity", [com_label])
	_commodity_btn.modulate = Constants.UI_SWITCH_ON_MODULATE if commodity_filter != "" else Constants.UI_SWITCH_OFF_MODULATE
	_access_btn.text = Strings.t("trade.access.welcome") if welcome_only else Strings.t("trade.access.all")
	_access_btn.modulate = Constants.UI_SWITCH_ON_MODULATE if welcome_only else Constants.UI_SWITCH_OFF_MODULATE
	_reset_btn.text = Strings.t("trade.filter.reset")
	_reset_btn.visible = sector_filter != "" or commodity_filter != "" or welcome_only

	var sig: String = str(Settings.get_option("language")) + "|" + GameState.current_sector_id + "|" + var2str(GameState.player_standing) + "|" + var2str(GameState.get("station_markups"))
	if _all_rows.empty() or sig != _standing_sig:
		_all_rows = build_rows()
		_standing_sig = sig

	var rows: Array = []
	for row in _all_rows:
		if sector_filter != "" and row.sector_id != sector_filter:
			continue
		if commodity_filter != "" and row.commodity_id != commodity_filter:
			continue
		if welcome_only and not row.welcome:
			continue
		rows.append(row)

	var sorter := _RowSorter.new()
	sorter.col = sort_col
	sorter.asc = sort_asc
	rows.sort_custom(sorter, "compare")

	_empty_label.visible = rows.empty()
	while _row_pool.size() < rows.size():
		var card := PanelContainer.new()
		card.theme_type_variation = "StoreRow"
		card.size_flags_horizontal = SIZE_EXPAND_FILL
		var line := _make_row_container()
		card.add_child(line)
		_rows_box.add_child(card)
		var cells: Array = []
		for i in range(SORT_COLUMNS.size()):
			cells.append(_add_cell(line, "", COL_STRETCH[i], COL_ALIGN[i]))
		_row_pool.append({"card": card, "cells": cells})

	var here_sector: String = GameState.current_sector_id
	for idx in range(_row_pool.size()):
		var entry: Dictionary = _row_pool[idx]
		if idx >= rows.size():
			entry.card.visible = false
			continue
		var row: Dictionary = rows[idx]
		var cells: Array = entry.cells
		cells[0].text = row.commodity_name
		if row.buy > 0:
			cells[1].text = Strings.t("unit.wp", [row.buy])
			cells[1].modulate = Color(0.65, 0.9, 1.0)
		else:
			cells[1].text = "-"
			cells[1].modulate = Color(0.55, 0.6, 0.65, 0.6)
		if row.sell > 0:
			cells[2].text = Strings.t("unit.wp", [row.sell])
			cells[2].modulate = Color(0.55, 0.95, 0.6)
		else:
			cells[2].text = "-"
			cells[2].modulate = Color(0.55, 0.6, 0.65, 0.6)
		cells[3].text = row.sector_name
		cells[3].modulate = Constants.UI_SWITCH_ON_MODULATE if row.sector_id == here_sector else Color.white
		cells[4].text = row.station_name
		cells[5].text = row.standing_word if row.welcome else Strings.t("trade.access.hostile")
		if not row.welcome:
			cells[5].modulate = Constants.COLOR_UI_TARGET_HOSTILE
		elif Standing.has_standing(row.faction_id) and Standing.of(row.faction_id) >= Constants.STANDING_FRIENDLY:
			cells[5].modulate = Constants.COLOR_UI_TARGET_ALLIED
		else:
			cells[5].modulate = Color(0.85, 0.88, 0.92)
		entry.card.theme_type_variation = "StoreRow" if idx % 2 == 0 else "StoreRowAlt"
		entry.card.modulate = Color(1, 1, 1, 1) if row.welcome else Color(1, 1, 1, 0.65)
		entry.card.visible = true


static func _visible_sectors() -> Array:
	var out: Array = []
	var ids: Array = TemplateDatabase.sector_layouts.keys()
	ids.sort()
	for id in ids:
		if id == Constants.EVO_SECTOR_ID and id != GameState.current_sector_id:
			continue
		out.append(id)
	return out


# Returns filtered, sorted trade rows across all visible havens in TemplateDatabase.
static func build_rows(p_sector_filter: String = "", p_commodity_filter: String = "", p_welcome_only: bool = false) -> Array:
	var rows: Array = []
	var sector_ids: Array = _visible_sectors()
	var commodity_ids: Array = TemplateDatabase.assets_commodities.keys()
	commodity_ids.sort()

	for sector_id in sector_ids:
		if p_sector_filter != "" and sector_id != p_sector_filter:
			continue
		var layout: Dictionary = TemplateDatabase.sector_layouts[sector_id]
		var sector_name: String = _location_name(sector_id)
		for haven in layout.get("havens", []):
			var station_id: String = str(haven.get("id", ""))
			if station_id == "":
				continue
			var faction_id: String = str(haven.get("faction", ""))
			var welcome: bool = not Standing.is_hostile(faction_id)
			if p_welcome_only and not welcome:
				continue
			var raw_station_name: String = str(haven.get("name", ""))
			var station_name: String = Strings.name_of(raw_station_name) if raw_station_name != "" else _location_name(station_id)
			var standing_word: String = Strings.word(Standing.label(faction_id)) if Standing.has_standing(faction_id) else Strings.t("trade.standing.none")
			for commodity_id in commodity_ids:
				if p_commodity_filter != "" and commodity_id != p_commodity_filter:
					continue
				var buy_price: int = Market.commodity_buy_price(commodity_id, station_id, faction_id)
				var sell_price: int = Market.commodity_sale_price(commodity_id, station_id, faction_id)
				if buy_price <= 0 and sell_price <= 0:
					continue
				rows.append({
					"commodity_id": commodity_id,
					"commodity_name": _commodity_name(commodity_id),
					"buy": buy_price,
					"sell": sell_price,
					"sector_id": sector_id,
					"sector_name": sector_name,
					"station_id": station_id,
					"station_name": station_name,
					"faction_id": faction_id,
					"standing_word": standing_word,
					"welcome": welcome,
				})
	var sorter := _RowSorter.new()
	sorter.col = "sector"
	sorter.asc = true
	rows.sort_custom(sorter, "compare")
	return rows


static func _location_name(location_id: String) -> String:
	var loc = TemplateDatabase.locations.get(location_id, null)
	if loc != null and loc.location_name != "":
		return loc.location_name
	return location_id


static func _commodity_name(commodity_id: String) -> String:
	var item = TemplateDatabase.assets_commodities.get(commodity_id, null)
	if item != null and item.commodity_name != "":
		return Strings.name_of(item.commodity_name)
	return commodity_id


func _cycle_sector() -> void:
	var options: Array = [""] + _visible_sectors()
	var idx: int = options.find(sector_filter)
	sector_filter = options[(idx + 1) % options.size()]
	refresh()


func _cycle_commodity() -> void:
	var options: Array = [""]
	var ids: Array = TemplateDatabase.assets_commodities.keys()
	ids.sort()
	for id in ids:
		if id != Constants.FUEL_COMMODITY:
			options.append(id)
	var idx: int = options.find(commodity_filter)
	commodity_filter = options[(idx + 1) % options.size()]
	refresh()


func _toggle_access() -> void:
	welcome_only = not welcome_only
	refresh()


func _reset_filters() -> void:
	sector_filter = ""
	commodity_filter = ""
	welcome_only = false
	refresh()


func _on_sort_pressed(col: String) -> void:
	if col == sort_col:
		sort_asc = not sort_asc
	else:
		sort_col = col
		sort_asc = col != "sell"
	refresh()


func _make_filter_button() -> Button:
	var btn := Button.new()
	btn.theme_type_variation = "LightButton"
	btn.rect_min_size = Vector2(0, 52)
	btn.size_flags_horizontal = SIZE_EXPAND_FILL
	btn.focus_mode = FOCUS_NONE
	return btn


func _make_row_container() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_constant_override("separation", 8)
	return row


func _add_cell(row: HBoxContainer, text: String, stretch: float, align_mode: int, muted: bool = false) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.align = align_mode
	lbl.valign = Label.VALIGN_CENTER
	lbl.rect_min_size = Vector2(0, 32)
	lbl.size_flags_horizontal = SIZE_EXPAND_FILL
	lbl.size_flags_stretch_ratio = stretch
	lbl.clip_text = true
	if muted:
		lbl.modulate = Color(0.8, 0.85, 0.9, 0.85)
	row.add_child(lbl)
	return lbl
