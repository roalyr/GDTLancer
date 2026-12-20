# Below x1.0 (large monitors) the HUD's and the main menu's buttons, icon-only ones too, shrink with
# the lettering, also when the scale changes while they are shown.

extends GutTest

var MainHUDScene = load("res://scenes/ui/hud/main_hud.tscn")
var MainMenuScene = load("res://scenes/ui/menus/main_menu.tscn")


func after_each():
	get_tree().paused = false  # The main menu pauses the game as it comes in
	get_tree().set_auto_accept_quit(true)
	UiScale.set_factor(1.0)
	UiScale.set_hud_factor(1.0)
	Settings.reset_to_defaults()
	GlobalRefs.main_hud = null


func _sizes(nodes: Array) -> Array:
	var sizes := []
	for node in nodes:
		sizes.append(node.rect_size)
	return sizes


func test_hud_and_menu_buttons_shrink_below_one():
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	var menu = MainMenuScene.instance()
	add_child_autofree(menu)
	menu.visible = true
	for i in range(3):
		yield(get_tree(), "idle_frame")
	var hud_buttons := []
	for path in ["ScreenControls/CenterLeftZone/ButtonMenu", "ScreenControls/CenterLeftZone/ButtonOverlayStellar", "ScreenControls/CenterRightZone/ButtonHideHud", "ScreenControls/CenterRightZone/ButtonCharacter", "ScreenControls/TemporaryToolZone/ButtonTool1"]:
		var node = hud.get_node_or_null(path)
		assert_not_null(node, "Missing HUD button: " + path)
		if node != null:
			hud_buttons.append(node)
	var menu_buttons: Array = menu.get_node("ScreenControls/MainButtonsHBoxContainer").get_children() + [menu.get_node("ScreenControls/ButtonClose")]
	var hud_before := _sizes(hud_buttons)
	var menu_before := _sizes(menu_buttons)

	Settings.set_option("ui_scale", 0.5)
	for i in range(3):
		yield(get_tree(), "idle_frame")
	var hud_after_ui := _sizes(hud_buttons)
	var menu_after_ui := _sizes(menu_buttons)
	for i in range(menu_before.size()):
		assert_almost_eq(menu_after_ui[i].x, menu_before[i].x * 0.5, 1.5, "Menu half as wide: " + menu_buttons[i].name)
		assert_almost_eq(menu_after_ui[i].y, menu_before[i].y * 0.5, 1.5, "Menu half as tall: " + menu_buttons[i].name)
	for i in range(hud_before.size()):
		assert_almost_eq(hud_after_ui[i].x, hud_before[i].x, 1.5, "HUD unchanged by ui_scale: " + hud_buttons[i].name)
		assert_almost_eq(hud_after_ui[i].y, hud_before[i].y, 1.5, "HUD unchanged by ui_scale: " + hud_buttons[i].name)

	Settings.set_option("ui_scale", 1.2)
	Settings.set_option("hud_scale", 0.5)
	for i in range(3):
		yield(get_tree(), "idle_frame")
	var hud_after_hud := _sizes(hud_buttons)
	var menu_after_mixed := _sizes(menu_buttons)
	for i in range(hud_before.size()):
		assert_almost_eq(hud_after_hud[i].x, hud_before[i].x * 0.5, 1.5, "HUD half as wide: " + hud_buttons[i].name)
		assert_almost_eq(hud_after_hud[i].y, hud_before[i].y * 0.5, 1.5, "HUD half as tall: " + hud_buttons[i].name)
	for i in range(menu_before.size()):
		assert_true(menu_after_mixed[i].x > menu_after_ui[i].x, "Menu grew with ui_scale=1.2: " + menu_buttons[i].name)
