# Tests for the HUD's top strip (AwarenessZone): what it counts and shows.

extends GutTest

const ZoneScene = preload("res://scenes/ui/hud/awareness_zone.tscn")
const Zone = preload("res://src/core/ui/main_hud/awareness_zone.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const Standing = preload("res://src/core/systems/standing.gd")


func after_each():
	GlobalRefs.player_agent_body = null
	Strings.set_language("en")
	UiScale.set_factor(1.0)
	Settings.reset_to_defaults()
	GameState.reset_state()


func test_it_shows_the_target_and_own_state():
	var player = AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	add_child_autofree(player)
	player.hull_max = 100.0
	player.hull = 50.0
	player.power_max = 10.0
	player.power = 10.0
	player.cargo_capacity = 20
	player.cargo = {Constants.FUEL_COMMODITY: 4, "commodity_ore": 6}
	GlobalRefs.player_agent_body = player
	var raider = AgentScript.new()
	raider.faction = "raiders"
	add_child_autofree(raider)
	raider.hull_max = 100.0
	raider.hull = 25.0
	raider.global_transform.origin = Vector3(0, 0, -1500)
	var zone = ZoneScene.instance()
	add_child_autofree(zone)
	zone.target = raider
	zone.target_name = "Raider"
	for line in ["one", "two", "three"]:
		zone.add_radio_line(line)
	zone.refresh()
	assert_true(zone.visible)
	assert_eq(zone.get_node("Layout/TargetRow/Name").text, "[RA] RAIDER", "Its faction's tag first")
	assert_eq(zone.get_node("Layout/TargetRow/Distance").text, "1500")
	assert_almost_eq(zone.get_node("Layout/TargetRow/Hull").value, 0.25, 0.01, "Its hull")
	assert_almost_eq(zone.get_node("Layout/Bars/Hull").value, 0.5, 0.01, "Own hull")
	assert_almost_eq(zone.get_node("Layout/Bars/Cargo").lead, 0.2, 0.01, "The hold: fuel first")
	assert_almost_eq(zone.get_node("Layout/Bars/Cargo").value, 0.3, 0.01, "then the rest of it")
	assert_eq(zone.get_node("Layout/Radio").text, "two\\nthree".c_unescape(), "The last lines only")
	assert_eq(zone.get_node("Layout/TargetRow/Threat").text, Zone.threat_word(player, raider), "How a fight would go")
	var seen: Array = Zone.ships_seen(player, [player, raider])
	assert_eq(seen[0], int(player.detects(raider)))
	zone._process(Constants.HUD_RADIO_FADE + 0.1)
	assert_eq(zone.get_node("Layout/Radio").text, "", "Radio lines fade out")


func test_the_bracket_leaves_the_name_to_the_strip():
	var bracket = load("res://scenes/ui/hud/projected_target_bracket.tscn").instance()
	add_child_autofree(bracket)
	var station = Spatial.new()
	add_child_autofree(station)
	bracket.configure_target(station, "Elace Exchange")
	bracket.set_selected_state(true)
	assert_eq(bracket.get_node("InfoPanel/InfoLabel").text, "Elace Exchange", "No strip: named under the bracket")
	var zone = ZoneScene.instance()
	add_child_autofree(zone)
	bracket._sync_label()
	assert_eq(bracket.get_node("InfoPanel/InfoLabel").text, "", "The strip names it")
	zone.suppressed = true
	bracket._sync_label()
	assert_eq(bracket.get_node("InfoPanel/InfoLabel").text, "Elace Exchange", "Back while the strip is hidden")


func test_a_jump_route_shows_where_it_goes():
	var player = AgentScript.new()
	player.agent_type = "player"
	add_child_autofree(player)
	player.hull_max = 100.0
	player.hull = 100.0
	GlobalRefs.player_agent_body = player
	player.mass = Constants.FUEL_MASS_PER_UNIT * 4.5  # A jump burns 5
	player.cargo = {Constants.FUEL_COMMODITY: 3}
	var route = load("res://src/core/targeting/route_target.gd").new().configure("sector_elace", "sector_vidr", "Vidr", Vector3.UP)
	var zone = ZoneScene.instance()
	add_child_autofree(zone)
	zone.target = route
	zone.refresh()
	assert_eq(zone.get_node("Layout/TargetRow/Name").text, "JUMP TO VIDR")
	assert_eq(zone.get_node("Layout/TargetRow/Distance").text, "FUEL 5 / 3", "The jump's fuel, needed / held")
	assert_eq(zone.get_node("Layout/TargetRow/Distance").get_color("font_color"), TargetKinds.graded(Constants.COLOR_UI_TARGET_HOSTILE), "short of it: warned")
	assert_eq(zone.get_node("Layout/TargetRow").modulate.a, 1.0, "Shown")


class Names:
	var name := "Rock chunk (3)"
	func of(_target) -> String:
		return name


func test_the_targets_name_follows_it():
	var player = AgentScript.new()
	player.agent_type = "player"
	add_child_autofree(player)
	player.hull_max = 100.0
	player.hull = 100.0
	GlobalRefs.player_agent_body = player
	var chunk = Spatial.new()
	add_child_autofree(chunk)
	var names = Names.new()
	var zone = ZoneScene.instance()
	add_child_autofree(zone)
	zone.name_source = funcref(names, "of")
	zone.target = chunk
	zone.target_name = names.name
	zone.refresh()
	assert_eq(zone.get_node("Layout/TargetRow/Name").text, "ROCK CHUNK (3)")
	names.name = "Molten ore (3)"  # Bared
	zone.refresh()
	assert_eq(zone.get_node("Layout/TargetRow/Name").text, "MOLTEN ORE (3)", "Without picking it again")


# The own hull bar flashes red as the hull falls, cooling back to white; a rise or another bar does not.
func test_the_hull_bar_flashes_red_on_a_hit_and_cools_back():
	var zone = ZoneScene.instance()
	add_child_autofree(zone)
	var hull = zone.get_node("Layout/Bars/Hull")
	var energy = zone.get_node("Layout/Bars/Energy")
	assert_true(hull.flash_on_drop)
	assert_false(energy.flash_on_drop, "Only the hull")
	hull.set_value(1.0)
	assert_eq(hull.fill_color(), hull.color, "White at rest")
	hull.set_value(0.8)
	assert_true(hull.fill_color().is_equal_approx(hull.flash_color), "Red the moment it falls")
	hull._process(Constants.HUD_BAR_FLASH_TIME * 0.5)
	var mid: Color = hull.fill_color()
	assert_true(mid.g > hull.flash_color.g and mid.g < hull.color.g, "Cooling")
	hull._process(Constants.HUD_BAR_FLASH_TIME)
	assert_true(hull.fill_color().is_equal_approx(hull.color), "White again")
	assert_false(hull.is_processing())
	hull.set_value(0.9)
	assert_eq(hull.flash, 0.0, "A repair does not flash")
	energy.set_value(0.5)
	assert_eq(energy.flash, 0.0)


func test_ships_seen_counts_four_buckets_including_hostile_vs_peaceful_xenohive():
	var player = AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	add_child_autofree(player)
	var hostile = AgentScript.new()
	hostile.faction = "raiders"
	add_child_autofree(hostile)
	var xeno_peaceful = AgentScript.new()
	xeno_peaceful.faction = Constants.XENOHIVE_FACTION
	add_child_autofree(xeno_peaceful)
	var xeno_hostile = AgentScript.new()
	xeno_hostile.faction = Constants.XENOHIVE_FACTION
	xeno_hostile._hold_grudge(player)
	add_child_autofree(xeno_hostile)
	var allied = AgentScript.new()
	allied.faction = "verdant"
	add_child_autofree(allied)
	Standing.change("verdant", Constants.STANDING_FRIENDLY - Standing.of("verdant"))
	var neutral = AgentScript.new()
	neutral.faction = "violet"
	add_child_autofree(neutral)
	var seen: Array = Zone.ships_seen(player, [player, hostile, xeno_peaceful, xeno_hostile, allied, neutral])
	assert_eq(seen, [5, 2, 1, 1, 1], "Total, hostile (incl. hostile xenohive), peaceful xenohive, allied, neutral")


func test_hud_pips_always_uses_numbers_and_formats_counts():
	var HudPips = load("res://src/core/ui/main_hud/hud_pips.gd")
	var pips = HudPips.new()
	add_child_autofree(pips)
	pips.rect_size = Vector2(200, 26)
	var colors := [
		Constants.COLOR_UI_TARGET_HOSTILE,
		Constants.COLOR_UI_XENOHIVE,
		Constants.COLOR_UI_TARGET_ALLIED,
		Constants.COLOR_UI_TARGET_SIDE_NEUTRAL,
	]
	pips.set_counts([1, 2, 1, 2], colors)
	assert_true(pips.uses_numbers(), "Radar ship indicators always use numbers")
	assert_eq(HudPips.format_count(3), "03")
	assert_eq(HudPips.format_count(99), "99")
	assert_eq(HudPips.format_count(120), "99+")


func test_player_threat_word_uses_1v1_and_uk_words():
	var ToolControllerScript = preload("res://src/core/agents/components/tool_controller.gd")
	var player = AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	player.hull_max = 100.0
	player.hull = 100.0
	add_child_autofree(player)
	var player_laser = UtilityToolTemplate.new()
	player_laser.tool_type = "laser"
	player_laser.damage = 10.0
	player_laser.cycle_time = 1.0
	var p_tools = ToolControllerScript.new()
	p_tools.name = "ToolController"
	player.add_child(p_tools)
	p_tools.set_tools([player_laser])

	var target = AgentScript.new()
	target.faction = "raiders"
	target.hull_max = 100.0
	target.hull = 100.0
	target.global_transform.origin = Vector3(0, 0, -500)
	add_child_autofree(target)
	var t_tools = ToolControllerScript.new()
	t_tools.name = "ToolController"
	target.add_child(t_tools)
	t_tools.set_tools([player_laser])

	assert_eq(Zone.threat_word(player, target), "EVEN")
	# Adding a strong ally near the target must NOT change the player's 1v1 threat word
	var ally = AgentScript.new()
	ally.faction = "raiders"
	ally.hull_max = 2000.0
	ally.hull = 2000.0
	ally.global_transform.origin = Vector3(0, 0, -600)
	add_child_autofree(ally)
	var a_laser = UtilityToolTemplate.new()
	a_laser.tool_type = "laser"
	a_laser.damage = 100.0
	a_laser.cycle_time = 1.0
	var a_tools = ToolControllerScript.new()
	a_tools.name = "ToolController"
	ally.add_child(a_tools)
	a_tools.set_tools([a_laser])
	assert_eq(Zone.threat_word(player, target), "EVEN", "Player HUD threat ignores nearby target allies (1v1)")

	Strings.set_language("uk")
	assert_eq(Strings.word("EASY"), "ЛЕГКО")
	assert_eq(Strings.word("EVEN"), "РІВНО")
	assert_eq(Strings.word("HARD"), "СКЛАДНО")
	assert_eq(Strings.word("DEADLY"), "СМЕРТЕЛЬНО")
	Strings.set_language("en")


func test_hud_bars_never_overlap_caption_at_max_scale_in_uk():
	var was_scale: float = UiScale.hud_factor
	var was_lang: String = Strings.language
	UiScale.set_hud_factor(1.5)
	Strings.set_language("uk")
	var zone = load("res://scenes/ui/hud/awareness_zone.tscn").instance()
	zone.theme = UiScale.hud_theme
	add_child_autofree(zone)
	for bar_path in ["Layout/Bars/Hull", "Layout/Bars/Energy", "Layout/Bars/Cargo", "Layout/StatusRow/Signature"]:
		var bar = zone.get_node(bar_path)
		var font: Font = bar.get_font("font", "Label")
		var text_w: float = font.get_string_size(bar.caption).x
		assert_true(bar.caption_end_x() > text_w, "%s bar start (%.1f) clears caption '%s' (%.1f)" % [bar.name, bar.caption_end_x(), bar.caption, text_w])
	UiScale.set_hud_factor(was_scale)
	Strings.set_language(was_lang)
