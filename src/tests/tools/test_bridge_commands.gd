# Tests for BridgeCommands (tools/devtool/bridge_commands.gd): what the development tool asks of
# Godot. Writes go to copies under user://, never to the project's files.

extends GutTest

const SectorMaker = preload("res://tools/devtool/sector_maker.gd")
const BridgeCommands = preload("res://tools/devtool/bridge_commands.gd")
const FACTION = "res://database/factions/verdant.tres"
const COPY = "user://test_bridge_faction.tres"

var commands = null


func before_each():
	commands = BridgeCommands.new()


func after_each():
	Directory.new().remove(COPY)


func _ok(reply: Dictionary):
	assert_true(reply.ok, str(reply.get("error", "")))
	return reply.get("result")


func test_unknown_commands_are_errors():
	var reply: Dictionary = commands.handle("nope", {})
	assert_false(reply.ok)
	assert_string_contains(reply.error, "nope")


func test_ping():
	assert_string_contains(_ok(commands.handle("ping", {})).godot, "3.6")


func test_schema_lists_fields_with_types_and_comments():
	var schema: Dictionary = _ok(commands.handle("schema", {"path": FACTION}))
	assert_eq(schema["class"], "FactionTemplate")
	var by_name := {}
	for field in schema.fields:
		by_name[field.name] = field
	assert_true(by_name.has("template_id"), "Base script's fields too")
	assert_eq(by_name.color.type, "Color")
	assert_eq(by_name.starting_standing.type, "float")
	assert_string_contains(by_name.color.comment, "HUD", "The comment after the field")
	assert_eq(by_name.hull_material.hint, PROPERTY_HINT_FILE, "File fields say so")
	assert_eq(_ok(commands.handle("schema", {"script": "res://schema/faction_template.gd"})).fields.size(), schema.fields.size(), "By script too")


func test_read_and_write_round_trip():
	assert_eq(ResourceSaver.save(COPY, load(FACTION)), OK)
	var read: Dictionary = _ok(commands.handle("read", {"path": COPY}))
	assert_eq(read.path, COPY)
	assert_eq(read.values.display_name, "Verdant Prospectors")
	var color: Dictionary = read.values.color
	color.v = [0.1, 0.2, 0.3, 1.0]
	var written: Dictionary = _ok(commands.handle("write", {"path": COPY, "values": {"display_name": "Green", "color": color, "starting_standing": 1, "enemies": ["violet", "raiders"]}}))
	assert_eq(written.problems, [], "No rules for files outside the content folders")
	var again = ResourceLoader.load(COPY, "", true)
	assert_eq(again.display_name, "Green")
	assert_almost_eq(again.color.g, 0.2, 0.001)
	assert_eq(typeof(again.starting_standing), TYPE_REAL, "A JSON 1 lands as the field's float")
	assert_eq(again.enemies, ["violet", "raiders"])
	assert_false(commands.handle("write", {"path": COPY, "values": {"no_such_field": 1}}).ok, "Unknown fields are refused")


func test_create_makes_new_files_only():
	var script := "res://schema/faction_template.gd"
	_ok(commands.handle("create", {"path": COPY, "script": script, "values": {"template_id": "test", "display_name": "Test"}}))
	assert_eq(ResourceLoader.load(COPY, "", true).display_name, "Test")
	assert_false(commands.handle("create", {"path": COPY, "script": script}).ok, "Not over an existing file")


func test_values_survive_encoding():
	for value in [null, true, 3, 2.5, "text", Color(0.1, 0.2, 0.3, 0.4), Vector3(1, 2, 3), [1, "a", Color(1, 0, 0)], {"a": 1, "b": [2]}, {1: "x"}, PoolStringArray(["a", "b"])]:
		var back = BridgeCommands.match_types(BridgeCommands.decode(JSON.parse(BridgeCommands.json(BridgeCommands.encode(value))).result), value)
		assert_eq(var2str(back if not value is PoolStringArray else PoolStringArray(back)), var2str(value), var2str(value))
	var material = load("res://assets/art/materials_generic/glow_hull.tres")
	var encoded: Dictionary = BridgeCommands.encode(material)
	assert_eq(encoded.path, material.resource_path)
	assert_eq(BridgeCommands.decode(encoded), material, "Resources travel by path")


func test_numbers_keep_their_types_through_a_save():
	var like := {"count": 3, "share": 0.5, "list": [1, 2], "floats": [1.0, 2.5]}
	var back = BridgeCommands.match_types({"count": 4.0, "share": 1.0, "list": [5.0, 6.0, 7.0], "floats": [3.0], "new": 2.0}, like)
	assert_eq(typeof(back.count), TYPE_INT)
	assert_eq(typeof(back.share), TYPE_REAL)
	assert_eq(typeof(back.list[2]), TYPE_INT, "A new item like the first")
	assert_eq(typeof(back.floats[0]), TYPE_REAL)
	var kit = BridgeCommands.match_types(BridgeCommands.decode({"tool_laser": {"$": "int", "v": 2.0}}), {})
	assert_eq(typeof(kit.tool_laser), TYPE_INT, "A count marked int, in what was empty")


func test_an_empty_starting_kit_saves_whole_counts():
	var dir := "user://test_bridge_starts/"
	Directory.new().make_dir_recursive(dir)
	var start = load("res://database/game_starts/start_default.tres").duplicate()
	start.starting_storage = {}
	ResourceSaver.save(dir + "start_empty.tres", start)
	_ok(commands.handle("write", {"path": dir + "start_empty.tres", "values": {"starting_storage": {"preset_cannon_medium": {"$": "int", "v": 2.0}}}}))
	var file := File.new()
	file.open(dir + "start_empty.tres", File.READ)
	var text := file.get_as_text()
	file.close()
	assert_string_contains(text, '"preset_cannon_medium": 2\n')
	Directory.new().remove(dir + "start_empty.tres")
	Directory.new().remove(dir)


func test_validate_and_models():
	assert_eq(_ok(commands.handle("validate", {"section": "factions"})), [])
	assert_eq(_ok(commands.handle("validate", {"file": FACTION})), [])
	var models: Dictionary = _ok(commands.handle("models", {}))
	assert_true(models.ships.has(Constants.SHIP_DEFAULT_SCENE))
	assert_gt(models.ships[Constants.SHIP_DEFAULT_SCENE].users.size(), 0, "Who flies it")
	assert_eq(models.ships[Constants.SHIP_DEFAULT_SCENE].problems, [])
	assert_true(models.stations.has(Constants.STATION_DEFAULT_MODEL))
	for path in Constants.FIELD_ROCK_MODELS:
		assert_eq(models.rocks[path].users[0], "asteroid fields", path)
		assert_eq(models.rocks[path].problems, [])
	var rock_dir := "user://test_rock_scenes/"
	_clear_dir(rock_dir)
	Directory.new().make_dir_recursive(rock_dir)
	var rock_scene := rock_dir.plus_file("synth_belt.tscn")
	var rock_file := File.new()
	rock_file.open(rock_scene, File.WRITE)
	rock_file.store_string('[gd_scene load_steps=2 format=2]\n\n[ext_resource path="res://assets/models/rocks/rock_01_6k.glb" type="PackedScene" id=1]\n\n[node name="SynthBelt" type="Spatial"]\n')
	rock_file.close()
	var scanned: Dictionary = BridgeCommands._rock_scenes(rock_dir)
	assert_has(scanned.get("res://assets/models/rocks/rock_01_6k.glb", []), rock_scene, "A rock a scene places is reported by _rock_scenes")
	_clear_dir(rock_dir)
	assert_eq(models.ships[Constants.PLATFORM_HULL_SCENE].problems, [], "The platform never moves: no engines needed")


# Reading any data file and writing its values back changes nothing in it (against Godot's own save
# of the same file, the text the tool's saves are compared to).
func test_a_read_and_write_back_leaves_every_data_file_as_it_was():
	var paths: Array = []
	for dir_path in ["res://database/factions", "res://database/agents",
			"res://database/commodities", "res://database/compiled/parts",
			"res://database/game_starts", "res://database/locations", "res://database/compiled/archetypes/agents", "res://database/compiled/archetypes/ships", "res://database/sounds"]:
		paths += BridgeCommands.Validator._files_in(dir_path, ".tres")
	assert_gt(paths.size(), 80)
	var baseline := "user://test_bridge_baseline.tres"
	for path in paths:
		ResourceSaver.save(baseline, ResourceLoader.load(path, "", true))
		ResourceSaver.save(COPY, ResourceLoader.load(path, "", true))
		var values: Dictionary = JSON.parse(BridgeCommands.json(_ok(commands.handle("read", {"path": COPY})).values)).result
		_ok(commands.handle("write", {"path": COPY, "values": values}))
		assert_eq(_text(COPY), _text(baseline), path)
	Directory.new().remove(baseline)


func _text(path: String) -> String:
	var file := File.new()
	file.open(path, File.READ)
	var text: String = file.get_as_text()
	file.close()
	return text


# --- Materials ---

func test_materials_show_their_shader_parameters_and_round_trip():
	var library := "res://assets/art/materials_generic/"
	var schema: Dictionary = _ok(commands.handle("schema", {"path": library + "hull_metal.tres"}))
	var names: Array = []
	for field in schema.fields:
		names.append(field.name)
	assert_has(names, "shader")
	assert_has(names, "shader_param/albedo")
	var comments := {}
	for field in schema.fields:
		comments[field.name] = field.comment
	assert_string_contains(comments["shader_param/detail_texture"], "scratches", "The comment after the uniform")
	var copy := "user://test_bridge_material.tres"
	var baseline := "user://test_bridge_material_baseline.tres"
	for path in BridgeCommands.Validator._files_in(library, ".tres"):
		ResourceSaver.save(baseline, ResourceLoader.load(path, "", true))
		ResourceSaver.save(copy, ResourceLoader.load(path, "", true))
		var values: Dictionary = JSON.parse(BridgeCommands.json(_ok(commands.handle("read", {"path": copy})).values)).result
		_ok(commands.handle("write", {"path": copy, "values": values}))
		assert_eq(_text(copy), _text(baseline), path)
	var albedo: Dictionary = _ok(commands.handle("read", {"path": copy})).values["shader_param/albedo"]
	albedo.v = [0.5, 0.25, 0.125, 1.0]
	_ok(commands.handle("write", {"path": copy, "values": {"shader_param/albedo": albedo}}))
	assert_eq(ResourceLoader.load(copy, "", true).get_shader_param("albedo"), Color(0.5, 0.25, 0.125, 1.0))
	Directory.new().remove(copy)
	Directory.new().remove(baseline)


func test_a_new_material_is_a_copy():
	var copy := "user://test_bridge_new_material.tres"
	Directory.new().remove(copy)
	var src_path := "res://assets/art/materials_generic/glow_hull.tres"
	_ok(commands.handle("create", {"path": copy, "copy_from": src_path}))
	var made = ResourceLoader.load(copy, "", true)
	assert_true(made is ShaderMaterial)
	assert_eq(made.shader.resource_path, ResourceLoader.load(src_path, "", true).shader.resource_path)
	Directory.new().remove(copy)


# The UI theme's files: a theme's entries (its looks named with the scenes using them), a font's and
# a style's fields; each reads and writes back unchanged, and a change sticks.
func test_the_ui_theme_and_its_files_show_their_fields_and_round_trip():
	var schema: Dictionary = _ok(commands.handle("schema", {"path": "res://assets/themes/main_theme.tres"}))
	var comments := {}
	for field in schema.fields:
		comments[field.name] = field.comment
	assert_has(comments, "HeadingLabel/colors/font_color")
	assert_has(comments, "Panel/styles/panel")
	assert_string_contains(comments["HeadingLabel/base_type"], "A named look on Label")
	assert_string_contains(comments["HeadingLabel/base_type"], "fitting_window.tscn", "Its users")
	var copy := "user://test_bridge_theme_file.tres"
	var baseline := "user://test_bridge_theme_baseline.tres"
	for path in BridgeCommands.Validator._files_in("res://assets/themes/", ".tres"):
		ResourceSaver.save(baseline, ResourceLoader.load(path, "", true))
		ResourceSaver.save(copy, ResourceLoader.load(path, "", true))
		var values: Dictionary = JSON.parse(BridgeCommands.json(_ok(commands.handle("read", {"path": copy})).values)).result
		assert_false(values.empty(), path)
		_ok(commands.handle("write", {"path": copy, "values": values}))
		assert_eq(_text(copy), _text(baseline), path)
	ResourceSaver.save(copy, ResourceLoader.load("res://assets/themes/main_theme.tres", "", true))
	_ok(commands.handle("write", {"path": copy, "values": {"HeadingLabel/colors/font_color": {"$": "Color", "v": [1.0, 0.0, 0.0, 1.0]},
		"Panel/styles/panel": {"$": "Resource", "path": "res://assets/themes/style_shade.tres"}}}))
	var theme = ResourceLoader.load(copy, "", true)
	assert_eq(theme.get_color("font_color", "HeadingLabel"), Color(1, 0, 0, 1))
	assert_eq(theme.get_stylebox("panel", "Panel").resource_path, "res://assets/themes/style_shade.tres")
	assert_eq(_text(copy).count("[sub_resource"), 0, "Its fonts and styles stay files")
	var font: Dictionary = _ok(commands.handle("schema", {"path": "res://assets/themes/font_menu.tres"}))
	assert_eq(font.fields[0].name, "size")
	assert_eq(font.fields[0].comment, "Letter height, px")
	Directory.new().remove(copy)
	Directory.new().remove(baseline)


# --- Scenes ---

const LAYOUT = "res://scenes/levels/sectors/sector_elace/sector_elace_layout.tscn"
const LAYOUT_COPY = "user://test_bridge_layout.tscn"


func _layout_copy() -> void:
	var dir := Directory.new()
	dir.copy(LAYOUT, LAYOUT_COPY)


func _node(nodes: Array, path: String) -> Dictionary:
	for node in nodes:
		if node.node == path:
			return node
	return {}


func test_scene_nodes_list_markers_with_fields():
	var nodes: Array = _ok(commands.handle("scene_nodes", {"path": LAYOUT}))
	var root: Dictionary = _node(nodes, ".")
	assert_eq(root.values.sector_id, "sector_elace")
	var haven: Dictionary = _node(nodes, "Havens/VerdantPost")
	assert_eq(haven.values.haven_id, "verdant_post")
	assert_eq(haven.values.translation.v, [20000.0, 0.0, 10000.0])
	assert_eq(haven.fields[0].name, "translation", "Its place first")
	for node in nodes:
		assert_false(node.type == "ImmediateGeometry", "Rings drawn by the markers are not the scene's")


func test_a_layout_saved_unchanged_stays_as_it_was():
	_layout_copy()
	var before: String = _text(LAYOUT_COPY)
	var nodes: Array = _ok(commands.handle("scene_nodes", {"path": LAYOUT_COPY}))
	for node in nodes:
		var values: Dictionary = JSON.parse(BridgeCommands.json(node.values)).result
		_ok(commands.handle("scene_write", {"path": LAYOUT_COPY, "node": node.node, "values": values}))
	assert_eq(_text(LAYOUT_COPY), before, "Every node written back as it was")
	Directory.new().remove(LAYOUT_COPY)


func test_a_haven_moves_and_changes():
	_layout_copy()
	var before: String = _text(LAYOUT_COPY)
	_ok(commands.handle("scene_write", {"path": LAYOUT_COPY, "node": "Havens/VerdantPost",
		"values": {"translation": {"$": "Vector3", "v": [7000, 0, 24000]}, "ships": {"verdant": 6}, "prefer_share": 0.25}}))
	var haven: Dictionary = _node(_ok(commands.handle("scene_nodes", {"path": LAYOUT_COPY})), "Havens/VerdantPost")
	assert_eq(haven.values.translation.v, [7000.0, 0.0, 24000.0])
	assert_eq_deep(haven.values.ships, {"verdant": 6})
	assert_eq(haven.values.prefer_share, 0.25)
	assert_string_contains(_text(LAYOUT_COPY), '"verdant": 6', "Ship counts stay whole numbers")
	var changed := 0
	var old_lines: PoolStringArray = before.split("\n")
	var new_lines: PoolStringArray = _text(LAYOUT_COPY).split("\n")
	assert_eq(new_lines.size(), old_lines.size(), "No lines added or lost")
	for index in range(min(old_lines.size(), new_lines.size())):
		if old_lines[index] != new_lines[index]:
			changed += 1
	assert_eq(changed, 3, "Only its transform, ships and prefer_share lines changed")
	Directory.new().remove(LAYOUT_COPY)


func test_a_haven_takes_another_model_and_gives_it_back():
	_layout_copy()
	var refinery := {"$": "Resource", "path": "res://scenes/prefabs/station/placeholders/refinery.tscn"}
	_ok(commands.handle("scene_write", {"path": LAYOUT_COPY, "node": "Havens/ElaceFreePort", "values": {"model": refinery}}))
	assert_string_contains(_text(LAYOUT_COPY), "model = ExtResource( 8 )", "A scene the file has already")
	var other := {"$": "Resource", "path": "res://scenes/prefabs/station/faction_station.tscn"}
	_ok(commands.handle("scene_write", {"path": LAYOUT_COPY, "node": "Havens/ElaceFreePort", "values": {"model": other}}))
	assert_string_contains(_text(LAYOUT_COPY), '[ext_resource path="res://scenes/prefabs/station/faction_station.tscn" type="PackedScene" id=9]')
	assert_string_contains(_text(LAYOUT_COPY), "load_steps=9", "Counted")
	var own := {"$": "Resource", "path": "res://scenes/prefabs/station/placeholders/haven.tscn"}
	_ok(commands.handle("scene_write", {"path": LAYOUT_COPY, "node": "Havens/ElaceFreePort", "values": {"model": own}}))
	assert_string_contains(_text(LAYOUT_COPY), "load_steps=9", "Back to its own: the unused resource goes")
	assert_false(_text(LAYOUT_COPY).find("faction_station.tscn") >= 0, "faction_station.tscn removed")
	assert_string_contains(_text(LAYOUT_COPY), "haven.tscn", "haven.tscn restored")
	Directory.new().remove(LAYOUT_COPY)


func test_markers_are_added_and_removed():
	_layout_copy()
	var added: Dictionary = _ok(commands.handle("scene_add", {"path": LAYOUT_COPY, "parent": "Beacons", "name": "TestBeacon",
		"script": "res://src/scenes/game_world/sector_layout/markers/beacon_marker.gd",
		"values": {"translation": {"$": "Vector3", "v": [100, 0, 200]}, "kind": "field", "rocks": 12}}))
	assert_eq(added.node, "Beacons/TestBeacon")
	var beacon: Dictionary = _node(_ok(commands.handle("scene_nodes", {"path": LAYOUT_COPY})), "Beacons/TestBeacon")
	assert_eq(beacon.values.kind, "field")
	assert_eq(beacon.values.rocks, 12)
	var twin: Dictionary = _ok(commands.handle("scene_add", {"path": LAYOUT_COPY, "parent": "Beacons", "name": "TestBeacon",
		"script": "res://src/scenes/game_world/sector_layout/markers/beacon_marker.gd"}))
	assert_ne(twin.node, "Beacons/TestBeacon", "A taken name gets a number")
	_ok(commands.handle("scene_remove", {"path": LAYOUT_COPY, "node": "Beacons/TestBeacon"}))
	_ok(commands.handle("scene_remove", {"path": LAYOUT_COPY, "node": twin.node}))
	assert_eq(_text(LAYOUT_COPY), _text(LAYOUT), "Back as it was")
	assert_false(commands.handle("scene_remove", {"path": LAYOUT_COPY, "node": "."}).ok, "Never the root")
	Directory.new().remove(LAYOUT_COPY)


func test_the_sector_map_has_bodies_and_markers():
	var items: Array = _ok(commands.handle("sector_map", {"sector": "sector_elace"}))
	var kinds := {}
	for item in items:
		kinds[item.kind] = true
	for kind in ["star", "planet", "haven_marker", "beacon_marker", "hazard_marker"]:
		assert_true(kinds.has(kind), kind)


# --- Checks ---

func test_sound_slots_and_script_checks():
	var slots: Array = _ok(commands.handle("sound_slots", {}))
	var bank_slots: Array = []
	for slot in slots:
		if not str(slot.slot).begins_with("music.") and str(slot.slot).find(".") < 0:
			bank_slots.append(slot)
	assert_eq(bank_slots.size(), BridgeCommands.SoundBank.SLOTS.size())
	assert_eq(slots[0].keys().size(), 4)
	assert_true(_ok(commands.handle("check_script", {"source": "extends Node\nconst A = 1\n"})).ok)
	assert_false(_ok(commands.handle("check_script", {"source": "extends Node\nconst A = (\n"})).ok)


# --- Views ---

func test_the_archetypes_view_has_every_design_with_its_numbers():
	var view: Dictionary = _ok(commands.handle("archetypes", {}))
	var names: Array = []
	for design in view.archetypes:
		names.append(design.name)
		assert_false(design.has("error"), design.name)
		assert_gt(design.top_speed, 0.0, design.name)
		assert_true(design.burst_speed >= design.top_speed, design.name)
		assert_gt(design.mass, 0.0, design.name)
	assert_eq(names, BridgeCommands.Validator.archetype_names())
	assert_true(view.ranges.has("engage"))
	# Each design's numbers against its own files: the archetypes are picked again from evolution's
	# drafts (docs/MAINTAINING.md), so no design's parts or size are pinned here.
	for design in view.archetypes:
		var ship = load(design.ship)
		assert_almost_eq(design.length, float(ship.model_scale) * Constants.SHIP_MODEL_LENGTH, 0.001, design.name)
		var ids: Array = Array(ship.equipped_tools) + Array(ship.equipped_modules)
		assert_eq(design.parts.size(), ids.size(), design.name)
		var afterburner := false
		for part in design.parts:
			assert_ne(part.name, "", design.name)
			afterburner = afterburner or "afterburner" in part.id
		if afterburner:
			assert_gt(design.burst_speed, design.top_speed, design.name + ": its afterburner")
		else:
			assert_almost_eq(design.burst_speed, design.top_speed, 0.001, design.name + ": no afterburner")
	var light: Dictionary = {}
	for design in view.archetypes:
		if design.name == "hornet":
			light = design
	assert_has(light.flown_by, "verdant", "Verdant flies it")
	var gun_dps := 0.0
	for design in view.archetypes:
		gun_dps = max(gun_dps, design.gun_dps)
	assert_gt(gun_dps, 0.0, "Guns' damage per second is counted")


func test_the_factions_view_has_wars_both_ways_and_havens():
	var view: Dictionary = _ok(commands.handle("factions", {}))
	var by_id := {}
	for faction in view.factions:
		by_id[faction.id] = faction
	assert_has(by_id.verdant.at_war, "raiders")
	assert_has(by_id.raiders.at_war, "verdant")
	for faction in view.factions:
		for other in faction.at_war:
			assert_has(by_id[other].at_war, faction.id, "War goes both ways")
	assert_gt(by_id.verdant.havens.size(), 0)
	assert_true(BridgeCommands.Validator.layout_files().has(by_id.verdant.havens[0].sector), "A haven's sector has a layout")
	assert_true(by_id.verdant.paint is Dictionary and by_id.verdant.paint.has("v"))
	assert_eq(view.archetypes, BridgeCommands.Validator.archetype_names())


func test_the_parts_view_has_every_part_and_who_uses_it():
	var view: Dictionary = _ok(commands.handle("parts", {}))
	var by_id := {}
	for kind in ["weapons", "modules", "commodities"]:
		assert_gt(view[kind].size(), 0, kind)
		for item in view[kind]:
			by_id[item.id] = item
	assert_gt(by_id.preset_laser_medium.dps, 0.0)
	assert_has(by_id.preset_laser_medium.used_by, "start start_evolution")
	# Every part an archetype carries names it (checked against the archetypes' own files, since
	# they are picked again from evolution's drafts).
	for name in BridgeCommands.Validator.archetype_names():
		var ship = load(Constants.ARCHETYPE_SHIPS_DIR.plus_file("preset_ship_archetype_%s.tres" % name))
		for part_id in Array(ship.equipped_tools) + Array(ship.equipped_modules):
			if part_id != "" and by_id.has(part_id):
				assert_has(by_id[part_id].used_by, name, "%s fitted to %s" % [part_id, name])
	assert_eq(by_id.preset_cannon_medium.origin, "catalogue")
	assert_eq(view.weapons.size() + view.modules.size(), BridgeCommands.PartCatalog.ids().size(), "The catalogue, nothing else")
	assert_eq(view.starts[0].id, "start_default")


func test_trade_routes_are_priced_as_the_market_prices_them():
	var view: Dictionary = _ok(commands.handle("parts", {}))
	var route := {}
	for row in view.trade:
		if row.from == "verdant_post" and row.to == "station_elace_home" and row.commodity == "commodity_machinery":
			route = row
	assert_false(route.empty(), "Verdant Outpost sells machinery that Elace Free Port buys")
	assert_eq(route.commodity, "commodity_machinery")
	assert_gt(route.sale - route.buy, route.worst, "Markups against it make it worse")
	assert_gt(route.best, route.sale - route.buy, "and for it better")
	var Market = load("res://src/core/systems/market.gd")
	for id in ["verdant_post", "station_elace_home"]:
		GameState.station_markups[id] = 0.0
		GameState.station_markup_until[id] = INF
	var saved: Dictionary = TemplateDatabase.assets_commodities
	TemplateDatabase.assets_commodities = {"commodity_machinery": load("res://database/commodities/commodity_machinery.tres")}
	var buy: int = Market.commodity_buy_price("commodity_machinery", "verdant_post")
	var sale: int = Market.commodity_sale_price("commodity_machinery", "station_elace_home")
	TemplateDatabase.assets_commodities = saved
	GameState.reset_state()
	assert_eq([route.buy, route.sale], [buy, sale], "The game's prices at markup 0, as a stranger")
	assert_gt(route.factions.size(), 0, "Friendly/open factions can trade between Verdant Post and Elace Free Port")
	assert_gt(route.km, 1.0)
	var den_routes: int = 0
	for row in view.trade:
		if row.to == "vidr_den":
			den_routes += 1
			assert_eq(row.factions, [], "Outlaws let nobody in")
	assert_gt(den_routes, 0, "The den buys anything (*)")


func test_a_sector_economy_lists_its_market_routes_ships_and_problems():
	var view: Dictionary = _ok(commands.handle("economy", {"sector": "sector_elace"}))
	var havens := {}
	for haven in view.havens:
		havens[haven.id] = haven
	assert_eq(havens.verdant_post.sells.keys(), ["commodity_machinery"])
	var mach_base: int = load("res://database/commodities/commodity_machinery.tres").base_value
	assert_eq(havens.verdant_post.sells.commodity_machinery, int(round(mach_base * 0.9)), "Machinery at 0.9 of base")
	assert_eq(havens.station_elace_home.buys.commodity_machinery, int(round(mach_base * 1.3 * Constants.PRICE_CARGO_SELL_SHARE)))
	assert_eq(view.problems, [], "Elace's market passes its rules")
	assert_false(view.practice)
	assert_gt(view.routes.size(), 0)
	for route in view.routes:
		assert_eq(route.sector, "sector_elace", "Its own routes only")
	var ships := {}
	for ship in view.ships:
		ships[ship.id] = ship
	assert_true(ships.has("courier"), "Every archetype")
	assert_gt(ships.courier.hold, 0)
	assert_gt(ships.courier.thrust, 0.0)
	assert_gt(ships.courier.value, load("res://database/compiled/archetypes/ships/preset_ship_archetype_courier.tres").base_value, "Hull and parts")
	assert_eq(view.drag, Constants.LINEAR_DRAG)
	assert_eq(view.patrol_wage_share, Constants.PATROL_WAGE_SHARE_PER_HOUR)
	assert_eq(view.bounty_war_share, Constants.BOUNTY_WAR_SHARE)
	assert_eq(view.repair_cost_share, Constants.EVO_REPAIR_COST_SHARE)
	var arena: Dictionary = _ok(commands.handle("economy", {"sector": Constants.EVO_SECTOR_ID}))
	assert_true(arena.practice)
	for problem in arena.problems:
		assert_false(problem.hard, "The arena keeps its frozen rules: warnings")
	var unknown: Dictionary = commands.handle("economy", {"sector": "sector_nowhere"})
	assert_false(unknown.ok)
	assert_string_contains(unknown.error, "sector_nowhere")


func test_the_look_view_and_the_music_stream():
	var view: Dictionary = _ok(commands.handle("look", {}))
	var by_path := {}
	for shader in view.shaders:
		by_path[shader.path] = shader
	assert_gt(by_path["res://assets/art/shaders/solid.gdshader"].materials.size(), 10)
	assert_gt(by_path["res://assets/art/shaders/star_surface.gdshader"].scenes.size(), 0, "Named in a star scene")
	assert_eq(view.paints.size(), BridgeCommands.Validator.faction_files().size() * 2)
	assert_true(view.music.stream.begins_with("res://assets/audio/music/"), "The calm track (a music file)")
	var copy := "user://test_bridge_main.tscn"
	Directory.new().copy(BridgeCommands.MAIN_SCENE, copy)
	var before: String = _text(copy)
	_ok(commands.handle("scene_write", {"path": copy, "node": "AmbientMusic", "values": {"stream": view.music.values.stream}}))
	assert_eq(_text(copy), before, "The same stream: unchanged")
	Directory.new().remove(copy)


const SECTOR_SCENE = "res://scenes/levels/sectors/sector_elace/sector_elace.tscn"
const SECTOR_COPY = "user://test_bridge_sector.tscn"


const TEST_SECTORS = "user://test_sectors"
const TEST_LOCATIONS = "user://test_locations"
const Validator2 = preload("res://src/core/validation/content_validator.gd")


func _clear_dir(path: String) -> void:
	var dir := Directory.new()
	if dir.open(path) != OK:
		return
	dir.list_dir_begin(true, true)
	var name: String = dir.get_next()
	while name != "":
		if dir.current_is_dir():
			_clear_dir(path.plus_file(name))
		else:
			dir.remove(path.plus_file(name))
		name = dir.get_next()
	Directory.new().remove(path)


func _test_dirs() -> Dictionary:
	_clear_dir(TEST_SECTORS)
	_clear_dir(TEST_LOCATIONS)
	Directory.new().make_dir_recursive(TEST_SECTORS)
	Directory.new().make_dir_recursive(TEST_LOCATIONS)
	return {"dir": TEST_SECTORS, "locations": TEST_LOCATIONS}


func _folder_problems() -> Array:
	var out: Array = []
	for problem in Validator2.sector_folders(TEST_SECTORS):
		out.append("%s: %s" % [problem.file, problem.problem])
	return out


func test_a_sector_without_a_layout_gets_one_with_its_entry():
	var dirs: Dictionary = _test_dirs()
	var folder: String = TEST_SECTORS.plus_file("sector_cob")
	Directory.new().make_dir_recursive(folder)
	var file := File.new()  # A sector scene with no layout yet (Cob's own has one now)
	file.open(folder.plus_file("sector_cob.tscn"), File.WRITE)
	file.store_string(SectorMaker.SCENE_TEMPLATE % "Sector Cob")
	file.close()
	Directory.new().copy("res://database/locations/sector_cob.tres", TEST_LOCATIONS.plus_file("sector_cob.tres"))
	var made: Dictionary = _ok(commands.handle("layout_new", dict_with(dirs, {"sector": "sector_cob"})))
	assert_eq(made.layout, folder.plus_file("sector_cob_layout.tscn"))
	var scene: Node = load(folder.plus_file("sector_cob.tscn")).instance()
	var layout: Node = scene.get_node_or_null("SceneAssets/SectorLayout/Layout")
	assert_not_null(layout, "Placed in the sector scene")
	if layout != null:
		assert_eq(layout.sector_id, "sector_cob")
		for group in ["Hazards", "Havens", "Beacons"]:
			assert_not_null(layout.get_node_or_null(group), group)
		var entry: Node = layout.get_node("Beacons/Entry")
		assert_eq([entry.kind, entry.beacon_name, entry.radius], ["entry", "Cob Entry", 45000.0], "As far out as the location's jump_in_distance")
	scene.free()
	assert_true(commands.handle("layout_new", dict_with(dirs, {"sector": "sector_cob"})).has("error"), "Only once")
	assert_true(commands.handle("layout_new", dict_with(dirs, {"sector": "sector_nowhere"})).has("error"), "No scene: no layout")
	_clear_dir(TEST_SECTORS)
	_clear_dir(TEST_LOCATIONS)


static func dict_with(a: Dictionary, b: Dictionary) -> Dictionary:
	var out: Dictionary = a.duplicate()
	for key in b:
		out[key] = b[key]
	return out


func test_a_new_sector_and_its_bodies_keep_the_rules():
	var dirs: Dictionary = _test_dirs()
	assert_true(commands.handle("sector_new", dict_with(dirs, {"sector": "Vidr"})).has("error"), "Not a sector's name")
	var made: Dictionary = _ok(commands.handle("sector_new", dict_with(dirs, {"sector": "sector_vidr"})))
	assert_eq(made.path, TEST_SECTORS.plus_file("sector_vidr/sector_vidr.tscn"))
	var location = load(TEST_LOCATIONS.plus_file("sector_vidr.tres"))
	assert_eq([location.template_id, location.location_name, location.sector_scene_path], ["sector_vidr", "Vidr", made.path])
	assert_eq(_folder_problems(), [], "A new sector keeps the rules")
	var planet := "res://scenes/levels/sectors/sector_elace/planet_elace_b/planet_elace_b.tscn"
	var star := "res://scenes/levels/sectors/sector_elace/star_elace/star_elace.tscn"
	var at := {"translation": {"$": "Vector3", "v": [20000, 0, 0]}}
	assert_true(commands.handle("body_new", dict_with(dirs, {"sector": "sector_vidr", "kind": "star", "from": planet})).has("error"), "A star from a star")
	var sun: Dictionary = _ok(commands.handle("body_new", dict_with(dirs, {"sector": "sector_vidr", "kind": "star", "from": star})))
	assert_eq(sun.node, "SceneAssets/Star Vidr")
	assert_true(File.new().file_exists(TEST_SECTORS.plus_file("sector_vidr/star_vidr/star_vidr_sprite.tscn")), "With its parts")
	var first: Dictionary = _ok(commands.handle("body_new", dict_with(dirs, {"sector": "sector_vidr", "kind": "planet", "from": planet, "values": at})))
	var second: Dictionary = _ok(commands.handle("body_new", dict_with(dirs, {"sector": "sector_vidr", "kind": "planet", "from": first.body})))
	assert_eq([first.node, second.node], ["SceneAssets/Planet Vidr A", "SceneAssets/Planet Vidr B"], "The next free letter")
	assert_true(commands.handle("body_new", dict_with(dirs, {"sector": "sector_vidr", "kind": "moon", "from": planet, "of": "c"})).has("error"), "No planet C")
	var moon: Dictionary = _ok(commands.handle("body_new", dict_with(dirs, {"sector": "sector_vidr", "kind": "moon", "from": planet, "of": "b"})))
	assert_eq(moon.node, "SceneAssets/Moon Vidr B1")
	var scene: Node = load(made.path).instance()
	assert_eq(scene.get_node("SceneAssets/Planet Vidr A").translation, Vector3(20000, 0, 0))
	assert_eq(scene.get_node("SceneAssets/Star Vidr/").get_child_count() > 0, true)
	scene.free()
	assert_eq(_folder_problems(), [], "Bodies made by the tool keep the rules")
	var gone: Dictionary = _ok(commands.handle("body_remove", dict_with(dirs, {"sector": "sector_vidr", "node": "SceneAssets/Planet Vidr A"})))
	assert_eq(gone.deleted, [TEST_SECTORS.plus_file("sector_vidr/planet_vidr_a/planet_vidr_a.tscn")], "Its folder goes with it")
	assert_false(Directory.new().dir_exists(TEST_SECTORS.plus_file("sector_vidr/planet_vidr_a")))
	assert_eq(_folder_problems(), [])
	_clear_dir(TEST_SECTORS)
	_clear_dir(TEST_LOCATIONS)


func _write_test_file(path: String, text: String) -> void:
	Directory.new().make_dir_recursive(path.get_base_dir())
	var file := File.new()
	file.open(path, File.WRITE)
	file.store_string(text)
	file.close()


func test_a_sector_is_cloned_apart_with_its_own_names():
	var dirs: Dictionary = _test_dirs()
	var src_dir: String = TEST_SECTORS.plus_file("sector_src")
	_write_test_file(src_dir.plus_file("star_src/star_src_sprite.tscn"), '[gd_scene format=2]\n\n[node name="StarSrcSprite" type="Spatial"]\n')
	_write_test_file(src_dir.plus_file("star_src/star_src.tscn"), '[gd_scene load_steps=3 format=2]\n\n[ext_resource path="%s/star_src/star_src_sprite.tscn" type="PackedScene" id=1]\n[ext_resource path="res://src/scenes/game_world/celestial/celestial_body.gd" type="Script" id=2]\n\n[node name="Star Src" type="StaticBody"]\nscript = ExtResource( 2 )\nis_star = true\n\n[node name="Sprite" parent="." instance=ExtResource( 1 )]\n' % src_dir)
	_write_test_file(src_dir.plus_file("planet_src_a/planet_src_a.tscn"), '[gd_scene load_steps=3 format=2]\n\n[ext_resource path="res://src/scenes/game_world/celestial/celestial_body.gd" type="Script" id=1]\n\n[sub_resource type="SphereShape" id=1]\nradius = 1000.0\n\n[node name="Planet Src A" type="StaticBody"]\nscript = ExtResource( 1 )\n\n[node name="CollisionShape" type="CollisionShape" parent="."]\nshape = SubResource( 1 )\n')
	_write_test_file(src_dir.plus_file("moon_src_a1/moon_src_a1.tscn"), '[gd_scene load_steps=2 format=2]\n\n[ext_resource path="res://src/scenes/game_world/celestial/celestial_body.gd" type="Script" id=1]\n\n[node name="Moon Src A1" type="StaticBody"]\nscript = ExtResource( 1 )\n')
	_write_test_file(src_dir.plus_file("belt_src_ring/belt_src_ring.tscn"), '[gd_scene format=2]\n\n[node name="Belt Src Ring" type="Spatial"]\n')
	_write_test_file(src_dir.plus_file("sector_src_layout.tscn"), '[gd_scene load_steps=4 format=2]\n\n[ext_resource path="res://src/scenes/game_world/sector_layout/sector_layout.gd" type="Script" id=1]\n[ext_resource path="res://src/scenes/game_world/sector_layout/markers/haven_marker.gd" type="Script" id=2]\n[ext_resource path="res://src/scenes/game_world/sector_layout/markers/beacon_marker.gd" type="Script" id=3]\n\n[node name="Layout" type="Spatial"]\nscript = ExtResource( 1 )\nsector_id = "sector_src"\n\n[node name="Hazards" type="Spatial" parent="."]\n\n[node name="Havens" type="Spatial" parent="."]\n\n[node name="SrcFreePort" type="Spatial" parent="Havens"]\nscript = ExtResource( 2 )\nhaven_id = "station_src_home"\ndisplay_name = "Src Free Port"\n\n[node name="VerdantPost" type="Spatial" parent="Havens"]\nscript = ExtResource( 2 )\nhaven_id = "verdant_post"\ndisplay_name = "Verdant Post"\nattached_to = "SceneAssets/Planet Src A"\n\n[node name="Beacons" type="Spatial" parent="."]\n\n[node name="Entry" type="Spatial" parent="Beacons"]\nscript = ExtResource( 3 )\nkind = "entry"\nbeacon_name = "Src Entry"\n')
	_write_test_file(src_dir.plus_file("sector_src.tscn"), '[gd_scene load_steps=6 format=2]\n\n[ext_resource path="%s/star_src/star_src.tscn" type="PackedScene" id=1]\n[ext_resource path="%s/planet_src_a/planet_src_a.tscn" type="PackedScene" id=2]\n[ext_resource path="%s/moon_src_a1/moon_src_a1.tscn" type="PackedScene" id=3]\n[ext_resource path="%s/belt_src_ring/belt_src_ring.tscn" type="PackedScene" id=4]\n[ext_resource path="%s/sector_src_layout.tscn" type="PackedScene" id=5]\n\n[node name="Sector Src" type="Spatial"]\n\n[node name="SceneAssets" type="Spatial" parent="."]\n\n[node name="Star Src" parent="SceneAssets" instance=ExtResource( 1 )]\n\n[node name="Planet Src A" parent="SceneAssets" instance=ExtResource( 2 )]\n\n[node name="Moon Src A1" parent="SceneAssets" instance=ExtResource( 3 )]\n\n[node name="Belt Src Ring" parent="SceneAssets" instance=ExtResource( 4 )]\n\n[node name="SectorLayout" parent="SceneAssets" instance=ExtResource( 5 )]\n' % [src_dir, src_dir, src_dir, src_dir, src_dir])
	var loc = load("res://schema/location_template.gd").new()
	loc.template_id = "sector_src"
	loc.location_name = "Src"
	loc.sector_scene_path = src_dir.plus_file("sector_src.tscn")
	loc.connections = ["sector_other"]
	assert_eq(ResourceSaver.save(TEST_LOCATIONS.plus_file("sector_src.tres"), loc), OK)
	var made: Dictionary = _ok(commands.handle("sector_clone", dict_with(dirs, {"sector": "sector_src", "to": "sector_clone_dst"})))
	var text: String = _text(made.path)
	assert_string_contains(text, 'path="%s/sector_clone_dst/planet_clone_dst_a/planet_clone_dst_a.tscn"' % TEST_SECTORS)
	assert_string_contains(text, '[node name="Planet Clone Dst A" parent="SceneAssets"')
	assert_string_contains(text, '[node name="Sector Clone Dst" type="Spatial"]')
	var layout: String = _text(TEST_SECTORS.plus_file("sector_clone_dst/sector_clone_dst_layout.tscn"))
	assert_string_contains(layout, 'attached_to = "SceneAssets/Planet Clone Dst A"')
	assert_string_contains(layout, 'sector_id = "sector_clone_dst"')
	assert_string_contains(layout, 'haven_id = "station_clone_dst_home"')
	assert_string_contains(layout, 'haven_id = "clone_dst_verdant_post"', "Ids of its own")
	assert_string_contains(layout, 'display_name = "Clone Dst Free Port"')
	assert_false(layout.find("Src") >= 0, "Nothing of Src's names left: %s" % layout)
	var location = load(TEST_LOCATIONS.plus_file("sector_clone_dst.tres"))
	assert_eq(Array(location.connections), [], "No one jumps there")
	assert_string_contains(_text(TEST_SECTORS.plus_file("sector_clone_dst/star_clone_dst/star_clone_dst.tscn")), "star_clone_dst/star_clone_dst_sprite.tscn")
	assert_eq(_folder_problems(), [], "The clone keeps the rules, as its source does")
	_clear_dir(TEST_SECTORS)
	_clear_dir(TEST_LOCATIONS)


func test_the_sector_scene_places_bodies_and_belts():
	var dir := "user://test_world_scene/"
	_clear_dir(dir)
	Directory.new().make_dir_recursive(dir)
	_write_test_file(dir.plus_file("star.tscn"), '[gd_scene load_steps=2 format=2]\n\n[ext_resource path="res://src/scenes/game_world/celestial/celestial_body.gd" type="Script" id=1]\n\n[node name="Star Test" type="StaticBody"]\nscript = ExtResource( 1 )\nis_star = true\n')
	_write_test_file(dir.plus_file("planet.tscn"), '[gd_scene load_steps=3 format=2]\n\n[ext_resource path="res://src/scenes/game_world/celestial/celestial_body.gd" type="Script" id=1]\n\n[sub_resource type="SphereShape" id=1]\nradius = 1000.0\n\n[node name="Planet Test B" type="StaticBody"]\nscript = ExtResource( 1 )\n\n[node name="CollisionShape" type="CollisionShape" parent="."]\nshape = SubResource( 1 )\n')
	_write_test_file(dir.plus_file("moon.tscn"), '[gd_scene load_steps=2 format=2]\n\n[ext_resource path="res://src/scenes/game_world/celestial/celestial_body.gd" type="Script" id=1]\n\n[node name="Moon Test A1" type="StaticBody"]\nscript = ExtResource( 1 )\n')
	_write_test_file(dir.plus_file("belt.tscn"), '[gd_scene load_steps=2 format=2]\n\n[ext_resource path="res://src/scenes/game_world/celestial/asteroid.gd" type="Script" id=1]\n\n[node name="Belt Test Deep" type="Spatial"]\n\n[node name="Rock" type="Spatial" parent="."]\nscript = ExtResource( 1 )\n')
	_write_test_file(dir.plus_file("layout.tscn"), '[gd_scene load_steps=2 format=2]\n\n[ext_resource path="res://src/scenes/game_world/sector_layout/sector_layout.gd" type="Script" id=1]\n\n[node name="Layout" type="Spatial"]\nscript = ExtResource( 1 )\n')
	var sector_path := dir.plus_file("sector_test.tscn")
	_write_test_file(sector_path, '[gd_scene load_steps=6 format=2]\n\n[ext_resource path="%sstar.tscn" type="PackedScene" id=1]\n[ext_resource path="%splanet.tscn" type="PackedScene" id=2]\n[ext_resource path="%smoon.tscn" type="PackedScene" id=3]\n[ext_resource path="%sbelt.tscn" type="PackedScene" id=4]\n[ext_resource path="%slayout.tscn" type="PackedScene" id=5]\n\n[node name="Sector Test" type="Spatial"]\n\n[node name="SceneAssets" type="Spatial" parent="."]\n\n[node name="Star Test" parent="SceneAssets" instance=ExtResource( 1 )]\n\n[node name="Planet Test B" parent="SceneAssets" instance=ExtResource( 2 )]\n\n[node name="Moon Test A1" parent="SceneAssets" instance=ExtResource( 3 )]\n\n[node name="Belt Test Deep" parent="SceneAssets" instance=ExtResource( 4 )]\n\n[node name="SectorLayout" parent="SceneAssets" instance=ExtResource( 5 )]\n' % [dir, dir, dir, dir, dir])
	var things: Array = _ok(commands.handle("world_scene", {"path": sector_path}))
	var kinds := {}
	for thing in things:
		kinds[thing.node] = thing.kind
	assert_eq(kinds.get("SceneAssets/Star Test"), "star")
	assert_eq(kinds.get("SceneAssets/Planet Test B"), "planet")
	assert_eq(kinds.get("SceneAssets/Moon Test A1"), "moon")
	assert_eq(kinds.get("SceneAssets/Belt Test Deep"), "belt")
	assert_false(kinds.has("SceneAssets/SectorLayout"), "The layout is not a thing it places")
	for thing in things:
		if thing.node == "SceneAssets/Planet Test B":
			assert_eq(thing.radius, 1000.0, "Its size, from its collision sphere")
	_clear_dir(dir)


func test_the_map_has_heights_the_entry_and_attached_markers_at_their_bodies():
	var by_node := {}
	for item in _ok(commands.handle("sector_map", {"sector": "sector_elace"})):
		by_node[item.node] = item
	assert_true(by_node["@SceneAssets/Planet Elace B"].has("y"), "Heights for the side view")
	assert_eq(by_node["Beacons/Entry"].beacon, "entry")
	assert_eq([by_node["Beacons/ElaceBBelt"].x, by_node["Beacons/ElaceBBelt"].z], [by_node["@SceneAssets/Planet Elace B"].x, by_node["@SceneAssets/Planet Elace B"].z],
		"The planet's ring of rocks drawn where the planet is")


func test_a_scene_is_placed_moved_and_removed_line_by_line():
	var dir := "user://test_scene_edit/"
	_clear_dir(dir)
	Directory.new().make_dir_recursive(dir)
	var moon := dir.plus_file("moon_test_a1.tscn")
	_write_test_file(moon, '[gd_scene format=2]\n\n[node name="Moon Test A1" type="Spatial"]\n')
	var base := dir.plus_file("sector_base.tscn")
	var copy_path := dir.plus_file("sector_copy.tscn")
	_write_test_file(base, '[gd_scene load_steps=2 format=2]\n\n[ext_resource path="%s" type="PackedScene" id=1]\n\n[node name="Sector Test" type="Spatial"]\n\n[node name="SceneAssets" type="Spatial" parent="."]\n\n[node name="Moon Test A1" parent="SceneAssets" instance=ExtResource( 1 )]\n' % moon)
	Directory.new().copy(base, copy_path)
	var placed: Dictionary = _ok(commands.handle("scene_instance", {"path": copy_path, "scene": moon, "name": "Moon Test A1",
		"values": {"translation": {"$": "Vector3", "v": [40000, 0, 0]}}}))
	assert_eq(placed.node, "SceneAssets/Moon Test A12", "A taken name gets a number")
	var copy = load(copy_path).instance()
	assert_eq(copy.get_node("SceneAssets/Moon Test A12").translation, Vector3(40000, 0, 0))
	copy.free()
	_ok(commands.handle("scene_write", {"path": copy_path, "node": "SceneAssets/Moon Test A12", "values": {"translation": {"$": "Vector3", "v": [41000, 0, 0]},
		"rotation_degrees": {"$": "Vector3", "v": [0, 90, 0]}}}))
	copy = load(copy_path).instance()
	var moved: Spatial = copy.get_node("SceneAssets/Moon Test A12")
	assert_eq(moved.translation, Vector3(41000, 0, 0), "Moved and turned in one save: both hold")
	assert_almost_eq(moved.rotation_degrees.y, 90.0, 0.01)
	copy.free()
	for thing in _ok(commands.handle("world_scene", {"path": copy_path})):
		if thing.node == "SceneAssets/Moon Test A12":
			assert_eq(thing.values.rotation_degrees.v, [0.0, 90.0, 0.0], "Read back as round degrees")
	_ok(commands.handle("scene_remove", {"path": copy_path, "node": "SceneAssets/Moon Test A12"}))
	assert_eq(_text(copy_path), _text(base), "Back as it was")
	_clear_dir(dir)


func test_tscn_text_move_node_swaps_siblings_and_respects_only_siblings():
	var TscnText = load("res://tools/devtool/tscn_text.gd")
	var sample := """[gd_scene load_steps=2 format=2]

[ext_resource path="res://a.gd" type="Script" id=1]

[node name="Root" type="Spatial"]

[node name="Assets" type="Spatial" parent="."]

[node name="First" type="Spatial" parent="Assets"]

[node name="FirstChild" type="Spatial" parent="Assets/First"]

[node name="HiddenLayout" type="Spatial" parent="Assets"]

[node name="Second" type="Spatial" parent="Assets"]

[node name="SecondChild" type="Spatial" parent="Assets/Second"]

[node name="Third" type="Spatial" parent="Assets"]

[connection signal="ready" from="." to="." method="_on_ready"]
"""
	var doc = TscnText.new(sample)
	# Cannot move First up
	assert_false(doc.move_node("Assets/First", -1, ["Assets/First", "Assets/Second", "Assets/Third"]))
	# Moving Second up with only_siblings skips HiddenLayout and swaps with First (plus descendants)
	assert_true(doc.move_node("Assets/Second", -1, ["Assets/First", "Assets/Second", "Assets/Third"]))
	var order: Array = []
	for section in doc.sections:
		if doc.is_node(section) and doc._parent_path(section) == "Assets":
			order.append(doc.head_value(section, "name"))
	assert_eq(order, ["Second", "HiddenLayout", "First", "Third"])
	var text_after: String = doc.text()
	assert_true(text_after.find("SecondChild") < text_after.find("FirstChild"), "Descendants move with their parent")
	assert_string_contains(text_after, '[ext_resource path="res://a.gd" type="Script" id=1]')
	assert_string_contains(text_after, '[connection signal="ready" from="." to="." method="_on_ready"]')
	# Cannot move Third down
	assert_false(doc.move_node("Assets/Third", 1, ["Assets/First", "Assets/Second", "Assets/Third"]))
	# Moving Second back down restores exact original text
	assert_true(doc.move_node("Assets/Second", 1, ["Assets/First", "Assets/Second", "Assets/Third"]))
	assert_eq(doc.text(), sample)


func test_tscn_text_rename_node_updates_descendants():
	var TscnText = load("res://tools/devtool/tscn_text.gd")
	var sample := """[gd_scene format=2]

[node name="Root" type="Spatial"]

[node name="Havens" type="Spatial" parent="."]

[node name="Port" type="Spatial" parent="Havens"]

[node name="Child" type="Spatial" parent="Havens/Port"]

[node name="Other" type="Spatial" parent="Havens"]
"""
	var doc = TscnText.new(sample)
	assert_eq(doc.rename_node("Havens/Port", "Other"), "", "Sibling collision rejected")
	assert_eq(doc.rename_node("Havens/Port", "Bad/Name"), "", "Slash rejected")
	var renamed: String = doc.rename_node("Havens/Port", "FreePort")
	assert_eq(renamed, "Havens/FreePort")
	var out: String = doc.text()
	assert_string_contains(out, '[node name="FreePort" type="Spatial" parent="Havens"]')
	assert_string_contains(out, '[node name="Child" type="Spatial" parent="Havens/FreePort"]')
	assert_eq(doc.find_node("Havens/Port"), null)


func test_part_preview_compiles_without_writing():
	var preview: Dictionary = _ok(commands.handle("part_preview", {
		"path": "res://tools/data/part_designs/design_laser_light.tres",
	}))
	assert_eq(preview.id, "preset_laser_light")
	assert_gt(preview.damage, 0.0)
	assert_gt(preview.dps, 0.0)
	assert_gt(preview.mass, 0.0)


func test_sound_slots_includes_ambient_music():
	var slots: Array = _ok(commands.handle("sound_slots", {}))
	var names: Array = []
	for slot in slots:
		names.append(slot.slot)
		if str(slot.slot).begins_with("music."):
			assert_eq(slot.kind, "ambient")
			assert_true(slot.loops, "%s should loop" % slot.slot)
	assert_has(names, "music.stream")
