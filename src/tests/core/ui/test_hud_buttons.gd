# Tests for the HUD debug button (the readout and its map), main menu close and HUD dock button.

extends GutTest

var MainHUDScene = load("res://scenes/ui/hud/main_hud.tscn")
var MainMenuScene = load("res://scenes/ui/menus/main_menu.tscn")


func after_each() -> void:
	get_tree().paused = false
	get_tree().set_auto_accept_quit(true)
	GlobalRefs.main_hud = null
	GlobalRefs.main_camera = null
	GlobalRefs.player_agent_body = null
	GlobalRefs.current_zone = null
	Settings.reset_to_defaults()
	GameState.reset_state()


func test_button_debug_toggles_the_readout() -> void:
	var root = Node.new()
	add_child_autofree(root)

	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera

	var hud = MainHUDScene.instance()
	root.add_child(hud)
	yield(get_tree(), "idle_frame")

	var button_debug: TextureButton = hud.get_node("ScreenControls/CenterLeftZone/ButtonDebug")
	assert_false(hud.debug_tools.visible, "The debug window starts hidden.")

	button_debug.emit_signal("pressed")
	assert_true(hud.debug_tools.visible, "The debug button opens it")
	assert_true(get_tree().paused, "and pauses the game.")
	for block in ["Block_Ship", "Block_Tools", "Block_Target", "Block_World", "Block_Render", "Block_Frame"]:
		assert_ne(hud.debug_tools._list.get_node(block + "/Text").text, "", "Every block is filled: " + block)

	hud.debug_tools.get_node("Panel/Overflow/Layout/Header/ButtonClose").emit_signal("pressed")
	assert_false(hud.debug_tools.visible, "CLOSE shuts it")
	assert_false(get_tree().paused, "and unpauses the game.")


func test_the_eye_button_hides_the_whole_hud_and_the_dot_brings_it_back() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var eye: Control = hud.get_node("ScreenControls/CenterRightZone/ButtonHideHud")
	eye.emit_signal("pressed")
	assert_true(hud.hud_hidden)
	assert_false(hud.get_node("ScreenControls").visible, "The controls, the eye button with them,")
	assert_false(hud.get_node("ProjectedTargetOverlay").visible, "the brackets")
	assert_false(hud.threat_ring.visible, "and the threat ring go")
	var dot: Control = hud.get_node("HudDot")
	assert_true(dot.visible, "A dot is left")
	assert_eq(dot.rect_global_position, eye.rect_global_position, "where the eye button was")
	dot.emit_signal("pressed")
	assert_false(hud.hud_hidden)
	assert_true(hud.get_node("ScreenControls").visible, "and brings the HUD back")
	assert_false(dot.visible)
	hud.toggle_hud()
	EventBus.emit_signal("player_docked", "home")
	assert_false(hud.hud_hidden, "Docking shows it again")
	GameState.player_docked_at = ""


func _key(action: String) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	return event


func test_keys_press_their_buttons_and_tools_are_numbered() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	assert_eq(hud.key_button(_key("command_dock")), hud.button_dock, "D docks")
	assert_eq(hud.key_button(_key("command_interact")), hud.button_interact, "I interacts")
	for button in hud.tool_buttons:
		button.visible = false
	hud.button_lance.visible = true
	hud.button_safety.visible = true
	hud._layout_tool_rows()
	assert_eq(hud.key_button(_key("tool_1")), hud.button_lance, "1: the first shown, whatever it is")
	assert_eq(hud.key_button(_key("tool_2")), hud.button_safety, "2: the next shown")
	assert_null(hud.key_button(_key("tool_3")), "None past the shown ones")
	assert_eq([hud.button_lance.get_node("Key").text, hud.button_safety.get_node("Key").text], ["1", "2"])
	assert_eq(hud.button_afterburner.get_node("Key").text, "", "A hidden one has no number")
	assert_true(hud.button_lance.get_node("Key").get_font("font").size < hud.button_lance.get_node("Label").get_font("font").size, "Shortcut key is smaller than the tool label")
	for action in ["command_approach", "command_flee", "command_orbit", "toggle_free_flight", "command_stop", "command_dock", "command_interact"]:
		assert_true(InputMap.has_action(action), "The key on each flight button is bound: " + action)
	for n in range(1, 11):
		assert_true(InputMap.has_action("tool_%d" % n))


func test_the_hud_look_tints_the_hud_not_its_windows() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	Settings.set_option("hud_preset", "dim")
	var dim: Dictionary = Constants.hud_preset("dim")
	var look := Color(dim.tint.r, dim.tint.g, dim.tint.b, dim.alpha)
	for part in [hud.get_node("ScreenControls"), hud.get_node("ProjectedTargetOverlay"), hud.threat_ring]:
		assert_eq(part.modulate, look, "Dim: " + part.name)
	assert_eq(hud.modulate, Color(1, 1, 1, 1), "The HUD's root, over its windows, untinted")
	for window in [hud.fitting_window, hud.ship_window, hud.pilot_window, hud.interaction_window, hud.map_window]:
		assert_eq(window.modulate, Color(1, 1, 1, 1), "and the windows: " + window.name)
	Settings.reset_to_defaults()


func test_debug_overlay_opens_the_debug_map() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	GameState.current_sector_id = Constants.INITIAL_SECTOR_ID

	assert_false(hud.debug_tools.visible, "The debug window starts closed.")
	hud.debug_tools.open_map()
	assert_true(hud.debug_tools.visible, "Opening the MAP tab shows the debug window")
	var debug_map: Control = hud.debug_tools._debug_map
	assert_true(debug_map.visible, "and embeds the debug map")
	var content: Spatial = debug_map.get_node("MapArea/ViewportContainer/Viewport/MapContent")
	for sector_id in TemplateDatabase.locations:
		var marker: Spatial = content.get_node("Sector_" + sector_id)
		assert_eq(marker.translation, TemplateDatabase.locations[sector_id].global_position - TemplateDatabase.locations[Constants.INITIAL_SECTOR_ID].global_position,
			"Each sector sits at its global position, centred on the current one: " + sector_id)
	assert_not_null(content.get_node_or_null("Routes"), "with the jump routes between them.")

	hud.debug_tools.get_node("Panel/Overflow/Layout/Header/ButtonClose").emit_signal("pressed")
	assert_false(hud.debug_tools.visible, "Close shuts it")
	yield(get_tree(), "idle_frame")
	assert_eq(content.get_child_count(), 0, "and clears the map.")


func test_main_menu_close_hides_and_unpauses_live_session() -> void:
	GameState.current_sector_id = "sector_elace"

	var main_menu = MainMenuScene.instance()
	add_child_autofree(main_menu)
	main_menu._show_menu()

	assert_true(main_menu.visible, "MainMenu should be visible after showing the live-session menu.")
	assert_true(get_tree().paused, "Showing the main menu during a live session should pause gameplay.")

	var close_button: BaseButton = main_menu.get_node("ScreenControls/ButtonClose")
	close_button.emit_signal("pressed")

	assert_false(main_menu.visible, "MainMenu close should dismiss the menu during a live session.")
	assert_false(get_tree().paused, "MainMenu close should unpause gameplay during a live session.")


# Before a game there is nothing to save: Save is greyed out and pressing it offers no slots.
func test_main_menu_save_needs_a_game() -> void:
	GameState.current_sector_id = ""
	var main_menu = MainMenuScene.instance()
	add_child_autofree(main_menu)
	main_menu._show_menu()
	var save_button: BaseButton = main_menu.get_node("ScreenControls/MainButtonsHBoxContainer/ButtonSaveGame")
	assert_true(save_button.disabled, "No game: Save is greyed out")
	assert_false(main_menu.get_node("ScreenControls/ButtonClose").visible, "and CLOSE is not shown: there is nothing to go back to")
	main_menu._on_save_game_pressed()
	assert_eq(_prompts(main_menu), 0, "and offers no slots")
	GameState.current_sector_id = "sector_elace"
	main_menu._show_menu()
	assert_false(save_button.disabled, "A game running: Save is there")
	assert_true(main_menu.get_node("ScreenControls/ButtonClose").visible, "and so is CLOSE")


# New during a game asks first (unsaved play is lost); before one it starts at once.
func test_main_menu_new_asks_during_a_game() -> void:
	GameState.current_sector_id = "sector_elace"
	var main_menu = MainMenuScene.instance()
	add_child_autofree(main_menu)
	main_menu._show_menu()
	watch_signals(EventBus)
	main_menu._on_new_game_pressed()
	assert_signal_not_emitted(EventBus, "new_game_requested", "During a game: not at once")
	assert_eq(_prompts(main_menu), 1, "a prompt asks")
	main_menu._on_new_game_chosen("cancel")
	assert_signal_not_emitted(EventBus, "new_game_requested", "Cancel keeps the game")
	main_menu._on_new_game_chosen("new")
	assert_signal_emitted(EventBus, "new_game_requested", "NEW GAME starts one")


func test_main_menu_clock_text() -> void:
	assert_eq(load("res://src/core/ui/main_menu/main_menu.gd").clock_text({"hour": 7, "minute": 5}), "07:05")


func _prompts(menu: Node) -> int:
	var count: int = 0
	for child in menu.get_children():
		if child.get_script() == preload("res://src/core/ui/helpers/prompt_dialog.gd"):
			count += 1
	return count


func test_main_hud_dock_button_requests_dock_from_player_controller() -> void:
	var root = Node.new()
	add_child_autofree(root)

	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera

	var hud = MainHUDScene.instance()
	root.add_child(hud)
	yield(get_tree(), "idle_frame")

	GameState.player_docked_at = ""
	watch_signals(EventBus)

	hud._on_ButtonDock_pressed()
	yield(get_tree(), "idle_frame")

	assert_signal_emitted(EventBus, "player_dock_pressed", "MainHUD dock button should route docking through the player controller.")

	GameState.player_docked_at = "station_elace_home"
	hud._update_dock_button_label()
	assert_eq(hud.label_button_dock.text, "UNDOCK", "Docked: the button undocks (mouse-only players need a way out).")
	hud._on_ButtonDock_pressed()
	assert_signal_emitted(EventBus, "player_undocked")


class FakeTools extends Node:
	var count := 11

	func get_tool_count() -> int:
		return count

	func get_tool(_index: int) -> Resource:
		var laser = UtilityToolTemplate.new()
		laser.tool_name = "Laser"
		return laser

	func is_active(_index: int) -> bool:
		return false


func test_every_tool_gets_a_button_in_rows_of_eight() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var player := Spatial.new()
	add_child_autofree(player)
	var tools := FakeTools.new()
	tools.name = "ToolController"
	player.add_child(tools)
	GlobalRefs.player_agent_body = player
	hud._update_tool_buttons()
	hud.button_lance.visible = false
	hud.button_afterburner.visible = false
	hud._layout_tool_rows()
	GlobalRefs.player_agent_body = null  # Before the HUD's next frame asks the fake ship for more
	assert_eq(hud.tool_buttons.size(), 11, "A button per tool, however many")
	var zone: Control = hud.get_node("ScreenControls/TemporaryToolZone")
	var upper: Control = hud.get_node("ScreenControls/TemporaryToolRow2")
	assert_eq(upper.get_child_count(), 8, "The first eight in the row above")
	assert_eq(hud.tool_buttons[0].get_parent(), upper)
	assert_eq(hud.tool_buttons[10].get_parent(), zone, "the rest in the bottom row")
	watch_signals(EventBus)
	hud.tool_buttons[10].emit_signal("pressed")
	assert_signal_emitted_with_parameters(EventBus, "player_tool_pressed", [10])  # The eleventh button works the eleventh tool
	tools.count = 2
	GlobalRefs.player_agent_body = player
	hud._update_tool_buttons()
	hud._layout_tool_rows()
	GlobalRefs.player_agent_body = null
	assert_eq(hud.tool_buttons[0].get_parent(), zone, "Back to one row")


func test_ship_info_shows_the_power_flow() -> void:
	var player := Spatial.new()
	var script := GDScript.new()
	script.source_code = "extends Spatial\nvar power_regen = 10.0\nvar power_max = 100.0\nvar fit_stats = {\"shroud_mass\": 100.0, \"afterburner_thrust\": 100000.0}\n"
	script.reload()
	player.set_script(script)
	add_child_autofree(player)
	var tools := FakeTools.new()
	tools.count = 2
	tools.name = "ToolController"
	player.add_child(tools)
	var text: String = load("res://src/core/ui/main_hud/main_hud.gd").describe_power_flow(player)
	var laser = UtilityToolTemplate.new()
	var draw: float = 2.0 * laser.power_per_cycle / laser.cycle_time
	assert_string_contains(text, "REACTOR +%.1f/s" % (10.0 + Constants.LAW_SHROUD_POWER_PER_KG * 100.0))
	assert_string_contains(text, "SHROUD -%.1f/s" % (Constants.LAW_SHROUD_POWER_PER_KG * 100.0))
	assert_string_contains(text, "TOOLS ON -%.1f/s" % draw)
	assert_string_contains(text, "NET -%.1f/s" % (draw - 10.0))
	assert_string_contains(text, "AFTERBURNER -%.1f/s" % (100.0 * Constants.LAW_AFTERBURNER_POWER_PER_KN))


func test_docking_view_shows_the_power_flow_too() -> void:
	var ship := Spatial.new()
	var script := GDScript.new()
	script.source_code = "extends Spatial\nvar power_regen = 10.0\nvar power_max = 100.0\nvar mass = 3000.0\nvar fit_stats = {\"hull\": 100.0, \"power_capacity\": 100.0, \"power_regen\": 10.0, \"cargo_capacity\": 10.0, \"linear_thrust\": 300000.0, \"signature\": 2000.0, \"sensor_strength\": 1.0}\n"
	script.reload()
	ship.set_script(script)
	add_child_autofree(ship)
	var tools := FakeTools.new()
	tools.count = 1
	tools.name = "ToolController"
	ship.add_child(tools)
	var text: String = load("res://src/core/ui/fitting_window/fitting_window.gd").describe_stats(ship)
	assert_string_contains(text, "POWER FLOW   REACTOR +10.0/s   TOOLS ON -")


class FakeWeaponTools extends Node:
	var items: Array = []

	func get_tool_count() -> int:
		return items.size()

	func get_tool(index: int) -> Resource:
		return items[index]

	func is_active(_index: int) -> bool:
		return false


func test_weapon_tool_buttons_show_range_pip_when_target_in_max_range() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")

	var player := Spatial.new()
	add_child_autofree(player)
	var laser := UtilityToolTemplate.new()
	laser.tool_type = "laser"
	laser.tool_name = "Laser"
	laser.optimal_range = 300.0
	laser.falloff = 150.0  # Max range 600 m
	var missile := UtilityToolTemplate.new()
	missile.tool_type = "missile"
	missile.tool_name = "Missile"
	missile.optimal_range = 1400.0
	missile.falloff = 300.0  # Max range 2000 m
	var harpoon := UtilityToolTemplate.new()
	harpoon.tool_type = "harpoon"
	harpoon.tool_name = "Harpoon"
	harpoon.optimal_range = 600.0
	harpoon.falloff = 200.0  # Max range 1000 m, not a weapon
	var tools := FakeWeaponTools.new()
	tools.name = "ToolController"
	tools.items = [laser, missile, harpoon]
	player.add_child(tools)
	GlobalRefs.player_agent_body = player

	hud._current_target = null
	hud._update_tool_buttons()
	assert_false(hud.tool_buttons[0].get_node("RangePip").visible, "No target: laser pip hidden")
	assert_false(hud.tool_buttons[1].get_node("RangePip").visible, "No target: missile pip hidden")
	assert_false(hud.tool_buttons[2].get_node("RangePip").visible, "No target: harpoon pip hidden")

	var target := Spatial.new()
	add_child_autofree(target)
	target.global_transform.origin = Vector3(0, 0, -1200)
	hud._current_target = target
	hud._update_tool_buttons()
	assert_false(hud.tool_buttons[0].get_node("RangePip").visible, "1200 m > 600 m: laser pip hidden")
	assert_true(hud.tool_buttons[1].get_node("RangePip").visible, "1200 m <= 2000 m: missile pip visible")
	assert_false(hud.tool_buttons[2].get_node("RangePip").visible, "Harpoon is not a weapon: pip hidden")

	target.global_transform.origin = Vector3(0, 0, -400)
	hud._update_tool_buttons()
	assert_true(hud.tool_buttons[0].get_node("RangePip").visible, "400 m <= 600 m: laser pip visible")
	assert_true(hud.tool_buttons[1].get_node("RangePip").visible, "400 m <= 2000 m: missile pip visible")
	assert_false(hud.tool_buttons[2].get_node("RangePip").visible, "Harpoon is not a weapon: pip still hidden")

	hud._current_target = null
	hud._update_tool_buttons()
	assert_false(hud.tool_buttons[0].get_node("RangePip").visible, "Target cleared: laser pip hidden")
	assert_false(hud.tool_buttons[1].get_node("RangePip").visible, "Target cleared: missile pip hidden")
	assert_false(hud.tool_buttons[2].get_node("RangePip").visible, "Target cleared: harpoon pip hidden")


class FakePDShip extends Spatial:
	var pd_ammo: int = 36
	var pd_cap: int = 0
	var pd_enabled: bool = true

	func get_pd_ammo_capacity() -> int:
		return pd_cap


func test_pd_button_shows_ammo_and_toggles_enabled() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var prev_body = GlobalRefs.player_agent_body
	var ship := FakePDShip.new()
	add_child_autofree(ship)
	GlobalRefs.player_agent_body = ship
	hud._update_pd_button()
	assert_false(hud.button_pd.visible, "Hidden without PD module")
	ship.pd_cap = 40
	hud._update_pd_button()
	assert_true(hud.button_pd.visible, "Visible with PD module")
	assert_string_contains(hud.button_pd.get_node("Label").text, "36/40")
	hud.button_pd.emit_signal("pressed")
	assert_false(ship.pd_enabled, "Pressing ButtonPD toggles pd_enabled off")
	hud.button_pd.emit_signal("pressed")
	assert_true(ship.pd_enabled, "Pressing ButtonPD again toggles pd_enabled on")
	GlobalRefs.player_agent_body = prev_body


class FakeDecoyShip extends Spatial:
	var decoys: int = 3
	var decoy_cap: int = 0
	var decoys_enabled: bool = true

	func get_decoy_capacity() -> int:
		return decoy_cap


func test_decoy_button_shows_ammo_and_toggles_enabled() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var prev_body = GlobalRefs.player_agent_body
	var ship := FakeDecoyShip.new()
	add_child_autofree(ship)
	GlobalRefs.player_agent_body = ship
	hud._update_decoy_button()
	assert_false(hud.button_decoy.visible, "Hidden without decoy launcher")
	ship.decoy_cap = 4
	hud._update_decoy_button()
	assert_true(hud.button_decoy.visible, "Visible with decoy launcher")
	assert_string_contains(hud.button_decoy.get_node("Label").text, "3/4")
	hud.button_decoy.emit_signal("pressed")
	assert_false(ship.decoys_enabled, "Pressing ButtonDecoy toggles decoys_enabled off")
	hud.button_decoy.emit_signal("pressed")
	assert_true(ship.decoys_enabled, "Pressing ButtonDecoy again toggles decoys_enabled on")
	GlobalRefs.player_agent_body = prev_body


