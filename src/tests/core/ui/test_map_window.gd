# Tests for the HUD's MAP window (MapWindow): what it shows of the sector (MapItems.sector: what the
# brackets would show, plus belts, fields, hazards, the play area), the sectors and their routes
# (MapItems.global), its view's maths (MapView), its filters, and the HUD button.

extends GutTest

const MainHUDScene = preload("res://scenes/ui/hud/main_hud.tscn")
const MapWindowScene = preload("res://scenes/ui/menus/map_window.tscn")
const MapItems = preload("res://src/core/ui/map_window/map_items.gd")
const MapView = preload("res://src/core/ui/map_window/map_view.gd")
const BeaconScript = preload("res://src/scenes/game_world/sector_layout/beacon.gd")
const HazardScript = preload("res://src/scenes/game_world/sector_layout/hazard.gd")

# Sees everything but what is named Hidden*, faces -z.
const PLAYER_SOURCE = "extends Spatial\nfunc detects(other):\n\treturn not str(other.name).begins_with(\"Hidden\")\n"
const SHIP_SOURCE = "extends Spatial\nvar faction = \"\"\nfunc get_faction_color():\n\treturn Color.white\n"


var _saved_locations: Dictionary = {}
var _saved_commodities: Dictionary = {}


func before_each():
	_saved_locations = TemplateDatabase.locations
	_saved_commodities = TemplateDatabase.assets_commodities


func after_each():
	TemplateDatabase.locations = _saved_locations
	TemplateDatabase.assets_commodities = _saved_commodities
	GlobalRefs.main_hud = null
	GameState.reset_state()
	get_tree().paused = false


func _scripted(source: String) -> Spatial:
	var script := GDScript.new()
	script.source_code = source
	script.reload()
	var node := Spatial.new()
	node.set_script(script)
	return node


func _at(node: Spatial, parent: Node, name: String, x: float, z: float) -> Spatial:
	node.name = name
	parent.add_child(node)
	node.translation = Vector3(x, 0, z)
	return node


func _by_kind(items: Array, kind: String) -> Array:
	var out: Array = []
	for item in items:
		if item.kind == kind:
			out.append(item)
	return out


func test_the_sector_map_shows_what_the_brackets_would_and_the_geography():
	var zone := Spatial.new()
	add_child_autofree(zone)
	var player: Spatial = _at(_scripted(PLAYER_SOURCE), zone, "Player", 100, 200)
	var seen: Spatial = _at(_scripted(SHIP_SOURCE), zone, "Trader", 1000, 0)
	var hidden: Spatial = _at(_scripted(SHIP_SOURCE), zone, "HiddenRaider", -1000, 0)
	var station: Spatial = _at(Spatial.new(), zone, "Station", 0, 5000)
	station.add_to_group("dockable_station")
	var belt: Spatial = _at(Spatial.new(), zone, "Belt", 20000, 0)
	var rocks: Array = []
	for index in range(3):
		var rock: Spatial = _at(Spatial.new(), belt, "Rock%d" % index, 0, 300 * (index + 1))  # The farthest 900 m out
		rock.add_to_group("asteroid")
		rocks.append(rock)
	var field = _at(BeaconScript.new(), zone, "Field", -8000, 0)
	field.kind = "field"
	field.radius = 1500.0
	var hazard = _at(HazardScript.new(), zone, "Hazard", 0, 0)
	var targets: Array = [player, seen, hidden, station, field] + rocks
	var items: Array = MapItems.sector(zone, targets, player, null, 30000.0)
	var ships: Array = _by_kind(items, "ship")
	assert_eq(ships.size(), 1, "Only the ship the player detects is on the map, as only its bracket shows")
	assert_true(ships[0].ref == seen, "the one it sees")
	assert_eq(ships[0].at, Vector2(1000, 0), "Top-down: x across, z down")
	assert_eq(_by_kind(items, "station").size(), 1)
	assert_eq(_by_kind(items, "rock").size(), 3, "Each rock is a dot")
	var belts: Array = _by_kind(items, "belt")
	assert_eq(belts.size(), 2, "The belt's rocks make a circle, and the field beacon its ring")
	for item in belts:
		if item.ref == belt:
			assert_almost_eq(item.radius, 900.0, 0.01, "out to its farthest rock")
		else:
			assert_eq(item.ref, field)
			assert_eq(item.radius, 1500.0, "the field as its beacon covers it")
	assert_eq(_by_kind(items, "hazard").size(), 1)
	assert_eq(_by_kind(items, "hazard")[0].radius, hazard.radius)
	assert_eq(_by_kind(items, "area")[0].radius, 30000.0, "The play area")
	var me: Array = _by_kind(items, "player")
	assert_eq(me.size(), 1, "The player is drawn once, as the player")
	assert_eq(me[0].at, Vector2(100, 200))
	assert_eq(me[0].heading, Vector2(0, -1), "facing -z: up the map")


func _location(name: String, x: float, z: float, connections: Array) -> LocationTemplate:
	var location := LocationTemplate.new()
	location.location_name = name
	location.global_position = Vector3(x, 0, z)
	location.connections = PoolStringArray(connections)
	return location


func test_the_global_map_shows_the_sectors_and_each_route_once():
	var locations := {
		"sector_elace": _location("Elace", 0, 0, ["sector_vidr", "sector_cob"]),
		"sector_vidr": _location("Vidr", -100000, 0, ["sector_elace"]),
		"sector_cob": _location("Cob", 50000, 90000, []),  # One way
		Constants.EVO_SECTOR_ID: _location("Arena", 0, 0, []),
	}
	var known: Dictionary = MapItems.global(locations, "sector_elace")
	var ids: Array = []
	for item in known.sectors:
		ids.append(item.ref)
		if item.ref == "sector_elace":
			assert_true(item.here, "Where the player is")
	assert_has(ids, "sector_elace")
	assert_does_not_have(ids, Constants.EVO_SECTOR_ID, "Evolution's sector is not the player's to see")
	var pairs := {}
	for route in known.routes:
		assert_has(ids, route[0])
		assert_has(ids, route[1])
		var key: String = PoolStringArray([route[0], route[1]] if route[0] < route[1] else [route[1], route[0]]).join("|")
		assert_false(pairs.has(key), "A route both ways is one line: " + key)
		pairs[key] = true
	assert_eq(known.routes.size(), 2, "Elace-Vidr (both ways) and Elace-Cob")


func _button(pressed: bool, at: Vector2) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = BUTTON_LEFT
	event.pressed = pressed
	event.position = at
	return event


func _motion(at: Vector2, relative: Vector2) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.relative = relative
	return event


func test_the_view_converts_zooms_about_a_point_and_picks():
	var view = MapView.new()
	add_child_autofree(view)
	view.rect_size = Vector2(800, 600)
	view.metres_per_px = 10.0
	view.centre = Vector2(1000, 0)
	assert_eq(view.to_px(Vector2(1000, 0)), Vector2(400, 300), "The centre is the middle")
	assert_eq(view.to_metres(view.to_px(Vector2(3000, -500))), Vector2(3000, -500))
	var pivot := Vector2(600, 100)
	var under: Vector2 = view.to_metres(pivot)
	view.zoom(2.0, pivot)
	assert_eq(view.metres_per_px, 5.0)
	assert_true(view.to_metres(pivot).distance_to(under) < 0.01, "What is under the pointer stays there")
	view.set_items([{"filter": "ships", "kind": "ship", "at": view.to_metres(Vector2(410, 300)), "radius": 0.0, "ref": "a"},
		{"filter": "planets", "kind": "planet", "at": view.to_metres(Vector2(100, 100)), "radius": 200.0, "ref": "b"}])
	assert_eq(view.item_at(Vector2(400, 300)).ref, "a", "A tap picks what is near")
	assert_eq(view.item_at(Vector2(130, 100)).ref, "b", "or inside a planet")
	assert_true(view.item_at(Vector2(700, 500)).empty(), "and nothing far from all")
	view.shown = {"ships": false}
	assert_true(view.item_at(Vector2(400, 300)).empty(), "A hidden kind is not picked")
	view.shown = {}
	view._gui_input(_button(true, Vector2(405, 300)))
	view._gui_input(_button(false, Vector2(405, 300)))
	assert_eq(view.selected.get("ref"), "a", "A press and release where it is picks it")
	var before: Vector2 = view.centre
	view._gui_input(_button(true, Vector2(200, 200)))
	view._gui_input(_motion(Vector2(260, 200), Vector2(60, 0)))
	view._gui_input(_button(false, Vector2(260, 200)))
	assert_eq(view.centre, before - Vector2(60, 0) * view.metres_per_px, "A drag moves the map with the pointer, once")
	assert_eq(view.selected.get("ref"), "a", "and picks nothing")
	assert_eq(MapView.nice_step(130.0), 200.0)
	assert_eq(MapView.nice_step(4100.0), 5000.0)
	assert_eq(MapView.distance_text(20000.0), "20 KM")
	assert_eq(MapView.distance_text(1500.0), "1.5 KM")
	assert_eq(MapView.distance_text(800.0), "800 M")
	assert_eq(MapView.units_text(200000.0), "200 UNITS", "The global map's distances")
	assert_eq(MapView.units_text(1000.0), "1 UNIT")
	assert_eq(MapView.units_text(2500.0), "2.5 UNITS")


func test_the_filters_hide_a_kind_and_are_kept():
	var window = MapWindowScene.instance()
	add_child_autofree(window)
	window.open()
	var button: Button = window.get_node("Panel/Overflow/Layout/Body/Side/Filters/List/Filter_ships")
	assert_eq(button.text, "SHIPS: ON")
	button.emit_signal("pressed")
	button = window.get_node("Panel/Overflow/Layout/Body/Side/Filters/List/Filter_ships")
	assert_eq(button.text, "SHIPS: OFF", "A filter flips")
	assert_false(window._view.is_shown({"filter": "ships"}), "and the map hides that kind")
	window.show_tab(window.GLOBAL)
	assert_true(window.get_node("Panel/Overflow/Layout/Body/Side/Filters/List").has_node("Filter_routes"), "Each tab has its own filters")
	window.show_tab(window.SECTOR)
	assert_false(window._view.is_shown({"filter": "ships"}), "and they are kept from tab to tab")
	window.close()


func test_the_hud_map_button_opens_and_closes_the_map():
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var button = hud.get_node("ScreenControls/CenterRightZone/ButtonMap")
	assert_true(button.visible, "MAP is beside PILOT and SHIP")
	button.emit_signal("pressed")
	assert_true(hud.map_window.visible, "MAP opens the map")
	assert_true(get_tree().paused, "and pauses the game")
	hud.map_window.get_node("Panel/Overflow/Layout/Tabs/TabGlobal").emit_signal("pressed")
	assert_eq(hud.map_window.tab, "global", "GLOBAL shows the sectors")
	assert_true(hud.map_window._view.units, "in UNITS")
	button.emit_signal("pressed")
	assert_false(hud.map_window.visible, "Pressed again, it shuts")
	assert_false(get_tree().paused, "and the game goes on.")


func test_global_map_adjacent_travel_button_and_sequence():
	var prev_sector: String = GameState.current_sector_id
	var saved_locations: Dictionary = TemplateDatabase.locations.duplicate()
	TemplateDatabase.locations["sector_elace"] = load("res://database/locations/sector_elace.tres")
	TemplateDatabase.locations["sector_vidr"] = load("res://database/locations/sector_vidr.tres")
	var sector_id: String = "sector_elace"
	var connections: Array = TemplateDatabase.get_sector_connections(sector_id)
	assert_false(connections.empty(), "sector_elace should have connections")
	GameState.current_sector_id = sector_id
	var adjacent_id: String = str(connections[0])
	TemplateDatabase.locations[adjacent_id] = load("res://database/locations/%s.tres" % adjacent_id)

	var map = preload("res://scenes/ui/menus/map_window.tscn").instance()
	add_child_autofree(map)
	yield(get_tree(), "idle_frame")
	map.open()
	map.show_tab(map.GLOBAL)

	var current_item: Dictionary = {}
	var adjacent_item: Dictionary = {}
	for it in map._view.items:
		if str(it.ref) == sector_id:
			current_item = it
		elif str(it.ref) == adjacent_id:
			adjacent_item = it
	assert_false(current_item.empty(), "Current sector item should be in global map")
	assert_false(adjacent_item.empty(), "Adjacent sector item should be in global map")

	map._on_picked(current_item)
	assert_false(map._travel.visible, "Current sector should not show TRAVEL")

	map._view.selected = adjacent_item
	map._on_picked(adjacent_item)
	assert_true(map._travel.visible, "Adjacent sector should show TRAVEL")

	watch_signals(EventBus)
	map.travel_picked()
	assert_false(map.visible, "TRAVEL closes the map window")
	assert_signal_emitted(EventBus, "player_target_selection_requested")
	assert_signal_emitted(EventBus, "player_dock_pressed")
	GameState.current_sector_id = prev_sector
	TemplateDatabase.locations = saved_locations


func test_map_radio_tab_displays_history():
	var map = preload("res://scenes/ui/menus/map_window.tscn").instance()
	add_child_autofree(map)
	yield(get_tree(), "idle_frame")
	map._radio_source_override = ["00:05 Alpha-1: Copy", "00:12 Bravo-2: Bandits"]
	map.show_tab(map.RADIO)
	assert_true(map._radio_panel.visible, "RADIO tab shows radio panel")
	assert_false(map._view.visible, "RADIO tab hides map view")
	assert_true(map._radio_log_label.visible, "Radio log label is visible")
	assert_eq(map._radio_log_label.text, "00:12 Bravo-2: Bandits\n00:05 Alpha-1: Copy", "Radio log lists newest entries first")


func test_trade_routes_view_builds_and_filters_rows():
	var saved_commodities: Dictionary = TemplateDatabase.assets_commodities.duplicate()
	var dir := Directory.new()
	if dir.open("res://database/commodities") == OK:
		dir.list_dir_begin(true, true)
		var fn: String = dir.get_next()
		while fn != "":
			if fn.ends_with(".tres"):
				var res = load("res://database/commodities".plus_file(fn))
				if res != null and res.get("template_id") != "":
					TemplateDatabase.assets_commodities[res.template_id] = res
			fn = dir.get_next()
	var TradeRoutesView = preload("res://src/core/ui/helpers/trade_routes_view.gd")
	var all_rows: Array = TradeRoutesView.build_rows()
	assert_true(all_rows.size() > 0, "TradeRoutesView should find station commodity rows")
	if GameState.current_sector_id != Constants.EVO_SECTOR_ID:
		for row in all_rows:
			assert_ne(row.sector_id, Constants.EVO_SECTOR_ID, "Arena should be excluded from Trades list")
	for row in all_rows:
		assert_ne(row.station_name, row.station_id, "Station display string should be used instead of ID slug: " + row.station_id)
	var first: Dictionary = all_rows[0]
	for key in ["commodity_id", "buy", "sell", "sector_id", "station_id", "standing_word"]:
		assert_true(first.has(key), "Row should include " + key)

	var filtered: Array = TradeRoutesView.build_rows(first.sector_id, first.commodity_id, false)
	assert_true(filtered.size() > 0, "Filtered query should match at least the seed row")
	for row in filtered:
		assert_eq(row.sector_id, first.sector_id)
		assert_eq(row.commodity_id, first.commodity_id)

	var hostile_faction: String = ""
	for row in all_rows:
		if row.faction_id != "" and TemplateDatabase.factions.has(row.faction_id) and not TemplateDatabase.factions[row.faction_id].get("no_standing", false):
			hostile_faction = row.faction_id
			break
	assert_ne(hostile_faction, "", "Expected a standing faction in trade routes")
	if hostile_faction != "":
		var had_prev: bool = GameState.player_standing.has(hostile_faction)
		var prev_val = GameState.player_standing.get(hostile_faction, 0.0)
		GameState.player_standing[hostile_faction] = -1.0
		var welcome_rows: Array = TradeRoutesView.build_rows("", "", true)
		for row in welcome_rows:
			assert_ne(row.faction_id, hostile_faction, "Dockable-only filter should exclude hostile factions")
		if had_prev:
			GameState.player_standing[hostile_faction] = prev_val
		else:
			GameState.player_standing.erase(hostile_faction)

	var view = TradeRoutesView.new()
	add_child_autofree(view)
	view.refresh()
	assert_false(view._reset_btn.visible, "Reset button hidden when no filters are active")
	view.sector_filter = first.sector_id
	view.welcome_only = true
	view._on_sort_pressed("buy")
	assert_true(view._reset_btn.visible, "Reset button visible when filters are active")
	assert_eq(view.sort_col, "buy")
	assert_true(view.sort_asc, "Buy defaults to ascending (cheapest first)")
	view._on_sort_pressed("sell")
	assert_eq(view.sort_col, "sell")
	assert_false(view.sort_asc, "Sell defaults to descending (highest first)")
	view._reset_filters()
	assert_eq(view.sector_filter, "")
	assert_eq(view.commodity_filter, "")
	assert_false(view.welcome_only)
	assert_false(view._reset_btn.visible)

	TemplateDatabase.assets_commodities = saved_commodities


func test_sector_map_side_projection_and_toggle():
	var MapItems = load("res://src/core/ui/map_window/map_items.gd")
	var zone := Spatial.new()
	add_child_autofree(zone)
	var rock := StaticBody.new()
	rock.add_to_group("asteroid")
	rock.transform.origin = Vector3(1000, 2000, 3000)
	zone.add_child(rock)

	var top_items: Array = MapItems.sector(zone, [rock], null, null, INF, false)
	assert_eq(top_items.size(), 1)
	assert_eq(top_items[0].at, Vector2(1000, 3000), "Top projection maps (x, z)")

	var side_items: Array = MapItems.sector(zone, [rock], null, null, INF, true)
	assert_eq(side_items.size(), 1)
	assert_eq(side_items[0].at, Vector2(1000, -2000), "Side projection maps (x, -y) so +y is up")

	var map = load("res://scenes/ui/menus/map_window.tscn").instance()
	add_child_autofree(map)
	map.show_tab(map.SECTOR)
	var btn: Button = map.get_node("Panel/Overflow/Layout/Body/Side/ButtonProjection")
	assert_true(btn.visible, "Projection toggle visible on SECTOR tab")
	assert_eq(btn.text, "VIEW: TOP")
	assert_false(map.side_view)
	map.toggle_projection()
	assert_true(map.side_view)
	assert_eq(btn.text, "VIEW: SIDE")
	map.show_tab(map.GLOBAL)
	assert_false(btn.visible, "Projection toggle hidden on GLOBAL tab")


func test_map_describe_uses_true_3d_distance_in_both_top_and_side_views():
	var MapItems = load("res://src/core/ui/map_window/map_items.gd")
	var zone := Spatial.new()
	add_child_autofree(zone)
	var player := Spatial.new()
	player.transform.origin = Vector3.ZERO
	zone.add_child(player)
	var rock := StaticBody.new()
	rock.add_to_group("asteroid")
	rock.transform.origin = Vector3(3000, 4000, 12000)  # 3D dist = sqrt(3^2+4^2+12^2) = 13 KM
	zone.add_child(rock)

	var map = load("res://scenes/ui/menus/map_window.tscn").instance()
	add_child_autofree(map)
	for side in [false, true]:
		var items: Array = MapItems.sector(zone, [rock], player, null, INF, side)
		map._view.items = items
		var desc: String = map.describe(items[0])
		assert_string_contains(desc, "13 KM", "Map reports true 3D distance (side=%s)" % str(side))

	var saved_locations: Dictionary = TemplateDatabase.locations
	var saved_sector: String = GameState.current_sector_id
	var loc_a := LocationTemplate.new()
	loc_a.location_name = "Origin"
	loc_a.global_position = Vector3.ZERO
	var loc_b := LocationTemplate.new()
	loc_b.location_name = "High"
	loc_b.global_position = Vector3(3000, 4000, 12000)  # 3D dist = 13000 = 13 UNITS
	loc_b.connections = []
	TemplateDatabase.locations = {"sec_a": loc_a, "sec_b": loc_b}
	GameState.current_sector_id = "sec_a"
	var global_data: Dictionary = MapItems.global(TemplateDatabase.locations, "sec_a")
	for sec in global_data.sectors:
		if sec.ref == "sec_b":
			assert_string_contains(map.describe(sec), "13 UNITS", "Global map reports true 3D distance across y")
	TemplateDatabase.locations = saved_locations
	GameState.current_sector_id = saved_sector
