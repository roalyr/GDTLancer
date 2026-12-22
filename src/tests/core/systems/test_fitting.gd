# Tests for ShipFit (slots, default fit, stats), Fitting (buying, selling, refitting at home) and the
# station window shown while docked there.

extends GutTest

const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const Fitting = preload("res://src/core/systems/fitting.gd")
const Market = preload("res://src/core/systems/market.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")
const ToolControllerScript = preload("res://src/core/agents/components/tool_controller.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const PartCatalog = preload("res://src/core/systems/part_catalog.gd")

var ship: ShipTemplate = null
var _saved: Dictionary = {}
var _saved_player_body = null
var _saved_agent_spawner = null


func before_each():
	_saved_player_body = GlobalRefs.player_agent_body
	_saved_agent_spawner = GlobalRefs.agent_spawner
	for category in ["utility_tools", "assets_modules"]:
		_saved[category] = TemplateDatabase.get(category)
	TemplateDatabase.utility_tools = {
		"preset_laser_light": _tool("preset_laser_light", "small", 100, 300.0),
		"preset_laser_medium": _tool("preset_laser_medium", "medium", 200, 600.0),
	}
	TemplateDatabase.assets_modules = {
		"preset_plating_heavy": _module("preset_plating_heavy", 120, 1500.0, {"hull": 300}),
		"preset_thruster_medium": _module("preset_thruster_medium", 150, 400.0, {"linear_thrust": 100000}),
	}
	ship = ShipTemplate.new()
	ship.hull_integrity = 100
	ship.mass = 6000.0
	ship.linear_thrust = 500000.0
	ship.tool_slots_small = 1
	ship.tool_slots_medium = 1
	ship.module_slots = 2
	ship.equipped_tools = ["preset_laser_light"]
	ship.equipped_modules = ["preset_plating_heavy"]
	GameState.reset_state()
	GameState.home_location_id = "home"
	GameState.player_docked_at = "home"
	GameState.station_markups = {"home": 0.0}  # Prices at physics value


func after_each():
	for category in _saved:
		TemplateDatabase.set(category, _saved[category])
	_saved.clear()
	GlobalRefs.player_agent_body = _saved_player_body
	GlobalRefs.agent_spawner = _saved_agent_spawner
	GameState.reset_state()


func _tool(id: String, size: String, value: int, mass: float) -> UtilityToolTemplate:
	var t = UtilityToolTemplate.new()
	t.template_id = id
	t.tool_type = "laser"
	t.mount_size = size
	t.base_value = value
	t.mass = mass
	return t


func _module(id: String, value: int, mass: float, modifiers: Dictionary) -> ModuleTemplate:
	var m = ModuleTemplate.new()
	m.template_id = id
	m.base_value = value
	m.mass = mass
	m.stat_modifiers = modifiers
	return m


func _player_ship() -> RigidBody:
	var body = AgentScript.new()
	body.agent_type = "player"
	body.ship_template = ship
	add_child_autofree(body)
	var tools = ToolControllerScript.new()
	tools.name = "ToolController"
	body.add_child(tools)
	body._init_fit()
	body._init_hull_and_power()
	return body


func test_random_fit_arms_the_first_slot_and_fills_slots_by_size():
	seed(12345)
	for attempt in range(20):
		var fit: Dictionary = ShipFit.random_fit(ship)
		assert_eq(fit.tools.size(), ShipFit.tool_slot_sizes(ship).size())
		assert_eq(fit.modules.size(), ship.module_slots)
		assert_eq_deep(ShipFit.normalized(ship, fit), fit)  # Every part fits its slot
		var first = TemplateDatabase.get_template(fit.tools[0])
		assert_true(first == null or first.tool_type == "laser", "A weapon first, if one fits.")


func test_default_fit_places_tools_by_size_and_modules_in_order():
	var fit: Dictionary = ShipFit.default_fit(ship)
	assert_eq(fit.tools, ["preset_laser_light", ""], "Small tool takes the small slot, the medium slot stays free.")
	assert_eq(fit.modules, ["preset_plating_heavy", ""])


func test_tools_fit_slots_of_their_size_or_larger():
	var fit: Dictionary = ShipFit.empty_fit(ship)
	assert_eq(ShipFit.free_tool_slot(ship, fit, "preset_laser_light"), 0, "Prefers the smallest slot that takes it.")
	assert_eq(ShipFit.free_tool_slot(ship, fit, "preset_laser_medium"), 1, "A medium tool needs a medium or large slot.")
	fit.tools[1] = "preset_laser_medium"
	assert_eq(ShipFit.free_tool_slot(ship, fit, "preset_laser_medium"), -1)


func test_stats_add_module_modifiers_and_every_part_mass():
	var stats: Dictionary = ShipFit.compute_stats(ship, {"tools": ["preset_laser_light", "preset_laser_medium"], "modules": ["preset_plating_heavy", "preset_thruster_medium"]})
	assert_eq(stats.hull, 400.0)
	assert_eq(stats.linear_thrust, 600000.0)
	assert_eq(stats.mass, 6000.0 + 300.0 + 600.0 + 1500.0 + 400.0)


func test_buying_spends_the_bank_and_selling_returns_half():
	GameState.player_bank = 250
	assert_eq(Fitting.buy("preset_thruster_medium"), "")
	assert_eq(GameState.player_bank, 100)
	assert_eq(GameState.player_storage.get("preset_thruster_medium"), 1)
	assert_ne(Fitting.buy("preset_thruster_medium"), "", "Cannot afford a second one.")
	assert_eq(Fitting.sell("preset_thruster_medium"), "")
	assert_eq(GameState.player_bank, 175)
	assert_false(GameState.player_storage.has("preset_thruster_medium"))


func test_refitting_only_at_the_home_port():
	GameState.player_bank = 1000
	GameState.player_docked_at = ""
	assert_ne(Fitting.buy("preset_thruster_medium"), "")
	GameState.player_docked_at = "elsewhere"
	assert_ne(Fitting.buy("preset_thruster_medium"), "")


func test_fitting_and_unfitting_update_the_live_ship():
	var body = _player_ship()
	assert_eq(body.hull_max, 400.0, "Default fit includes the plating.")
	var base_mass: float = body.mass
	GameState.player_storage = {"preset_thruster_medium": 1, "preset_laser_medium": 1}
	assert_eq(Fitting.fit_part(body, "preset_thruster_medium"), "")
	assert_eq(body.movement_system, null)
	assert_almost_eq(body.mass, base_mass + 400.0, 0.01, "The module's mass is carried.")
	assert_eq(body.fit.modules, ["preset_plating_heavy", "preset_thruster_medium"])
	assert_eq(GameState.player_fit.modules, ["preset_plating_heavy", "preset_thruster_medium"], "The player's fit is kept in GameState.")
	assert_false(GameState.player_storage.has("preset_thruster_medium"))
	assert_eq(Fitting.fit_part(body, "preset_laser_medium"), "")
	assert_eq(body.get_fitted_tool_ids(), ["preset_laser_light", "preset_laser_medium"])
	assert_eq(body.get_node("ToolController").get_tool_count(), 2, "Tools reload with the fit.")
	assert_eq(Fitting.unfit(body, "modules", 0), "")
	assert_eq(body.hull_max, 100.0, "Plating removed.")
	assert_eq(GameState.player_storage.get("preset_plating_heavy"), 1, "Unfitted parts go back to storage.")
	assert_ne(Fitting.fit_part(body, "preset_thruster_medium"), "", "Nothing left in storage to fit.")


func test_lance_launchers_side_by_side_and_spent_lances_lighten_the_ship():
	var lance_genes := {"nail_mass": 200.0, "count": 3.0}
	TemplateDatabase.assets_modules["m_lance"] = ShipLaws.build_module_template("lance", lance_genes, 2, "m_lance")
	TemplateDatabase.assets_modules["m_lance_2"] = ShipLaws.build_module_template("lance", lance_genes, 2, "m_lance_2")
	var body = _player_ship()
	GameState.player_storage = {"m_lance": 1, "m_lance_2": 1}
	assert_eq(Fitting.unfit(body, "modules", 0), "")
	var base_mass: float = body.mass
	assert_eq(Fitting.fit_part(body, "m_lance"), "")
	assert_almost_eq(body.hull_max, 100.0 + ShipLaws.module_stats("lance", lance_genes).stat_modifiers.hull, 0.01, "The prow armours the bow")
	assert_gt(ShipLaws.module_stats("lance", lance_genes).stat_modifiers.hull, 0)
	assert_almost_eq(body.mass, base_mass + 1000.0, 0.01)
	assert_eq(Fitting.fit_part(body, "m_lance_2"), "", "A second launcher fits beside the first")
	assert_eq(ShipFit.normalized(ship, {"tools": [], "modules": ["m_lance", "m_lance_2"]}).modules, ["m_lance", "m_lance_2"])
	var lances: Array = body.get_lances()
	assert_eq(lances.size(), 2)
	assert_almost_eq(lances[0].mount_offset, -lances[1].mount_offset, 0.001, "Side by side, either side of the axis")
	assert_ne(lances[0].mount_offset, 0.0)
	assert_almost_eq(body.mass, base_mass + 2000.0, 0.01)
	var lance = lances[1]
	lance.nails -= 1
	lance.emit_signal("nails_changed", lance.nails)
	assert_almost_eq(body.mass, base_mass + 1800.0, 0.01, "A spent lance is gone from the ship")
	assert_eq(GameState.player_lance_nails, 5, "Saved: the lances left in both")
	lance.restock()
	assert_almost_eq(body.mass, base_mass + 2000.0, 0.01, "Restocked")


class SpawnerStub:
	extends Node
	var replaced := 0
	func replace_player():
		replaced += 1


func _with_ships_and_cargo() -> void:
	_saved["assets_ships"] = TemplateDatabase.assets_ships
	_saved["presets"] = TemplateDatabase.presets
	_saved["assets_commodities"] = TemplateDatabase.assets_commodities
	var heavy = ShipTemplate.new()
	heavy.template_id = "preset_ship_archetype_tiger"
	heavy.base_value = 4000
	ship.template_id = "preset_ship_archetype_hornet"
	ship.base_value = 1200
	var stock = ShipTemplate.new()
	stock.template_id = "s_stock"
	TemplateDatabase.assets_ships = {"s_stock": stock}  # A stock hull: not sold (every ship flies a design)
	TemplateDatabase.presets = {"preset_ship_archetype_hornet": ship, "preset_ship_archetype_tiger": heavy}
	var fuel = CommodityTemplate.new()
	fuel.template_id = "c_fuel"
	fuel.base_value = 25
	TemplateDatabase.assets_commodities = {"c_fuel": fuel}


func test_store_sells_every_ship_part_and_only_the_cargo_the_station_makes():
	_with_ships_and_cargo()
	var drill = _tool("t_drill", "medium", 120, 900.0)
	drill.tool_type = "drill"
	TemplateDatabase.utility_tools["t_drill"] = drill
	assert_does_not_have(Fitting.catalog(), "t_drill", "Only the catalogue's parts")
	assert_has(Fitting.catalog(), "preset_thruster_medium", "every module of it")
	assert_has(Fitting.catalog(), "preset_laser_light", "and tool")
	for part_id in Fitting.catalog():
		assert_true(PartCatalog.has(part_id), part_id)
	assert_eq(Fitting.ship_catalog(), ["preset_ship_archetype_hornet", "preset_ship_archetype_tiger"], "the archetypes' hulls, no stock one")
	assert_eq(Fitting.cargo_stock(), [], "Cargo only where the station makes it: this one (no haven) makes none.")


func test_store_sells_the_archetypes_hulls_not_the_drafts():
	_with_ships_and_cargo()
	var design = ShipTemplate.new()
	design.template_id = "preset_ship_x1"
	design.base_value = 900
	var gun = _tool("preset_laser_x1", "small", 80, 500.0)
	TemplateDatabase.presets["preset_ship_x1"] = design
	TemplateDatabase.presets["preset_laser_x1"] = gun
	assert_does_not_have(Fitting.ship_catalog(), "preset_ship_x1", "Evolution's drafts are not for sale")
	assert_does_not_have(Fitting.catalog(), "preset_laser_x1", "nor their own parts")
	TemplateDatabase.presets.erase("preset_ship_x1")
	design.template_id = "preset_ship_archetype_x1"
	TemplateDatabase.presets["preset_ship_archetype_x1"] = design
	assert_has(Fitting.ship_catalog(), "preset_ship_archetype_x1", "an archetype's hull is")
	assert_eq(TemplateDatabase.get_template("preset_ship_archetype_x1"), design)
	design.tool_slots_small = 1
	design.module_slots = 1
	design.equipped_tools = ["preset_laser_x1"]
	var spawner = SpawnerStub.new()
	add_child_autofree(spawner)
	var saved_spawner = GlobalRefs.agent_spawner
	GlobalRefs.agent_spawner = spawner
	GameState.player_ship_template_id = "preset_ship_archetype_hornet"
	GameState.player_bank = 5000
	assert_eq(Fitting.buy_ship("preset_ship_archetype_x1"), "")
	assert_eq_deep(GameState.player_fit, {"tools": [""], "modules": [""]})  # A preset's hull comes bare: its price is the hull's
	GlobalRefs.agent_spawner = saved_spawner


func test_buying_a_ship_trades_the_old_one_in_and_stores_its_fit():
	_with_ships_and_cargo()
	var spawner = SpawnerStub.new()
	add_child_autofree(spawner)
	var saved_spawner = GlobalRefs.agent_spawner
	GlobalRefs.agent_spawner = spawner
	GameState.player_ship_template_id = "preset_ship_archetype_hornet"
	GameState.player_fit = {"tools": ["preset_laser_light", ""], "modules": ["preset_plating_heavy", ""]}
	GameState.player_bank = 5000
	GameState.player_hull_scars = [[1.0]]
	assert_eq(Fitting.ship_cost("preset_ship_archetype_tiger"), 4000 - 600, "Half the old hull's price comes off")
	assert_eq(Fitting.buy_ship("preset_ship_archetype_tiger"), "")
	assert_eq(GameState.player_bank, 5000 - 3400)
	assert_eq(GameState.player_ship_template_id, "preset_ship_archetype_tiger")
	assert_eq_deep(GameState.player_storage, {"preset_laser_light": 1, "preset_plating_heavy": 1})
	assert_eq_deep(GameState.player_fit, ShipFit.empty_fit(TemplateDatabase.get_template("preset_ship_archetype_tiger")))  # the new (preset) hull comes bare
	assert_true(GameState.player_hull_scars.empty(), "unmarked,")
	assert_eq(spawner.replaced, 1, "and the player's body is rebuilt.")
	assert_ne(Fitting.buy_ship("preset_ship_archetype_tiger"), "", "Already flying it")
	GameState.player_bank = 0
	assert_eq(Fitting.buy_ship("preset_ship_archetype_hornet"), "", "Trading down pays")
	assert_eq(GameState.player_bank, 2000 - 1200, "the difference.")
	GameState.player_bank = 1000
	assert_ne(Fitting.buy_ship("preset_ship_archetype_tiger"), "", "Short of WP")
	GameState.player_docked_at = ""
	GameState.player_bank = 100000
	assert_ne(Fitting.buy_ship("preset_ship_archetype_tiger"), "", "or not docked at home: nothing changes.")
	assert_eq(spawner.replaced, 2)
	GlobalRefs.agent_spawner = saved_spawner


func _alloys() -> void:
	var alloys = CommodityTemplate.new()
	alloys.template_id = "commodity_alloys"
	alloys.base_value = 75
	TemplateDatabase.assets_commodities["commodity_alloys"] = alloys


# Cob's Verdant Hub makes Alloy Billets (sells at 0.8 of value) and buys it back at 0.5.
func test_cargo_is_bought_where_it_is_made_as_npc_traders_buy_it():
	_with_ships_and_cargo()
	_alloys()
	var body = _player_ship()
	body.cargo_capacity = 2
	GameState.player_docked_at = "cob_station"
	GameState.station_markups = {"cob_station": 0.0}
	GameState.player_standing = {"verdant": 0.0}
	GameState.player_bank = 200
	assert_eq(Fitting.cargo_stock(), ["commodity_alloys"], "What the haven makes")
	assert_eq(Fitting.cargo_price("commodity_alloys"), 60, "at its price: 0.8 of 75")
	assert_ne(Fitting.buy_cargo(body, "c_fuel"), "", "Nothing it does not make")
	assert_eq(Fitting.buy_cargo(body, "commodity_alloys"), "")
	assert_eq(Fitting.buy_cargo(body, "commodity_alloys"), "")
	assert_eq(GameState.player_bank, 80)
	assert_eq_deep(GameState.player_cargo, {"commodity_alloys": 2})
	assert_ne(Fitting.buy_cargo(body, "commodity_alloys"), "", "Hold full")
	assert_eq(GameState.player_bank, 80, "costs nothing.")
	assert_eq(Fitting.sell_cargo(body, "commodity_alloys"), "")
	assert_eq(GameState.player_bank, 80 + 30, "Sold back at its cargo price: 0.5 of 75, PRICE_CARGO_SELL_SHARE of it")
	GameState.player_docked_at = "home"
	assert_ne(Fitting.buy_cargo(body, "commodity_alloys"), "", "A station that makes nothing sells nothing, the home port too")
	GameState.player_docked_at = ""
	assert_ne(Fitting.buy_cargo(body, "commodity_alloys"), "", "and nothing is bought in flight.")


func test_standing_with_the_home_factions_counts_in_the_store():
	GameState.home_location_id = "station_elace_home"  # The free port's
	GameState.player_docked_at = "station_elace_home"
	GameState.station_markups = {"station_elace_home": 0.0}
	GameState.player_standing = {"freeport": 0.0}
	var even: int = Fitting.price("preset_thruster_medium")
	var even_sale: int = Fitting.sale_price("preset_thruster_medium")
	assert_eq(even, 150)
	GameState.player_standing = {"freeport": 1.0}
	assert_eq(Fitting.price("preset_thruster_medium"), int(round(150 * (1.0 - Constants.PRICE_STANDING_SHARE))), "Trusted: cheaper")
	assert_true(Fitting.sale_price("preset_thruster_medium") > even_sale, "and sold dearer")


# The store covers the HUD (its menu button too): its own MENU opens the main menu.
func test_station_window_menu_button_opens_the_main_menu():
	GlobalRefs.player_agent_body = _player_ship()
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	watch_signals(EventBus)
	window.get_node("Panel/Overflow/Layout/Header/ButtonMenu").emit_signal("pressed")
	assert_signal_emitted(EventBus, "main_menu_requested")


func test_station_window_is_shown_while_docked_at_home():
	GlobalRefs.player_agent_body = _player_ship()
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	EventBus.emit_signal("player_docked", "home")
	yield(get_tree(), "idle_frame")
	assert_true(window.visible, "Docking at home shows the station window")
	assert_string_starts_with(window.get_node("Panel/Overflow/Layout/Header/Title").text, "DOCKED AT", "and says where the ship is docked.")
	EventBus.emit_signal("player_undocked")
	GameState.player_docked_at = ""
	assert_false(window.visible, "Undocking hides it.")
	# Docking again in flight: in the game the window can hear the signal before the player
	# controller has set player_docked_at (signal handler order is not fixed).
	window._on_player_docked("home")
	GameState.player_docked_at = "home"
	yield(get_tree(), "idle_frame")
	assert_true(window.visible, "Docking again shows it again.")
	EventBus.emit_signal("player_undocked")
	GameState.player_docked_at = "elsewhere"
	EventBus.emit_signal("player_docked", "elsewhere")
	yield(get_tree(), "idle_frame")
	assert_true(window.visible, "Other stations open it too, to sell the hold,")
	assert_eq(window._tab, "cargo", "on the cargo trade category only")
	assert_false(window.get_node("Panel/Overflow/Layout/Tabs/TabStorage").visible, "with no home storage tab.")
	GlobalRefs.player_agent_body = null


# At home, four context tabs: YOUR SHIP, STORAGE, TRADE, INFO.
func test_the_station_window_has_a_fitting_and_a_market_view():
	GlobalRefs.player_agent_body = _player_ship()
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	GameState.player_docked_at = "home"
	window.open()
	assert_eq(window.view, window.YOUR_SHIP)
	assert_true(window._your_ship_view.visible, "YOUR SHIP tab is shown by default")
	assert_false(window._trade_view.visible, "and not TRADE")
	assert_gt(window._your_ship_view.get_node("Left/Stats/Ship").get_child_count(), 0, "The ship's numbers")
	assert_eq(window._your_ship_view.get_node("Left/ShipPreview").ship_id, GameState.player_ship_template_id, "and its hull, turning")
	window.get_node("Panel/Overflow/Layout/Tabs/TabStorage").emit_signal("pressed")
	assert_eq(window.view, window.STORAGE)
	assert_true(window._storage_view.visible, "STORAGE tab shows storage")
	window.get_node("Panel/Overflow/Layout/Tabs/TabTrade").emit_signal("pressed")
	assert_eq(window.view, window.TRADE)
	assert_true(window._trade_view.visible, "TRADE tab shows your cargo beside the market")
	assert_eq(window.get_node("Panel/Overflow/Layout/Tabs/TabTrade").text, "TRADE")
	window.get_node("Panel/Overflow/Layout/Tabs/TabYourShip").emit_signal("pressed")
	assert_true(window._your_ship_view.visible, "and back")
	GameState.player_docked_at = ""
	GlobalRefs.player_agent_body = null


func test_docking_never_sells_the_hold_the_player_sells_it_anywhere():
	_with_ships_and_cargo()
	var body = _player_ship()
	body.cargo_capacity = 10
	body.add_cargo("c_fuel", 3)
	GameState.player_docked_at = "elsewhere"
	GameState.player_bank = 0
	var price: int = Fitting.cargo_sale_price("c_fuel")
	assert_true(price > 0)
	assert_eq(Fitting.sell_cargo(body, "c_fuel", -1), "", "All of it")
	assert_eq(GameState.player_bank, 3 * price)
	assert_eq(int(body.cargo.get("c_fuel", 0)), 0)
	GameState.player_docked_at = ""
	body.add_cargo("c_fuel", 1)
	assert_ne(Fitting.sell_cargo(body, "c_fuel"), "", "Not docked: no sale")
	var HomePort = load("res://src/core/systems/home_port.gd")
	GameState.player_docked_at = GameState.home_location_id
	HomePort.service(body)
	assert_eq(int(body.cargo.get("c_fuel", 0)), 1, "Home service repairs and rearms; it sells nothing")


func test_a_small_reactor_runs_quieter():
	var reference: float = ShipLaws.apply_law(Constants.LAW_REGEN, 6000.0 * Constants.LAW_SHIP_SHARES.reactor)
	assert_almost_eq(ShipFit.reactor_signature_factor(6000.0, reference, reference), 1.0, 0.0001, "A reference ship's own reactor")
	assert_almost_eq(ShipFit.reactor_signature_factor(6000.0, reference, reference * 0.5), 1.0 - Constants.SIG_REACTOR_SHARE * 0.5, 0.0001, "Half the power: quieter")
	assert_gt(ShipFit.reactor_signature_factor(6000.0, reference, reference * 2.0), 1.0, "Power cells on top: louder")
	assert_eq(ShipFit.reactor_signature_factor(6000.0, 0.0, 0.0), 1.0, "No reactor law: as it is")


func test_a_thermal_shroud_cuts_signature_and_draws_power():
	TemplateDatabase.assets_modules["m_shroud"] = _module("m_shroud", 75, 300.0, {"shroud_mass": 300.0})
	ship.power_regen = 10.0
	var base_stats: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": []})
	var stats: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": ["m_shroud"]})
	var expected_cut: float = ShipFit.shroud_share(300.0, 6000.0)
	assert_almost_eq(stats.shroud_reduction, expected_cut, 0.0001)
	assert_almost_eq(stats.signature, base_stats.signature * (1.0 - expected_cut), 0.1)
	assert_almost_eq(stats.power_regen, 10.0 - 300.0 * Constants.LAW_SHROUD_POWER_PER_KG, 0.0001, "Active: it runs off the reactor")


func test_a_thermal_shroud_hides_more_of_a_small_hull():
	assert_almost_eq(ShipFit.shroud_share(300.0, 6000.0), Constants.LAW_SHROUD_SHARE, 0.001, "5% of the hull's mass: the reference share")
	assert_lt(ShipFit.shroud_share(300.0, 24000.0), ShipFit.shroud_share(300.0, 6000.0), "The same shroud hides less of a bigger ship")
	assert_eq(ShipFit.shroud_share(5000.0, 6000.0), Constants.LAW_SHROUD_MAX, "and never all of it")
	assert_eq(ShipFit.shroud_share(0.0, 6000.0), 0.0)


func test_the_home_port_sells_its_goods_and_fuel_not_ore():
	_with_ships_and_cargo()
	for id in ["commodity_biotech", "commodity_tech", "commodity_fuel", "commodity_ore"]:
		var item = CommodityTemplate.new()
		item.template_id = id
		item.base_value = 50
		TemplateDatabase.assets_commodities[id] = item
	GameState.home_location_id = "station_elace_home"
	GameState.player_docked_at = "station_elace_home"
	assert_eq(Fitting.cargo_stock(), ["commodity_fuel"],
		"Elace's free port: sells fuel for jumps (as travellers buy it); no ore, which comes from the rocks")


func test_stacked_sensors_and_shrouds_have_diminishing_returns():
	assert_almost_eq(ShipFit.stacked_sum([1.0, 0.5], 0.6), 1.0 + 0.5 * 0.6, 0.0001)
	TemplateDatabase.assets_modules["m_sensor"] = _module("m_sensor", 50, 250.0, {"sensor_strength": 1.25})
	TemplateDatabase.assets_modules["m_shroud"] = _module("m_shroud", 75, 300.0, {"shroud_mass": 300.0})
	var one_sensor: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": ["m_sensor"]})
	var two_sensors: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": ["m_sensor", "m_sensor"]})
	assert_almost_eq(one_sensor.sensor_strength, ship.sensor_strength + 1.25, 0.0001, "Single sensor unchanged")
	assert_almost_eq(two_sensors.sensor_strength, ship.sensor_strength + 1.25 * (1.0 + Constants.MODULE_STACK_DECAY), 0.0001, "Second sensor scaled by MODULE_STACK_DECAY")
	var one_shroud: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": ["m_shroud"]})
	var two_shrouds: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": ["m_shroud", "m_shroud"]})
	assert_almost_eq(two_shrouds.shroud_reduction, ShipFit.shroud_share(300.0 * (1.0 + Constants.MODULE_STACK_DECAY), 6000.0), 0.0001, "Second shroud mass scaled by MODULE_STACK_DECAY")
	assert_gt(two_shrouds.shroud_reduction, one_shroud.shroud_reduction)
	assert_lt(two_shrouds.shroud_reduction, ShipFit.shroud_share(600.0, 6000.0), "Stacked shrouds hide less than linear sum")


func test_home_port_restocks_all_ammo_and_decoys_in_one_dock():
	_with_ships_and_cargo()
	var gun = ShipLaws.build_weapon_template("cannon", PartCatalog.genes("cannon", 1), 1, "t_cannon")
	var launcher = ShipLaws.build_weapon_template("missile", PartCatalog.genes("missile", 1), 1, "t_missile")
	TemplateDatabase.utility_tools["t_cannon"] = gun
	TemplateDatabase.utility_tools["t_missile"] = launcher
	TemplateDatabase.assets_modules["m_decoy"] = _module("m_decoy", 50, 100.0, {"decoy_charges": 2})
	ship.tool_slots_small = 2
	ship.module_slots = 2
	var body = load("res://src/core/agents/agent.gd").new()
	body.ship_template = ship
	body.agent_type = "player"
	add_child_autofree(body)
	var tools = body.get_node_or_null("ToolController")
	if tools == null:
		tools = load("res://src/core/agents/components/tool_controller.gd").new()
		tools.name = "ToolController"
		body.add_child(tools)
	body.apply_fit({"tools": ["t_cannon", "t_missile"], "modules": ["m_decoy"]})
	tools._set_ammo(0, 10)
	tools._set_ammo(1, 0)
	body.decoys = 0
	GameState.player_decoys = 0
	GameState.player_bank = 100000
	var loc := "test_full_haven"
	var HomePort = load("res://src/core/systems/home_port.gd")
	var res: Dictionary = HomePort.service(body, loc)
	assert_eq(tools.get_ammo(0), tools.get_capacity(0), "Cannon refilled in one dock")
	assert_eq(tools.get_ammo(1), tools.get_capacity(1), "Missile rack refilled in one dock")
	assert_eq(body.decoys, body.get_decoy_capacity(), "Decoys refilled in one dock")
	assert_eq(GameState.player_decoys, body.decoys, "GameState.player_decoys synced")
	assert_gt(res.rounds, 0)
	assert_eq(res.decoys, 2)


func test_unified_consumables_reduce_mass_and_restock_pd_ammo():
	_with_ships_and_cargo()
	var saved_pd: int = GameState.player_pd_ammo
	var saved_bank: int = GameState.player_bank
	TemplateDatabase.assets_modules["m_pd_test"] = _module("m_pd_test", 500, 250.0, {"pd_damage": 8.0, "pd_ammo": 60})
	ship.tool_slots_small = 2
	ship.module_slots = 2
	var body = load("res://src/core/agents/agent.gd").new()
	body.ship_template = ship
	body.agent_type = "player"
	add_child_autofree(body)
	body.apply_fit({"tools": [], "modules": ["m_pd_test"]})
	var full_mass: float = body.mass
	body.pd_ammo = 40
	body._update_mass()
	assert_almost_eq(body.mass, full_mass - 20.0 * Constants.LAW_PD_ROUND_MASS, 0.01, "Spent PD ammo deducted from mass")
	assert_almost_eq(body.spent_charge_mass(), 20.0 * Constants.LAW_PD_ROUND_MASS, 0.01, "spent_charge_mass reports PD deficit")
	GameState.player_bank = 10000
	var HomePort = load("res://src/core/systems/home_port.gd")
	var res: Dictionary = HomePort.service(body, "test_full_haven")
	assert_eq(body.pd_ammo, 60, "PD ammo restocked by HomePort.service")
	assert_eq(GameState.player_pd_ammo, 60, "GameState.player_pd_ammo synced")
	assert_eq(res.rounds, 20, "PD rounds counted in rearm result")
	assert_gt(res.ammo_cost, 0, "PD rounds charged from bank")
	GameState.player_pd_ammo = saved_pd
	GameState.player_bank = saved_bank
	TemplateDatabase.assets_modules.erase("m_pd_test")


func test_store_tabs_match_hull_slots_tools_and_modules():
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	assert_eq(window.STORE_TABS, ["ships", "tools", "modules", "cargo"])
	var harpoon := UtilityToolTemplate.new()
	harpoon.template_id = "preset_harpoon"
	harpoon.tool_type = "harpoon"
	harpoon.mount_size = "small"
	TemplateDatabase.utility_tools["preset_harpoon"] = harpoon
	var tool_groups: Array = window.store_groups(true)
	var tool_kinds := []
	for g in tool_groups:
		tool_kinds.append(g[0])
	assert_true("laser" in tool_kinds, "Tools tab includes lasers")
	assert_true("harpoon" in tool_kinds, "Tools tab includes harpoon")
	var mod_groups: Array = window.store_groups(false)
	var mod_kinds := []
	for g in mod_groups:
		mod_kinds.append(g[0])
	assert_false("harpoon" in mod_kinds, "Modules tab excludes tools")
	assert_false("laser" in mod_kinds, "Modules tab excludes lasers")
	assert_false(mod_kinds.empty(), "Modules tab includes modules")


func test_ship_cargo_fit_unfit_storage_transfer_and_market_isolation():
	_with_ships_and_cargo()
	var body = _player_ship()
	body.cargo_capacity = 5
	body.add_cargo(Constants.FUEL_COMMODITY, 1)
	GameState.player_docked_at = GameState.home_location_id
	GameState.player_bank = 1000

	assert_eq(Fitting.buy_part_to_cargo(body, "preset_laser_light"), "", "Buys part directly into ship cargo")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 1)
	assert_eq(GameState.player_bank, 900)

	var sold: Dictionary = Market.sell_hold(body, GameState.home_location_id)
	assert_eq(sold.units, 0, "SELL HOLD ignores equipment parts and fuel in ship cargo")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 1, "Equipment part remains in ship cargo")

	assert_eq(Fitting.fit_from_cargo(body, "preset_laser_light"), "", "Fits part from ship cargo")
	assert_eq(body.fit.tools[0], "preset_laser_light")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 0)

	assert_eq(Fitting.unfit_to_cargo(body, "tools", 0), "", "Unfits part back into ship cargo")
	assert_eq(body.fit.tools[0], "")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 1)

	assert_eq(Fitting.move_to_storage(body, "preset_laser_light", 1), "", "Moves part from ship cargo to station storage")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 0)
	assert_eq(int(GameState.player_storage.get("preset_laser_light", 0)), 1)

	assert_eq(Fitting.move_from_storage(body, "preset_laser_light", 1), "", "Moves part from station storage back to ship cargo")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 1)
	assert_eq(int(GameState.player_storage.get("preset_laser_light", 0)), 0)

	assert_eq(Fitting.sell_part_from_cargo(body, "preset_laser_light"), "", "Sells part from ship cargo")
	assert_eq(int(body.cargo.get("preset_laser_light", 0)), 0)
	assert_gt(GameState.player_bank, 900)


# The hull preview's viewport renders only while it is seen: off on another tab or with the window
# closed, on in the ships tab.
func test_the_hull_preview_renders_only_while_seen():
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	var preview = window.get_node("Panel/Overflow/Layout/Body/TradeView/Split/YourSide/HullPreview")
	var viewport: Viewport = preview.get_node("Viewport")
	assert_false(window.visible)
	assert_eq(viewport.render_target_update_mode, Viewport.UPDATE_DISABLED, "Window closed: not rendered")
	window.visible = true
	window._trade_view.visible = true
	preview.visible = false
	assert_eq(viewport.render_target_update_mode, Viewport.UPDATE_DISABLED, "Another tab: not rendered")
	preview.visible = true
	assert_eq(viewport.render_target_update_mode, Viewport.UPDATE_ALWAYS, "Ships tab: rendered")
	window.visible = false
	assert_eq(viewport.render_target_update_mode, Viewport.UPDATE_DISABLED, "and not once the window closes.")


func test_repair_kits_and_lance_accel_and_variant_niche():
	TemplateDatabase.assets_modules["m_rep"] = _module("m_rep", 100, 300.0, {"repair_rate": 5.0, "repair_kits": 4})
	TemplateDatabase.assets_modules["m_acc"] = _module("m_acc", 100, 300.0, {"lance_accel": 0.5, "lance_accel_mass": 300.0})
	ship.power_regen = 10.0
	var stats: Dictionary = ShipFit.compute_stats(ship, {"tools": [], "modules": ["m_rep", "m_acc"]})
	assert_eq(int(stats.repair_kits), 4)
	assert_almost_eq(stats.lance_accel, 0.5, 0.001)
	assert_almost_eq(stats.power_regen, 10.0 - 300.0 * Constants.LAW_LANCE_ACCEL_POWER_PER_KG, 0.001)
	var GenomeScript = load("res://src/core/evolution/genome.gd")
	var g := {"model": "tiger", "variant": "recon", "job": "patrol", "ship": {"size": 2.0}, "tools": [], "modules": []}
	assert_string_contains(GenomeScript.niche(g), "tiger-recon:patrol")


func test_home_shipyard_only_sells_its_factions_hulls_and_excludes_xenohive():
	_saved["presets"] = TemplateDatabase.presets
	var xeno = ShipTemplate.new()
	xeno.template_id = "preset_ship_archetype_xeno_drone"
	var condor = ShipTemplate.new()
	condor.template_id = "preset_ship_archetype_condor"
	var hornet = ShipTemplate.new()
	hornet.template_id = "preset_ship_archetype_hornet"
	var tiger = ShipTemplate.new()
	tiger.template_id = "preset_ship_archetype_tiger"
	TemplateDatabase.presets = {
		"preset_ship_archetype_xeno_drone": xeno,
		"preset_ship_archetype_condor": condor,
		"preset_ship_archetype_hornet": hornet,
		"preset_ship_archetype_tiger": tiger,
	}
	assert_does_not_have(Fitting.ship_catalog(), "preset_ship_archetype_xeno_drone", "Xenohive hulls excluded even at synthetic home")
	assert_has(Fitting.ship_catalog(), "preset_ship_archetype_condor")

	GameState.home_location_id = "station_elace_home"
	GameState.player_docked_at = "station_elace_home"
	var home_ships: Array = Fitting.ship_catalog()
	assert_has(home_ships, "preset_ship_archetype_hornet", "Home shipyard sells Freeport's Hornet")
	assert_has(home_ships, "preset_ship_archetype_tiger", "Home shipyard sells Freeport's Tiger")
	assert_does_not_have(home_ships, "preset_ship_archetype_condor", "Home shipyard does not sell non-Freeport Condor")
	assert_does_not_have(home_ships, "preset_ship_archetype_xeno_drone", "Home shipyard excludes Xenohive hulls")


func test_inventory_value_counts_fuel_parts_and_commodities():
	_with_ships_and_cargo()
	var fuel := CommodityTemplate.new()
	fuel.template_id = Constants.FUEL_COMMODITY
	fuel.commodity_name = "Fuel"
	fuel.base_value = 25.0
	TemplateDatabase.assets_commodities[Constants.FUEL_COMMODITY] = fuel
	var stock := {
		Constants.FUEL_COMMODITY: 2,
		"c_fuel": 3,
		"preset_laser_light": 1,
		"preset_plating_heavy": 1,
	}
	# 2*25 + 3*25 + 1*100 + 1*120 = 345 (only what's in `stock`).
	assert_eq(Fitting.inventory_value(stock), 345)


func test_sell_storage_commodity():
	_with_ships_and_cargo()
	GameState.player_bank = 100
	GameState.player_storage["c_fuel"] = 4
	GameState.player_docked_at = "elsewhere"
	assert_ne(Fitting.sell_storage_commodity("c_fuel", 1), "", "Cannot sell from storage away from home")
	assert_eq(int(GameState.player_storage.get("c_fuel", 0)), 4)

	GameState.player_docked_at = GameState.home_location_id
	var unit_price: int = Fitting.cargo_sale_price("c_fuel")
	assert_true(unit_price > 0)
	assert_eq(Fitting.sell_storage_commodity("c_fuel", 1), "")
	assert_eq(int(GameState.player_storage.get("c_fuel", 0)), 3)
	assert_eq(GameState.player_bank, 100 + unit_price)
	assert_eq(Fitting.sell_storage_commodity("c_fuel", -1), "")
	assert_false(GameState.player_storage.has("c_fuel"))
	assert_eq(GameState.player_bank, 100 + unit_price * 4)


func test_trade_commodities_excludes_parts_and_lists_storage():
	_with_ships_and_cargo()
	var body = _player_ship()
	body.cargo_capacity = 20
	body.add_cargo("preset_laser_light", 1)
	GameState.player_storage["c_fuel"] = 2
	GameState.player_docked_at = GameState.home_location_id
	GlobalRefs.player_agent_body = body
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	window.open()
	window.show_view(window.TRADE)
	window._on_tab("cargo")
	var names: Array = []
	for child in window._your_list.get_children():
		if child.has_node("Row/Text/Name"):
			names.append(child.get_node("Row/Text/Name").text)
	var joined: String = PoolStringArray(names).join("\n")
	assert_false(Fitting.part_name("preset_laser_light").to_upper() in joined, "Tools must not appear in TRADE > COMMODITIES")
	assert_true(Fitting.part_name("c_fuel").to_upper() in joined, "Stored commodity should be listed for sale from station storage")
	GameState.player_docked_at = ""
	GlobalRefs.player_agent_body = null


func test_describe_ship_uses_optimal_loadout_and_omits_behavior():
	_with_ships_and_cargo()
	if not _saved.has("presets"):
		_saved["presets"] = TemplateDatabase.presets
	if not _saved.has("preset_agents"):
		_saved["preset_agents"] = TemplateDatabase.preset_agents
	var preset := ShipTemplate.new()
	preset.template_id = "preset_ship_test"
	preset.equipped_tools = ["preset_laser_light"]
	preset.equipped_modules = ["preset_plating_heavy"]
	var agent := AgentTemplate.new()
	agent.role = "trader"
	agent.temperament = "cautious"
	TemplateDatabase.presets = {"preset_ship_test": preset}
	TemplateDatabase.preset_agents = {"preset_ship_test": agent}
	var FittingWindowScript = load("res://src/core/ui/fitting_window/fitting_window.gd")
	var desc: String = FittingWindowScript.describe_ship("preset_ship_test")
	assert_true(desc.begins_with("Optimal loadout:"), "Preset ship description uses Optimal loadout: -> " + desc)
	assert_false("TRADER" in desc.to_upper(), "Behavior/role omitted from ship market card")
	assert_false("CAUTIOUS" in desc.to_upper(), "Temperament omitted from ship market card")


func test_storage_and_market_multi_buttons_sit_inline_in_row():
	_with_ships_and_cargo()
	var body = _player_ship()
	body.cargo_capacity = 20
	body.add_cargo("c_fuel", 3)
	GameState.player_docked_at = GameState.home_location_id
	GlobalRefs.player_agent_body = body
	var window = load("res://scenes/ui/menus/fitting_window.tscn").instance()
	add_child_autofree(window)
	window.open()
	window.show_view(window.STORAGE)
	var row = window._storage_ship_list.get_child(0)
	var hbox: HBoxContainer = row.get_node("Row")
	var button_count := 0
	for child in hbox.get_children():
		assert_false(child is VBoxContainer and child.name != "Text", "Buttons must sit inline in Row, not in a stacked VBoxContainer")
		if child is Button:
			button_count += 1
	assert_eq(button_count, 2, "TO STORAGE and ALL (3) sit side-by-side in the same row")
	GameState.player_docked_at = ""
	GlobalRefs.player_agent_body = null


func test_part_ammo_buy_fit_unfit_preserves_exact_tool_ammo():
	var cannon := UtilityToolTemplate.new()
	cannon.template_id = "t_cannon_ammo"
	cannon.tool_type = "cannon"
	cannon.mount_size = "small"
	cannon.ammo = 60
	cannon.round_value = 8
	cannon.round_mass = 1.0
	cannon.base_value = 977
	cannon.mass = 200.0
	TemplateDatabase.utility_tools["t_cannon_ammo"] = cannon
	ship.equipped_tools = []
	ship.cargo_capacity = 20
	var body = _player_ship()
	var tools = body.get_node("ToolController")
	assert_true(body.add_part_to_cargo("t_cannon_ammo", -1))
	assert_eq_deep(body.cargo_ammo.get("t_cannon_ammo"), [60])
	assert_eq(Fitting.fit_from_cargo(body, "t_cannon_ammo"), "")
	assert_eq(tools.get_ammo(0), 60, "Fitting a full cannon keeps full ammo")
	tools._set_ammo(0, 17)
	assert_eq(Fitting.unfit_to_cargo(body, "tools", 0), "")
	assert_eq_deep(body.cargo_ammo.get("t_cannon_ammo"), [17])
	assert_eq(Fitting.fit_from_cargo(body, "t_cannon_ammo"), "")
	assert_eq(tools.get_ammo(0), 17, "Refitting restores exact remaining rounds without free refill or zeroing")


func test_part_ammo_pooled_modules_conserve_and_prevent_free_refill():
	var pod := _module("m_decoy_pod", 200, 100.0, {"decoy_charges": 4})
	TemplateDatabase.assets_modules["m_decoy_pod"] = pod
	ship.equipped_modules = ["m_decoy_pod", "m_decoy_pod"]
	ship.cargo_capacity = 20
	var body = _player_ship()
	assert_eq(body.get_decoy_capacity(), 8)
	body.decoys = 5
	GameState.player_decoys = 5
	assert_eq(Fitting.unfit_to_cargo(body, "modules", 1), "")
	assert_eq(body.decoys, 4, "Ship keeps as many charges as still fit")
	assert_eq_deep(body.cargo_ammo.get("m_decoy_pod"), [1])
	body.decoys = 0
	GameState.player_decoys = 0
	assert_eq(Fitting.unfit_to_cargo(body, "modules", 0), "")
	assert_eq_deep(body.cargo_ammo.get("m_decoy_pod"), [1, 0])
	assert_eq(Fitting.fit_from_cargo(body, "m_decoy_pod"), "")
	assert_eq(body.decoys, 1, "Refitting pops the fullest module (1), no free refill")
	assert_eq(Fitting.fit_from_cargo(body, "m_decoy_pod"), "")
	assert_eq(body.decoys, 1, "Refitting the empty module adds 0 charges")


func test_part_ammo_mixed_stack_fits_fullest_and_sells_emptiest_prorated():
	var rack := UtilityToolTemplate.new()
	rack.template_id = "t_rack_test"
	rack.tool_type = "missile"
	rack.mount_size = "small"
	rack.ammo = 4
	rack.round_value = 200
	rack.round_mass = 50.0
	rack.base_value = 1000
	rack.mass = 250.0
	TemplateDatabase.utility_tools["t_rack_test"] = rack
	TemplateDatabase.assets_modules["m_decoy_floor"] = _module("m_decoy_floor", 200, 100.0, {"decoy_charges": 4})

	GameState.player_storage = {"t_rack_test": 2}
	GameState.player_storage_ammo = {"t_rack_test": [4, 1]}
	var full_price: int = Fitting.sale_price("t_rack_test", 4)
	var next_price: int = Fitting.next_sale_price_in_storage("t_rack_test")
	assert_lt(next_price, full_price, "Emptiest rack sells for less than a full rack")
	var bank_before: int = GameState.player_bank
	assert_eq(Fitting.sell("t_rack_test"), "")
	assert_eq(GameState.player_bank - bank_before, next_price, "Sale pays the exact pro-rated price")
	assert_eq_deep(GameState.player_storage_ammo.get("t_rack_test"), [4])

	var empty_decoy_price: int = Fitting.sale_price("m_decoy_floor", 0)
	assert_gt(empty_decoy_price, 0, "Empty decoy still retains positive hardware value floor")


func test_part_ammo_move_between_cargo_and_storage_preserves_values():
	var rack := UtilityToolTemplate.new()
	rack.template_id = "t_rack_move"
	rack.tool_type = "missile"
	rack.mount_size = "small"
	rack.ammo = 4
	rack.round_value = 200
	rack.round_mass = 50.0
	rack.base_value = 1000
	rack.mass = 250.0
	TemplateDatabase.utility_tools["t_rack_move"] = rack
	ship.cargo_capacity = 20
	var body = _player_ship()
	assert_true(body.add_part_to_cargo("t_rack_move", 4))
	assert_true(body.add_part_to_cargo("t_rack_move", 1))
	assert_eq(Fitting.move_to_storage(body, "t_rack_move", 1), "")
	assert_eq_deep(body.cargo_ammo.get("t_rack_move"), [4])
	assert_eq_deep(GameState.player_storage_ammo.get("t_rack_move"), [1])
	assert_eq(Fitting.move_from_storage(body, "t_rack_move", 1), "")
	assert_eq_deep(body.cargo_ammo.get("t_rack_move"), [4, 1])


func test_your_ship_view_displays_ammo_when_docked_and_in_cargo():
	var cannon := UtilityToolTemplate.new()
	cannon.template_id = "t_cannon_ui"
	cannon.tool_name = "Test Cannon"
	cannon.tool_type = "cannon"
	cannon.mount_size = "small"
	cannon.ammo = 40
	cannon.round_value = 5
	cannon.round_mass = 1.0
	cannon.base_value = 500
	cannon.mass = 100.0
	TemplateDatabase.utility_tools["t_cannon_ui"] = cannon
	TemplateDatabase.assets_modules["m_decoy_ui"] = _module("m_decoy_ui", 200, 100.0, {"decoy_charges": 4})
	ship.equipped_tools = ["t_cannon_ui"]
	ship.equipped_modules = ["m_decoy_ui"]
	ship.cargo_capacity = 20
	var body = _player_ship()
	var tools = body.get_node("ToolController")
	tools._set_ammo(0, 12)
	body.decoys = 3
	assert_true(body.add_part_to_cargo("t_cannon_ui", 7))
	var view = load("res://scenes/ui/helpers/your_ship_view.tscn").instance()
	add_child_autofree(view)
	view.populate(body, true, false)
	var fitted_text := ""
	for child in view._fitted_list.get_children():
		var d = child.get_node_or_null("Row/Text/Detail")
		if d != null:
			fitted_text += "\n" + d.text
	var cargo_text := ""
	for child in view._cargo_list.get_children():
		var d = child.get_node_or_null("Row/Text/Detail")
		if d != null:
			cargo_text += "\n" + d.text
	assert_string_contains(fitted_text, "12 / 40", "Docked fitted tool shows remaining rounds")
	assert_string_contains(fitted_text, "3 / 4", "Docked fitted decoy shows remaining charges")
	assert_string_contains(cargo_text, "7 / 40", "Cargo part shows remaining rounds")
