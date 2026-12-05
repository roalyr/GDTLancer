# Filterable table of commodity buy/sell prices across all known stations,
# showing sector, station, and player standing with the station's faction.
# Embedded in both MapWindow (TRADES tab) and FittingWindow (TRADES tab).
extends VBoxContainer

const Market = preload("res://src/core/systems/market.gd")
const Standing = preload("res://src/core/systems/standing.gd")

var sector_filter: String = ""
var commodity_filter: String = ""
var welcome_only: bool = false

var _sector_btn: Button = null
var _commodity_btn: Button = null
var _access_btn: Button = null
var _rows_box: VBoxContainer = null
var _empty_label: Label = null
var _all_rows: Array = []
var _standing_sig: String = ""
var _header_cells: Array = []
var _row_pool: Array = []  # [{"row": HBoxContainer, "cells": [Label x6]}]


class _RowSorter:
	static func compare(a: Dictionary, b: Dictionary) -> bool:
		if a.sector_name != b.sector_name:
			return a.sector_name < b.sector_name
		if a.station_name != b.station_name:
			return a.station_name < b.station_name
		return a.commodity_name < b.commodity_name


func _init() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	add_constant_override("separation", 10)

	var filters := HBoxContainer.new()
	filters.add_constant_override("separation", 12)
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

	var header := _make_row_container()
	add_child(header)
	_header_cells = [
		_add_cell(header, Strings.t("trade.col.commodity"), 2.0, Label.ALIGN_LEFT, true),
		_add_cell(header, Strings.t("trade.col.buy"), 0.8, Label.ALIGN_RIGHT, true),
		_add_cell(header, Strings.t("trade.col.sell"), 0.8, Label.ALIGN_RIGHT, true),
		_add_cell(header, Strings.t("trade.col.sector"), 1.6, Label.ALIGN_LEFT, true),
		_add_cell(header, Strings.t("trade.col.station"), 1.8, Label.ALIGN_LEFT, true),
		_add_cell(header, Strings.t("trade.col.standing"), 1.3, Label.ALIGN_RIGHT, true),
	]

	var sep := HSeparator.new()
	add_child(sep)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.size_flags_horizontal = SIZE_EXPAND_FILL
	_rows_box.add_constant_override("separation", 4)
	scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.align = Label.ALIGN_CENTER
	_empty_label.text = Strings.t("trade.empty")
	_empty_label.visible = false
	_rows_box.add_child(_empty_label)


func refresh() -> void:
	var header_keys := ["trade.col.commodity", "trade.col.buy", "trade.col.sell", "trade.col.sector", "trade.col.station", "trade.col.standing"]
	for i in range(min(_header_cells.size(), header_keys.size())):
		_header_cells[i].text = Strings.t(header_keys[i])
	_empty_label.text = Strings.t("trade.empty")
	var sec_label: String = Strings.t("trade.filter.sector_all") if sector_filter == "" else _location_name(sector_filter)
	_sector_btn.text = Strings.t("trade.filter.sector", [sec_label])
	var com_label: String = Strings.t("trade.filter.commodity_all") if commodity_filter == "" else _commodity_name(commodity_filter)
	_commodity_btn.text = Strings.t("trade.filter.commodity", [com_label])
	_access_btn.text = Strings.t("trade.access.welcome") if welcome_only else Strings.t("trade.access.all")

	var sig: String = str(Settings.get_option("language")) + "|" + var2str(GameState.player_standing) + "|" + var2str(GameState.get("station_markups"))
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

	_empty_label.visible = rows.empty()
	while _row_pool.size() < rows.size():
		var line := _make_row_container()
		_rows_box.add_child(line)
		var cells: Array = [
			_add_cell(line, "", 2.0, Label.ALIGN_LEFT),
			_add_cell(line, "", 0.8, Label.ALIGN_RIGHT),
			_add_cell(line, "", 0.8, Label.ALIGN_RIGHT),
			_add_cell(line, "", 1.6, Label.ALIGN_LEFT),
			_add_cell(line, "", 1.8, Label.ALIGN_LEFT),
			_add_cell(line, "", 1.3, Label.ALIGN_RIGHT),
		]
		_row_pool.append({"row": line, "cells": cells})

	for idx in range(_row_pool.size()):
		var entry: Dictionary = _row_pool[idx]
		if idx >= rows.size():
			entry.row.visible = false
			continue
		var row: Dictionary = rows[idx]
		var cells: Array = entry.cells
		cells[0].text = row.commodity_name
		cells[1].text = "%d" % row.buy if row.buy > 0 else "-"
		cells[2].text = "%d" % row.sell if row.sell > 0 else "-"
		cells[3].text = row.sector_name
		cells[4].text = row.station_name
		cells[5].text = row.standing_word if row.welcome else Strings.t("trade.access.hostile")
		entry.row.visible = true


# Returns filtered, sorted trade rows across all havens in TemplateDatabase.
static func build_rows(p_sector_filter: String = "", p_commodity_filter: String = "", p_welcome_only: bool = false) -> Array:
	var rows: Array = []
	var sector_ids: Array = TemplateDatabase.sector_layouts.keys()
	sector_ids.sort()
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
			var station_name: String = _location_name(station_id)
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
	rows.sort_custom(_RowSorter, "compare")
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
	var options: Array = [""]
	var ids: Array = TemplateDatabase.sector_layouts.keys()
	ids.sort()
	for id in ids:
		options.append(id)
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


func _make_filter_button() -> Button:
	var btn := Button.new()
	btn.rect_min_size = Vector2(0, 44)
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
	lbl.size_flags_horizontal = SIZE_EXPAND_FILL
	lbl.size_flags_stretch_ratio = stretch
	lbl.clip_text = true
	if muted:
		lbl.modulate = Color(0.8, 0.85, 0.9, 0.85)
	row.add_child(lbl)
	return lbl
