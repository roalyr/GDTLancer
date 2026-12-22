# FittingWindow: station-docked interface organized by context into 4 top-level tabs:
# - YOUR SHIP: Diablo-like single-page view of stats, 3D hull, fitted slots (tap to unfit at
#   home/friendly stations), and unified cargo hold (reusing YourShipView).
# - STORAGE (home station only): on-station parts storage with FIT and SELL actions.
# - TRADE: category tabs (TOOLS, MODULES, SHIPS, COMMODITIES; non-home stations allow ships and
#   equipment based on standing), each split into Your Cargo/Inventory vs Station Market, with a
#   PromptDialog confirmation for ship trades.
# - INFO: TradeRoutesView and read-only Sector/Galaxy MapView.
# Esc (ui_cancel) opens MainMenu and never undocks.

extends "res://src/core/ui/helpers/modal_window.gd"

const TabLook = preload("res://src/core/ui/helpers/tab_look.gd")
const Fitting = preload("res://src/core/systems/fitting.gd")
const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const PartAmmo = preload("res://src/core/systems/part_ammo.gd")
const PresetClassifier = preload("res://src/core/evolution/preset_classifier.gd")
const Market = preload("res://src/core/systems/market.gd")
const ShipStats = preload("res://src/core/ui/helpers/ship_stats.gd")
const PromptDialog = preload("res://src/core/ui/helpers/prompt_dialog.gd")
const TradeRoutesView = preload("res://src/core/ui/helpers/trade_routes_view.gd")
const MapItems = preload("res://src/core/ui/map_window/map_items.gd")

const RowScene = preload("res://scenes/ui/menus/fitting/fitting_row.tscn")
const RowButtonScene = preload("res://scenes/ui/menus/fitting/fitting_row_button.tscn")
const ButtonScene = preload("res://scenes/ui/menus/fitting/fitting_button.tscn")
const GroupHeadingScene = preload("res://scenes/ui/menus/fitting/fitting_group_heading.tscn")
const HeadingScene = preload("res://scenes/ui/menus/fitting/fitting_heading.tscn")
const NoteScene = preload("res://scenes/ui/menus/fitting/fitting_note.tscn")

const YOUR_SHIP = "your_ship"
const STORAGE = "storage"
const TRADE = "trade"
const JOBS = "jobs"
const PILOT = "pilot"
const INFO = "info"

const STORE_TABS = ["ships", "tools", "modules", "cargo"]
const TRADE_TABS = ["tools", "modules", "ships", "cargo"]
const STORE_STAT_COLUMNS = 5
const GROUP_OPEN_MAX = 12

onready var _title: Label = $Panel/Overflow/Layout/Header/Title
onready var _your_ship_view: HBoxContainer = $Panel/Overflow/Layout/Body/YourShipView
onready var _storage_view: HBoxContainer = $Panel/Overflow/Layout/Body/StorageView
onready var _storage_ship_title: Label = $Panel/Overflow/Layout/Body/StorageView/ShipCargo/Title
onready var _storage_ship_list: VBoxContainer = $Panel/Overflow/Layout/Body/StorageView/ShipCargo/Scroll/List
onready var _storage_station_title: Label = $Panel/Overflow/Layout/Body/StorageView/StationStorage/Title
onready var _storage: VBoxContainer = $Panel/Overflow/Layout/Body/StorageView/StationStorage/Scroll/List
onready var _trade_view: VBoxContainer = $Panel/Overflow/Layout/Body/TradeView
onready var _trade_tabs: HBoxContainer = $Panel/Overflow/Layout/Body/TradeView/Tabs
onready var _trade_note: Label = $Panel/Overflow/Layout/Body/TradeView/Note
onready var _your_title: Label = $Panel/Overflow/Layout/Body/TradeView/Split/YourSide/Title
onready var _your_scroll: ScrollContainer = $Panel/Overflow/Layout/Body/TradeView/Split/YourSide/Scroll
onready var _your_list: VBoxContainer = $Panel/Overflow/Layout/Body/TradeView/Split/YourSide/Scroll/List
onready var _market_title: Label = $Panel/Overflow/Layout/Body/TradeView/Split/MarketSide/Title
onready var _market_scroll: ScrollContainer = $Panel/Overflow/Layout/Body/TradeView/Split/MarketSide/Scroll
onready var _store: VBoxContainer = $Panel/Overflow/Layout/Body/TradeView/Split/MarketSide/Scroll/List
onready var _preview: Control = $Panel/Overflow/Layout/Body/TradeView/Split/YourSide/HullPreview
onready var _pilot_view: HBoxContainer = $Panel/Overflow/Layout/Body/PilotView
onready var _jobs_view: HBoxContainer = $Panel/Overflow/Layout/Body/JobsView
onready var _info_view: VBoxContainer = $Panel/Overflow/Layout/Body/InfoView
onready var _info_map: Control = $Panel/Overflow/Layout/Body/InfoView/MapPanel
onready var _status: Label = $Panel/Overflow/Layout/Status

var view: String = YOUR_SHIP
var _tab: String = "tools"
var _info_tab: String = "routes"
var _folded: Dictionary = {}
var _ship_rows: Dictionary = {}
var _ship_press_pos: Dictionary = {}
var _trades_panel: TradeRoutesView = null


func _ready() -> void:
	pauses_game = false
	close_on_dock = false
	._ready()
	$Panel/Overflow/Layout/Header/ButtonUndock.connect("pressed", EventBus, "emit_signal", ["player_undocked"])
	$Panel/Overflow/Layout/Header/ButtonMenu.connect("pressed", EventBus, "emit_signal", ["main_menu_requested"])
	$Panel/Overflow/Layout/Tabs/TabYourShip.connect("pressed", self, "show_view", [YOUR_SHIP])
	$Panel/Overflow/Layout/Tabs/TabStorage.connect("pressed", self, "show_view", [STORAGE])
	$Panel/Overflow/Layout/Tabs/TabTrade.connect("pressed", self, "show_view", [TRADE])
	$Panel/Overflow/Layout/Tabs/TabJobs.connect("pressed", self, "show_view", [JOBS])
	$Panel/Overflow/Layout/Tabs/TabPilot.connect("pressed", self, "show_view", [PILOT])
	$Panel/Overflow/Layout/Tabs/TabInfo.connect("pressed", self, "show_view", [INFO])
	_your_ship_view.connect("unfit_requested", self, "_on_unfit")
	_your_ship_view.connect("fit_requested", self, "_on_fit_from_cargo")
	_jobs_view.connect("status_changed", self, "_on_pilot_status")
	_pilot_view.connect("status_changed", self, "_on_pilot_status")
	_trades_panel = TradeRoutesView.new()
	_trades_panel.name = "TradesPanel"
	_trades_panel.visible = false
	_info_view.add_child(_trades_panel)
	$Panel/Overflow/Layout/Body/InfoView/Tabs/TabRoutes.connect("pressed", self, "_on_info_tab", ["routes"])
	$Panel/Overflow/Layout/Body/InfoView/Tabs/TabSectorMap.connect("pressed", self, "_on_info_tab", ["sector_map"])
	$Panel/Overflow/Layout/Body/InfoView/Tabs/TabGlobalMap.connect("pressed", self, "_on_info_tab", ["global_map"])
	if not EventBus.is_connected("player_docked", self, "_on_player_docked"):
		EventBus.connect("player_docked", self, "_on_player_docked")
	if not EventBus.is_connected("player_undocked", self, "_on_player_undocked"):
		EventBus.connect("player_undocked", self, "_on_player_undocked")
	EventBus.connect("new_game_requested", self, "close")
	EventBus.connect("game_state_loaded", self, "close")


func open() -> void:
	if not Fitting.can_sell_cargo():
		return
	_status.text = ""
	.open()


func _on_open() -> void:
	refresh()


func _on_cancel() -> void:
	EventBus.emit_signal("main_menu_requested")


func _on_player_docked(_location_id) -> void:
	call_deferred("open")


func _on_player_undocked() -> void:
	close()


func refresh() -> void:
	var ship_body = GlobalRefs.player_agent_body
	if not is_instance_valid(ship_body) or ship_body.get("fit") == null:
		close()
		return
	_title.text = Strings.t("fit.title", [_station_name(GameState.player_docked_at).to_upper(), GameState.player_bank])
	var home: bool = Fitting.is_home_storage_available()
	var equip_ok: bool = Fitting.is_available()
	if not home and view == STORAGE:
		view = YOUR_SHIP
	if not equip_ok and not (_tab == "cargo"):
		_tab = "cargo"
	var tabs: Node = $Panel/Overflow/Layout/Tabs
	tabs.get_node("TabStorage").visible = home
	TabLook.show(tabs.get_node("TabYourShip"), Strings.t("fit.tab.your_ship"), view == YOUR_SHIP)
	TabLook.show(tabs.get_node("TabStorage"), Strings.t("fit.tab.storage"), view == STORAGE)
	TabLook.show(tabs.get_node("TabTrade"), Strings.t("fit.tab.trade"), view == TRADE)
	TabLook.show(tabs.get_node("TabJobs"), Strings.t("fit.tab.jobs"), view == JOBS)
	TabLook.show(tabs.get_node("TabPilot"), Strings.t("fit.tab.pilot"), view == PILOT)
	TabLook.show(tabs.get_node("TabInfo"), Strings.t("fit.tab.info"), view == INFO)
	_your_ship_view.visible = view == YOUR_SHIP
	_storage_view.visible = home and view == STORAGE
	_trade_view.visible = view == TRADE
	_jobs_view.visible = view == JOBS
	_pilot_view.visible = view == PILOT
	_info_view.visible = view == INFO
	match view:
		YOUR_SHIP:
			_your_ship_view.populate(ship_body, equip_ok, false)
		STORAGE:
			_rebuild_storage(ship_body)
		TRADE:
			_rebuild_trade(ship_body, equip_ok)
		JOBS:
			_jobs_view.populate(ship_body, GameState.player_docked_at)
		PILOT:
			_pilot_view.populate(ship_body, true, GameState.player_docked_at)
		INFO:
			_refresh_info()


func _rebuild_storage(ship_body) -> void:
	var ammo_map: Dictionary = ship_body.cargo_ammo if ship_body.get("cargo_ammo") is Dictionary else {}
	_storage_ship_title.text = Strings.t("fit.storage.ship_cargo_worth", [ship_body.get_cargo_units(), ship_body.cargo_capacity, Fitting.inventory_value(ship_body.cargo, ammo_map)]).to_upper()
	_storage_station_title.text = Strings.t("fit.storage.station_storage_worth", [Fitting.inventory_value(GameState.player_storage, GameState.player_storage_ammo)]).to_upper()
	_clear(_storage_ship_list)
	_clear(_storage)
	var ship_ids: Array = ship_body.cargo.keys()
	ship_ids.sort()
	var ship_idx := 0
	for item_id in ship_ids:
		var count: int = int(ship_body.cargo.get(item_id, 0))
		if count <= 0:
			continue
		var detail: String = ShipStats.part_detail(item_id) if Fitting.is_part(item_id) else ""
		if Fitting.is_part(item_id) and PartAmmo.has_ammo(item_id):
			detail += "\n" + PartAmmo.format_stack(item_id, count, ammo_map)
		var buttons: Array = [[Strings.t("fit.button.to_storage"), false, "_on_to_storage", [item_id, 1]]]
		if count > 1:
			buttons.append([Strings.t("fit.button.to_storage_all", [count]), false, "_on_to_storage", [item_id, -1]])
		_add_row(_storage_ship_list, ship_idx, "%s  x%d" % [Fitting.part_name(item_id), count], detail, buttons, true)
		ship_idx += 1
	if ship_idx == 0:
		_add_note(_storage_ship_list, Strings.t("fit.cargo.empty"))

	var ids: Array = GameState.player_storage.keys()
	ids.sort()
	if ids.empty():
		_add_note(_storage, Strings.t("fit.storage.empty"))
	for i in range(ids.size()):
		var item_id: String = ids[i]
		var count: int = int(GameState.player_storage[item_id])
		var detail: String = ShipStats.part_detail(item_id) if Fitting.is_part(item_id) else ""
		if Fitting.is_part(item_id) and PartAmmo.has_ammo(item_id):
			detail += "\n" + PartAmmo.format_stack(item_id, count, GameState.player_storage_ammo)
		var buttons: Array = [[Strings.t("fit.button.to_ship"), ship_body.get_free_cargo() <= 0, "_on_to_ship", [item_id, 1]]]
		_add_row(_storage, i, "%s  x%d" % [Fitting.part_name(item_id), count], detail, buttons, true)


func _rebuild_trade(ship_body, equip_ok: bool) -> void:
	_clear(_trade_tabs)
	var available_tabs: Array = TRADE_TABS if equip_ok else ["cargo"]
	if not (_tab in available_tabs):
		_tab = available_tabs[0]
	for tab in available_tabs:
		var button: Button = _add_button(_trade_tabs, "", false, "_on_tab", [tab])
		button.align = Button.ALIGN_CENTER
		button.rect_min_size.y = 56
		button.theme_type_variation = "TabButton"
		TabLook.show(button, Strings.t("fit.store." + tab), tab == _tab)
		button.size_flags_horizontal = SIZE_EXPAND_FILL
	_trade_note.visible = not equip_ok
	if not equip_ok:
		_trade_note.text = Strings.t("fit.trade.standing_note")
	_clear(_your_list)
	_clear(_store)
	_ship_rows = {}
	var ships_tab: bool = _tab == "ships"
	_preview.visible = ships_tab
	if ships_tab:
		_your_scroll.size_flags_vertical = SIZE_EXPAND_FILL
		_your_scroll.size_flags_stretch_ratio = 0.85
		_your_scroll.rect_min_size = Vector2(0, 220)
		_preview.size_flags_vertical = SIZE_EXPAND_FILL
		_preview.size_flags_stretch_ratio = 1.15
		_preview.rect_min_size = Vector2(0, 220)
	else:
		_your_scroll.size_flags_vertical = SIZE_EXPAND_FILL
		_your_scroll.size_flags_stretch_ratio = 1.0
		_your_scroll.rect_min_size = Vector2(0, 240)
	match _tab:
		"tools":
			_your_title.text = Strings.t("fit.trade.your_tools")
			_market_title.text = Strings.t("fit.trade.market_tools")
			_fill_your_parts(ship_body, true)
			_store_parts(store_groups(true))
		"modules":
			_your_title.text = Strings.t("fit.trade.your_modules")
			_market_title.text = Strings.t("fit.trade.market_modules")
			_fill_your_parts(ship_body, false)
			_store_parts(store_groups(false))
		"ships":
			_your_title.text = Strings.t("fit.trade.your_ship")
			_market_title.text = Strings.t("fit.trade.market_ships")
			_fill_your_ship(ship_body)
			_add_note(_store, Strings.t("fit.store.ships.note"))
			_store_ships()
			preview_ship(_preview.ship_id if _ship_rows.has(_preview.ship_id) else GameState.player_ship_template_id)
		"cargo":
			_your_title.text = Strings.t("fit.trade.your_cargo")
			_market_title.text = Strings.t("fit.trade.market_cargo")
			_fill_your_cargo(ship_body)
			_store_cargo_market(ship_body)


func _fill_your_parts(ship_body, tools: bool) -> void:
	var row_idx := 0
	var ammo_map: Dictionary = ship_body.cargo_ammo if ship_body.get("cargo_ammo") is Dictionary else {}
	var ids: Array = ship_body.cargo.keys()
	ids.sort()
	for part_id in ids:
		var count: int = int(ship_body.cargo.get(part_id, 0))
		if count <= 0:
			continue
		var part = TemplateDatabase.get_template(part_id)
		if not (part is UtilityToolTemplate or part is ModuleTemplate) or (part is UtilityToolTemplate) != tools:
			continue
		var detail: String = ShipStats.part_detail(part_id)
		if PartAmmo.has_ammo(part_id):
			detail += "\n" + PartAmmo.format_stack(part_id, count, ammo_map)
		var buttons: Array = [
			[Strings.t("fit.button.sell", [Fitting.next_sale_price_in_cargo(ship_body, part_id)]), false, "_on_sell_part_cargo", [part_id]],
		]
		_add_row(_your_list, row_idx, "%s  x%d" % [Fitting.part_name(part_id), count], detail, buttons, true)
		row_idx += 1
	var storage_idx := 0
	if Fitting.is_home_storage_available():
		var storage_ids: Array = GameState.player_storage.keys()
		storage_ids.sort()
		var stored_matches: Array = []
		for part_id in storage_ids:
			var count: int = int(GameState.player_storage.get(part_id, 0))
			if count <= 0:
				continue
			var part = TemplateDatabase.get_template(part_id)
			if (part is UtilityToolTemplate or part is ModuleTemplate) and (part is UtilityToolTemplate) == tools:
				stored_matches.append([part_id, count])
		if not stored_matches.empty():
			_add_heading(_your_list, Strings.t("fit.trade.in_storage"))
			for entry in stored_matches:
				var part_id: String = entry[0]
				var count: int = entry[1]
				var detail: String = ShipStats.part_detail(part_id)
				if PartAmmo.has_ammo(part_id):
					detail += "\n" + PartAmmo.format_stack(part_id, count, GameState.player_storage_ammo)
				var buttons: Array = [
					[Strings.t("fit.button.sell", [Fitting.next_sale_price_in_storage(part_id)]), false, "_on_sell", [part_id]],
				]
				_add_row(_your_list, storage_idx, "%s  x%d" % [Fitting.part_name(part_id), count], detail, buttons, true)
				storage_idx += 1
	if row_idx == 0 and storage_idx == 0:
		_add_note(_your_list, Strings.t("fit.trade.none_owned"))


func _fill_your_ship(ship_body) -> void:
	var ship_id: String = GameState.player_ship_template_id
	var trade_in: int = Fitting.sale_price(ship_id)
	var row: Control = _add_row(_your_list, 0, Fitting.part_name(ship_id), Strings.t("fit.trade.current_ship_value", [trade_in]), [])
	var strip: Container = ShipStats.new_flow(16, 6)
	row.get_node("Row/Text").add_child_below_node(row.get_node("Row/Text/Name"), strip)
	ShipStats.fill(strip, ShipStats.entries(ship_body.fit_stats, ship_body.mass, ship_body.get("ship_template"), true))


func _fill_your_cargo(ship_body) -> void:
	_add_heading(_your_list, Strings.t("fit.cargo.heading", [ship_body.get_cargo_units(), ship_body.cargo_capacity]))
	var worth: int = Market.hold_value(ship_body, GameState.player_docked_at).units
	_add_button(_your_list, Strings.t("fit.button.sell_hold"), worth <= 0, "_on_sell_hold", [])
	var ids: Array = ship_body.cargo.keys()
	ids.sort()
	var row_idx := 0
	for commodity_id in ids:
		var held: int = int(ship_body.cargo.get(commodity_id, 0))
		if held <= 0 or not (TemplateDatabase.get_template(commodity_id) is CommodityTemplate):
			continue
		var sale: int = Fitting.cargo_sale_price(commodity_id)
		var buttons: Array = []
		if sale <= 0:
			buttons.append([Strings.t("fit.button.not_bought"), true, "_on_sell_cargo", [commodity_id, 1]])
		elif Fitting.is_cargo_buyback(commodity_id):
			buttons.append([Strings.t("fit.button.sell_back", [sale]), false, "_on_sell_cargo", [commodity_id, 1]])
			if held > 1:
				buttons.append([Strings.t("fit.button.sell_back_all", [sale * held]), false, "_on_sell_cargo", [commodity_id, -1]])
		else:
			buttons.append([Strings.t("fit.button.sell", [sale]), false, "_on_sell_cargo", [commodity_id, 1]])
			if held > 1:
				buttons.append([Strings.t("fit.button.sell_all", [sale * held]), false, "_on_sell_cargo", [commodity_id, -1]])
		_add_row(_your_list, row_idx, "%s  x%d" % [Fitting.part_name(commodity_id), held], "", buttons, true)
		row_idx += 1
	if row_idx == 0:
		_add_note(_your_list, Strings.t("fit.cargo.empty"))
	if Fitting.is_home_storage_available():
		var storage_ids: Array = GameState.player_storage.keys()
		storage_ids.sort()
		var stored_commodities: Array = []
		for commodity_id in storage_ids:
			var stored: int = int(GameState.player_storage.get(commodity_id, 0))
			if stored > 0 and (TemplateDatabase.get_template(commodity_id) is CommodityTemplate):
				stored_commodities.append([commodity_id, stored])
		if not stored_commodities.empty():
			_add_heading(_your_list, Strings.t("fit.trade.in_storage"))
			for i in range(stored_commodities.size()):
				var commodity_id: String = stored_commodities[i][0]
				var stored: int = stored_commodities[i][1]
				var sale: int = Fitting.cargo_sale_price(commodity_id)
				var buttons: Array = []
				if sale <= 0:
					buttons.append([Strings.t("fit.button.not_bought"), true, "_on_sell_storage_cargo", [commodity_id, 1]])
				elif Fitting.is_cargo_buyback(commodity_id):
					buttons.append([Strings.t("fit.button.sell_back", [sale]), false, "_on_sell_storage_cargo", [commodity_id, 1]])
					if stored > 1:
						buttons.append([Strings.t("fit.button.sell_back_all", [sale * stored]), false, "_on_sell_storage_cargo", [commodity_id, -1]])
				else:
					buttons.append([Strings.t("fit.button.sell", [sale]), false, "_on_sell_storage_cargo", [commodity_id, 1]])
					if stored > 1:
						buttons.append([Strings.t("fit.button.sell_all", [sale * stored]), false, "_on_sell_storage_cargo", [commodity_id, -1]])
				_add_row(_your_list, i, "%s  x%d" % [Fitting.part_name(commodity_id), stored], "", buttons, true)


func _store_cargo_market(ship_body) -> void:
	var stock: Array = Fitting.cargo_stock()
	if stock.empty():
		_add_note(_store, Strings.t("fit.store.nothing"))
		return
	for i in range(stock.size()):
		var commodity_id: String = stock[i]
		var held: int = int(ship_body.cargo.get(commodity_id, 0))
		var cost: int = Fitting.cargo_price(commodity_id)
		var buttons: Array = [[Strings.t("fit.button.buy", [cost]), GameState.player_bank < cost or ship_body.get_free_cargo() <= 0, "_on_buy_cargo", [commodity_id]]]
		_add_row(_store, i, Fitting.part_name(commodity_id), Strings.t("fit.cargo.held", [held]), buttons)


func _refresh_info() -> void:
	var tabs: Node = $Panel/Overflow/Layout/Body/InfoView/Tabs
	TabLook.show(tabs.get_node("TabRoutes"), Strings.t("fit.info.routes"), _info_tab == "routes")
	TabLook.show(tabs.get_node("TabSectorMap"), Strings.t("fit.info.sector_map"), _info_tab == "sector_map")
	TabLook.show(tabs.get_node("TabGlobalMap"), Strings.t("fit.info.global_map"), _info_tab == "global_map")
	_trades_panel.visible = _info_tab == "routes"
	_info_map.visible = _info_tab == "sector_map" or _info_tab == "global_map"
	if _info_tab == "routes":
		_trades_panel.refresh()
		return
	_info_map.show_mode("sector" if _info_tab == "sector_map" else "global")


func _on_info_tab(which: String) -> void:
	_info_tab = which
	_refresh_info()


func _station_name(location_id: String) -> String:
	for station in get_tree().get_nodes_in_group("dockable_station"):
		if station.get("location_id") == location_id:
			return station.station_name
	return location_id


# Forwarding wrappers for external callers & tests.
static func power_flow(ship_body) -> Array:
	return ShipStats.power_flow(ship_body)


static func power_numbers(ship_body) -> Dictionary:
	return ShipStats.power_numbers(ship_body)


static func describe_stats(ship_body) -> String:
	return ShipStats.describe_stats(ship_body)


static func describe_part(part_id: String) -> String:
	var part = TemplateDatabase.get_template(part_id)
	if part is UtilityToolTemplate or part is ModuleTemplate:
		return "%s  %s" % [Fitting.part_name(part_id), ShipStats.part_detail(part_id)]
	return part_id


static func part_detail(part_id: String) -> String:
	return ShipStats.part_detail(part_id)


func _store_ships() -> void:
	var groups := {}
	for ship_id in Fitting.ship_catalog():
		var weight: String = PresetClassifier.ship_weight(TemplateDatabase.get_template(ship_id))
		if not groups.has(weight):
			groups[weight] = []
		groups[weight].append(ship_id)
	for weight in Constants.PRESET_WEIGHT_CLASSES:
		var ids: Array = groups.get(weight[0], [])
		if ids.empty():
			continue
		ids.sort_custom(self, "_ships_first")
		if not _add_group_heading(Strings.t("fit.hulls." + str(weight[0])), ids.size()):
			continue
		for i in range(ids.size()):
			var ship_id: String = ids[i]
			var flying: bool = ship_id == GameState.player_ship_template_id
			var cost: int = Fitting.ship_cost(ship_id)
			var label: String = Strings.t("fit.button.flying") if flying else (Strings.t("fit.button.buy", [cost]) if cost >= 0 else Strings.t("fit.button.buy_get", [-cost]))
			var title: String = Fitting.part_name(ship_id)
			var row: Control = _add_row(_store, i, title, describe_ship(ship_id), [[label, flying or GameState.player_bank < cost, "_on_buy_ship_pressed", [ship_id]]])
			_add_ship_stats(row, ship_id)
			row.connect("gui_input", self, "_on_ship_row_input", [ship_id])
			_ship_rows[ship_id] = row


func store_groups(tools: bool) -> Array:
	var kinds := {}
	for part_id in Fitting.catalog():
		var part = TemplateDatabase.get_template(part_id)
		var kind: String = part_kind(part)
		if (part is UtilityToolTemplate) != tools:
			continue
		if not kinds.has(kind):
			kinds[kind] = []
		kinds[kind].append(part_id)
	var names: Array = kinds.keys()
	names.sort()
	var groups: Array = []
	for kind in names:
		kinds[kind].sort_custom(self, "_parts_first")
		groups.append([kind, kinds[kind]])
	return groups


func _store_parts(groups: Array) -> void:
	if groups.empty():
		_add_note(_store, Strings.t("fit.store.nothing"))
	for group in groups:
		var kind_key: String = "kind." + str(group[0])
		if not _add_group_heading(Strings.t(kind_key) if Strings.has(kind_key) else group[0].replace("_", " ").to_upper(), group[1].size()):
			continue
		for i in range(group[1].size()):
			var part_id: String = group[1][i]
			var cost: int = Fitting.price(part_id)
			_add_row(_store, i, Fitting.part_name(part_id), ShipStats.part_detail(part_id), [[Strings.t("fit.button.buy", [cost]), GameState.player_bank < cost, "_on_buy", [part_id]]])


static func part_kind(part) -> String:
	if part is UtilityToolTemplate:
		return part.tool_type
	if part is ModuleTemplate:
		if part.module_kind != "":
			return part.module_kind
		return "lance" if not part.lance.empty() else "other"
	return "other"


static func describe_ship(ship_id: String) -> String:
	var ship = TemplateDatabase.get_template(ship_id)
	if not ship is ShipTemplate:
		return ship_id
	var fitted: Array = []
	for part_id in ship.equipped_tools + ship.equipped_modules:
		if str(part_id) != "":
			fitted.append(Fitting.part_name(str(part_id)))
	var fit_note: String = Strings.t("fit.evolved_with") if TemplateDatabase.presets.has(ship_id) else Strings.t("fit.comes_with")
	return (fit_note + " " + PoolStringArray(fitted).join(", ")) if not fitted.empty() else Strings.t("fit.bare_hull")


func _add_ship_stats(row: Control, ship_id: String) -> void:
	var ship = TemplateDatabase.get_template(ship_id)
	if not ship is ShipTemplate:
		return
	var stats: Dictionary = ShipFit.compute_stats(ship, {"tools": ship.equipped_tools, "modules": ship.equipped_modules})
	var strip: Container = ShipStats.new_flow(16, 6)
	row.get_node("Row/Text").add_child_below_node(row.get_node("Row/Text/Name"), strip)
	ShipStats.fill(strip, ShipStats.entries(stats, float(stats.get("mass", ship.mass)), ship, true))


func _ships_first(a: String, b: String) -> bool:
	var proven_a: bool = TemplateDatabase.proven_presets.has(a)
	if proven_a != TemplateDatabase.proven_presets.has(b):
		return proven_a
	return Fitting.price(a) < Fitting.price(b)


func _parts_first(a: String, b: String) -> bool:
	var size_a: int = ShipFit.SIZES.find(str(TemplateDatabase.get_template(a).get("mount_size")))
	var size_b: int = ShipFit.SIZES.find(str(TemplateDatabase.get_template(b).get("mount_size")))
	if size_a != size_b:
		return size_a < size_b
	return Fitting.price(a) < Fitting.price(b)


func _add_heading(container: Node, text: String) -> void:
	if container.get_child_count() > 0:
		_add_gap(container, 10)
	var heading: Label = HeadingScene.instance()
	heading.text = text
	container.add_child(heading)


func _add_group_heading(title: String, count: int) -> bool:
	var key: String = _tab + "/" + title
	var folded: bool = _folded.get(key, _tab != "ships" and count > GROUP_OPEN_MAX)
	if _store.get_child_count() > 0:
		_add_gap(_store, 6)
	_add_button(_store, "%s  (%d)  %s" % [title, count, "+" if folded else "-"], false, "_on_fold", [key, not folded], GroupHeadingScene)
	return not folded


func _add_gap(container: Node, height: float) -> void:
	var gap := Control.new()
	gap.rect_min_size = Vector2(0, height)
	container.add_child(gap)


func _add_note(container: Node, text: String) -> void:
	var note: Label = NoteScene.instance()
	note.text = text
	container.add_child(note)


func _add_row(container: Node, index: int, title: String, detail: String, buttons: Array, wrap_name: bool = false) -> Control:
	var panel: PanelContainer = RowScene.instance()
	stripe_row(panel, index)
	container.add_child(panel)
	var name_label: Label = panel.get_node("Row/Text/Name")
	name_label.text = title.to_upper()
	var detail_label: Label = panel.get_node("Row/Text/Detail")
	detail_label.text = detail
	detail_label.visible = detail != ""
	var holder: Node = panel.get_node("Row")
	if wrap_name:
		name_label.clip_text = false
		name_label.autowrap = true
	for spec in buttons:
		_add_button(holder, spec[0], spec[1], spec[2], spec[3], RowButtonScene)
	return panel


func preview_ship(ship_id: String) -> void:
	for other_id in _ship_rows:
		var other = _ship_rows[other_id]
		if other_id != ship_id and is_instance_valid(other) and other.has_meta("orig_variation"):
			other.theme_type_variation = other.get_meta("orig_variation")
			other.remove_meta("orig_variation")
	_preview.show_ship(ship_id)
	var row = _ship_rows.get(ship_id)
	if is_instance_valid(row) and not row.has_meta("orig_variation"):
		row.set_meta("orig_variation", row.theme_type_variation)
		row.theme_type_variation = "StoreRowSelected"


func _on_ship_row_input(event: InputEvent, ship_id: String) -> void:
	if event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
		if event.pressed:
			_ship_press_pos[ship_id] = event.position
		elif _ship_press_pos.has(ship_id):
			var start: Vector2 = _ship_press_pos[ship_id]
			_ship_press_pos.erase(ship_id)
			if event.position.distance_to(start) <= Constants.POINTER_DRAG_THRESHOLD_PX:
				preview_ship(ship_id)


func _add_button(container: Node, text: String, disabled: bool, method: String, binds: Array, scene: PackedScene = ButtonScene) -> Button:
	var button: Button = scene.instance()
	button.text = text.to_upper()
	button.disabled = disabled
	button.focus_mode = FOCUS_NONE
	button.connect("pressed", self, method, binds)
	container.add_child(button)
	return button


func _clear(container: Node) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()


func _report(error: String, success: String) -> void:
	_status.text = error if error != "" else success
	refresh()


func _on_fold(key: String, folded: bool) -> void:
	_folded[key] = folded
	refresh()


func show_view(which: String) -> void:
	view = which
	refresh()


func _on_tab(tab: String) -> void:
	_tab = tab
	refresh()
	_market_scroll.scroll_vertical = 0


func _on_buy(part_id: String) -> void:
	_report(Fitting.buy_part_to_cargo(GlobalRefs.player_agent_body, part_id), Strings.t("fit.done.bought", [Fitting.part_name(part_id)]))


func _on_sell_part_cargo(part_id: String) -> void:
	var earned: int = Fitting.next_sale_price_in_cargo(GlobalRefs.player_agent_body, part_id)
	_report(Fitting.sell_part_from_cargo(GlobalRefs.player_agent_body, part_id), Strings.t("fit.done.sold", [Fitting.part_name(part_id), earned]))


func _on_to_storage(item_id: String, units: int) -> void:
	_report(Fitting.move_to_storage(GlobalRefs.player_agent_body, item_id, units), Strings.t("fit.done.to_storage", [Fitting.part_name(item_id)]))


func _on_to_ship(item_id: String, units: int) -> void:
	_report(Fitting.move_from_storage(GlobalRefs.player_agent_body, item_id, units), Strings.t("fit.done.to_ship", [Fitting.part_name(item_id)]))


func _on_fit_from_cargo(part_id: String) -> void:
	_report(Fitting.fit_from_cargo(GlobalRefs.player_agent_body, part_id), Strings.t("fit.done.fitted", [Fitting.part_name(part_id)]))


func _on_buy_ship_pressed(ship_id: String) -> void:
	var cost: int = Fitting.ship_cost(ship_id)
	var ship_name: String = Fitting.part_name(ship_id).to_upper()
	var cost_line: String = Strings.t("fit.confirm_ship.cost", [cost]) if cost >= 0 else Strings.t("fit.confirm_ship.refund", [-cost])
	var prompt: Control = PromptDialog.ask(self, Strings.t("fit.confirm_ship.title"),
		Strings.t("fit.confirm_ship.body", [ship_name, cost_line]),
		[["confirm", Strings.t("fit.confirm_ship.yes")], ["cancel", Strings.t("common.cancel")]])
	prompt.connect("chosen", self, "_on_buy_ship_confirmed", [ship_id])


func _on_buy_ship_confirmed(choice, ship_id: String) -> void:
	if choice == "confirm":
		_on_buy_ship(ship_id)


func _on_buy_ship(ship_id: String) -> void:
	_report(Fitting.buy_ship(ship_id), Strings.t("fit.done.new_ship", [Fitting.part_name(ship_id)]))


func _on_buy_cargo(commodity_id: String) -> void:
	_report(Fitting.buy_cargo(GlobalRefs.player_agent_body, commodity_id), Strings.t("fit.done.bought_one", [Fitting.part_name(commodity_id)]))


func _on_sell_cargo(commodity_id: String, units: int) -> void:
	var body = GlobalRefs.player_agent_body
	var count: int = int(body.cargo.get(commodity_id, 0)) if units < 0 else units
	var price: int = Fitting.cargo_sale_price(commodity_id)
	_report(Fitting.sell_cargo(body, commodity_id, units), Strings.t("fit.done.sold_cargo", [count, Fitting.part_name(commodity_id), count * price]))


func _on_sell_storage_cargo(commodity_id: String, units: int) -> void:
	var stored: int = int(GameState.player_storage.get(commodity_id, 0))
	var count: int = stored if units < 0 else units
	var price: int = Fitting.cargo_sale_price(commodity_id)
	_report(Fitting.sell_storage_commodity(commodity_id, units), Strings.t("fit.done.sold_cargo", [count, Fitting.part_name(commodity_id), count * price]))


func _on_sell_hold() -> void:
	var sold: Dictionary = Fitting.sell_hold(GlobalRefs.player_agent_body)
	_report("" if sold.units > 0 else Strings.t("fit.err.nothing_buys"), Strings.t("fit.done.sold_hold", [sold.units, sold.banked]))


func _on_sell(part_id: String) -> void:
	var earned: int = Fitting.next_sale_price_in_storage(part_id)
	_report(Fitting.sell(part_id), Strings.t("fit.done.sold", [Fitting.part_name(part_id), earned]))


func _on_fit(part_id: String) -> void:
	_report(Fitting.fit_part(GlobalRefs.player_agent_body, part_id), Strings.t("fit.done.fitted", [Fitting.part_name(part_id)]))


func _on_pilot_status(text: String) -> void:
	_status.text = text
	refresh()


func _on_unfit(kind: String, slot: int) -> void:
	var part_id: String = GlobalRefs.player_agent_body.fit[kind][slot]
	_report(Fitting.unfit_to_cargo(GlobalRefs.player_agent_body, kind, slot), Strings.t("fit.done.unfitted", [Fitting.part_name(part_id)]))
