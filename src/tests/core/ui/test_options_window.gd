# Tests for the Options window and Settings: it pauses while open, each button steps its option,
# and options reach who applies them (HUD look, hit effects).

extends GutTest

const OptionsScene = preload("res://scenes/ui/menus/options_window.tscn")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const TabLook = preload("res://src/core/ui/helpers/tab_look.gd")


const AudioBuses = preload("res://src/core/sound/audio_buses.gd")


func after_each():
	UiScale.set_factor(1.0)
	UiScale.set_hud_factor(1.0)
	Settings.reset_to_defaults()
	AudioBuses.apply()
	Strings.set_language("en")
	get_tree().paused = false


func test_it_pauses_while_open_and_puts_the_pause_back():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	window.open()
	assert_true(window.visible)
	assert_true(get_tree().paused, "Open: paused")
	window.close()
	assert_false(get_tree().paused, "Closed: as it was")
	get_tree().paused = true
	window.open()
	window.close()
	assert_true(get_tree().paused, "Opened from a paused menu: still paused")


func test_buttons_step_their_options():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	window.step("particles")
	assert_false(Settings.get_option("particles"))
	assert_eq(window.row_text("ButtonParticles"), "PARTICLES: OFF")
	var value: Label = window.get_node("Panel/Overflow/Layout/Body/Scroll/List/ButtonParticles/Row/Value")
	assert_eq(value.theme_type_variation, "LargeOffLabel", "OFF reads grey")
	window.step("particles")
	assert_eq(value.theme_type_variation, "LargeValueLabel", "and ON yellow")
	window.step("render_scale")
	assert_eq(Settings.get_option("render_scale"), Constants.RENDER_SCALE_STEPS[1])
	assert_eq(window.row_text("ButtonRenderScale"), "RENDER SCALE: X0.75")
	window.step("hud_preset")
	assert_eq(Settings.get_option("hud_preset"), Constants.HUD_PRESET_ORDER[1])
	window.step("hud_scale")
	assert_eq(Settings.get_option("hud_scale"), Constants.UI_SCALE_STEPS[1])
	assert_eq(window.row_text("ButtonHudScale"), "HUD SCALE: X1.1")
	window.step("dynamic_lights")
	assert_eq(Settings.get_option("dynamic_lights"), "few")
	assert_eq(window.row_text("ButtonDynamicLights"), "DYNAMIC LIGHTS: FEW")
	window.step("shadows")
	assert_eq(Settings.get_option("shadows"), "medium")
	assert_eq(window.row_text("ButtonShadows"), "SHADOW RANGE: MEDIUM")
	window.step("shadow_quality")
	assert_eq(Settings.get_option("shadow_quality"), "high")
	assert_eq(window.row_text("ButtonShadowQuality"), "SHADOW QUALITY: HIGH")
	window.step("glow")
	assert_true(Settings.get_option("glow"))
	assert_eq(window.row_text("ButtonGlow"), "GLOW: ON")
	window.step("engine_exhausts")
	assert_eq(Settings.get_option("engine_exhausts"), "player")
	assert_eq(window.row_text("ButtonExhausts"), "ENGINE EXHAUSTS: PLAYER ONLY")
	window.step("engine_exhausts")
	assert_eq(Settings.get_option("engine_exhausts"), "off")
	assert_eq(window.row_text("ButtonExhausts"), "ENGINE EXHAUSTS: OFF")
	assert_eq(Settings.migrate_value("engine_exhausts", true), "all")
	assert_eq(Settings.migrate_value("engine_exhausts", false), "off")
	window.step("hit_effects")
	assert_eq(Settings.get_option("hit_effects"), "player")
	assert_eq(window.row_text("ButtonHitEffects"), "HIT EFFECTS: PLAYER ONLY")
	window.step("hit_effects")
	assert_eq(Settings.get_option("hit_effects"), "off")
	assert_eq(window.row_text("ButtonHitEffects"), "HIT EFFECTS: OFF")
	assert_eq(Settings.migrate_value("hit_effects", true), "all")
	assert_eq(Settings.migrate_value("hit_effects", false), "off")


func test_every_option_is_in_one_tab_and_tabs_show_their_own():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	var seen := {}
	for category in window.CATEGORIES:
		for name in category[1]:
			assert_false(seen.has(name), name + " is in one tab only")
			seen[name] = true
	for name in window.OPTIONS:
		assert_true(seen.has(name), name + " has a tab")
	window.show_tab("sound")
	assert_true(window.get_node("Panel/Overflow/Layout/Body/Scroll/List/ButtonMusic").visible, "SOUND shows the music")
	assert_false(window.get_node("Panel/Overflow/Layout/Body/Scroll/List/ButtonParticles").visible, "and not the particles")
	assert_eq(window.get_node("Panel/Overflow/Layout/Tabs/Tab_sound").text, "SOUND")
	assert_eq(window.row_text("ButtonHudLook"), "HUD LOOK: NORMAL", "The standard look reads NORMAL")


func test_hud_look_greys_the_marks():
	var red: Color = TargetKinds.side_color("hostile")
	assert_eq(red, Constants.COLOR_UI_TARGET_HOSTILE, "Standard: as they are")
	Settings.set_option("hud_preset", "dim")
	var dim: Color = TargetKinds.side_color("hostile")
	assert_true(dim.r - dim.g < red.r - red.g, "Less saturated")


func test_hit_effects_off_hides_scars_and_makes_none():
	var AgentScript = load("res://src/core/agents/agent.gd")
	var player = AgentScript.new()
	player.agent_type = "player"
	add_child_autofree(player)
	var ai = AgentScript.new()
	ai.agent_type = "ai"
	add_child_autofree(ai)
	Settings.set_option("hit_effects", "all")
	assert_true(Settings.hit_effects_shown_for(player))
	assert_true(Settings.hit_effects_shown_for(ai))
	Settings.set_option("hit_effects", "player")
	assert_true(Settings.hit_effects_shown_for(player))
	assert_false(Settings.hit_effects_shown_for(ai))
	Settings.set_option("hit_effects", "off")
	assert_false(Settings.hit_effects_shown_for(player))
	assert_false(Settings.hit_effects_shown_for(ai))
	var scars = Spatial.new()
	player._hull_scars = scars
	add_child_autofree(scars)
	player.set_hit_effects(false)
	assert_false(scars.visible)
	player.set_hit_effects(true)
	assert_true(scars.visible)


func test_settings_never_touch_the_file_in_tests():
	Settings.set_option("particles", false)
	assert_false(Settings._persist, "Tests run on the defaults and write nothing")


func test_volumes_step_down_to_off_and_set_their_buses():
	var AudioBuses = load("res://src/core/sound/audio_buses.gd")
	var window = OptionsScene.instance()
	add_child_autofree(window)
	assert_eq(window.row_text("ButtonEffects"), "SOUND EFFECTS: 100%")
	window.step("effects")
	assert_eq(Settings.get_option("effects"), Constants.VOLUME_STEPS[1])
	assert_eq(window.row_text("ButtonEffects"), "SOUND EFFECTS: 75%")
	Settings.set_option("music", 0.0)
	assert_eq(window.row_text("ButtonMusic"), "MUSIC: OFF")
	AudioBuses.apply()
	var music: int = AudioServer.get_bus_index("Music")
	var effects: int = AudioServer.get_bus_index("Effects")
	assert_true(music > 0 and effects > 0, "The game's buses (default_bus_layout.tres)")
	assert_true(AudioServer.is_bus_mute(music), "Music at 0: muted")
	assert_false(AudioServer.is_bus_mute(effects))
	assert_almost_eq(AudioServer.get_bus_volume_db(effects), linear2db(0.75), 0.01)
	Settings.reset_to_defaults()
	AudioBuses.apply()
	assert_false(AudioServer.is_bus_mute(music), "Back to full")


func test_the_right_half_tells_of_the_row_tapped():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	var info: Node = window.get_node("Panel/Overflow/Layout/Body/Info")
	assert_eq(info.get_node("Title").text, "GAME", "A tab's own words first")
	window.step("autolevel")
	assert_eq(info.get_node("Title").text, "AUTOLEVEL")
	assert_eq(info.get_node("Text").text, Strings.t("options.autolevel.about"))
	assert_null(info.get_node_or_null("Value"), "Its value is on its row only")
	assert_eq(window.row_text("ButtonAutolevel"), "AUTOLEVEL: OFF")


func test_the_language_switches_every_word_at_once():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	Settings.set_option("language", "uk")
	assert_eq(window.get_node("Panel/Overflow/Layout/Header/Title").text, "НАЛАШТУВАННЯ")
	assert_eq(window.row_text("ButtonParticles"), "ЧАСТИНКИ: УВІМК")
	Settings.set_option("language", "en")
	assert_eq(window.row_text("ButtonParticles"), "PARTICLES: ON")


# Every window marks its open tab the one way (TabLook): the open look, whose amber is the theme's.
func test_the_open_tab_is_amber():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	window.show_tab("sound")
	var tabs: Node = window.get_node("Panel/Overflow/Layout/Tabs")
	var open: Button = tabs.get_node("Tab_sound")
	var shut: Button = tabs.get_node("Tab_game")
	assert_eq(open.text, "SOUND")
	assert_eq(open.theme_type_variation, "LargeTabButtonOpen")
	assert_eq(shut.text, "GAME")
	assert_eq(shut.theme_type_variation, "LargeTabButton")
	assert_eq(open.get_color("font_color"), Color(1, 0.82, 0.45, 1), "Amber, from the theme")
	assert_eq(shut.get_color("font_color"), Color(1, 1, 1, 1))
	var button := Button.new()
	add_child_autofree(button)
	button.theme_type_variation = "TabButton"
	TabLook.show(button, "MAP", true)
	TabLook.show(button, "MAP", true)
	assert_eq(button.theme_type_variation, "TabButtonOpen", "Shown open twice: still one suffix")
	TabLook.show(button, "MAP", false)
	assert_eq([button.text, button.theme_type_variation], ["MAP", "TabButton"])


func test_wreck_lod_and_max_hull_marks_step_and_format():
	var window = OptionsScene.instance()
	add_child_autofree(window)
	assert_eq(window.row_text("ButtonWreckLod"), "WRECK LOD: LOD0")
	window.step("wreck_lod")
	assert_eq(Settings.get_option("wreck_lod"), 1)
	assert_eq(window.row_text("ButtonWreckLod"), "WRECK LOD: LOD1")
	assert_eq(window.row_text("ButtonMaxHullMarks"), "MAX HULL MARKS: 512")
	window.step("max_hull_marks")
	assert_eq(Settings.get_option("max_hull_marks"), 256)
	assert_eq(window.row_text("ButtonMaxHullMarks"), "MAX HULL MARKS: 256")
	window.step("max_hull_marks")
	assert_eq(Settings.get_option("max_hull_marks"), 128)
	window.step("max_hull_marks")
	assert_eq(Settings.get_option("max_hull_marks"), 1024)


func test_space_dust_is_decoupled_from_particles():
	var WorldRendering = load("res://src/scenes/game_world/world_rendering.gd")
	var DustScript = load("res://src/scenes/camera/components/camera_particles_controller.gd")
	var cam := Camera.new()
	add_child_autofree(cam)
	var dust = DustScript.new()
	cam.add_child(dust)
	var other_fx := CPUParticles.new()
	add_child_autofree(other_fx)
	var wr = WorldRendering.new()
	add_child_autofree(wr)

	assert_true(dust.visible, "Space dust starts visible")
	assert_true(other_fx.visible, "Other FX particles start visible")

	Settings.set_option("particles", false)
	assert_true(dust.visible, "Disabling Particles leaves Space Dust visible")
	assert_false(other_fx.visible, "Disabling Particles hides other FX particles")

	Settings.set_option("space_dust", false)
	assert_false(dust.visible, "Disabling Space Dust hides Space Dust")

	Settings.set_option("particles", true)
	assert_false(dust.visible, "Enabling Particles keeps Space Dust off while Space Dust is off")
	assert_true(other_fx.visible, "Enabling Particles restores other FX particles")

	Settings.set_option("space_dust", true)
	assert_true(dust.visible, "Enabling Space Dust shows Space Dust again")


func test_all_tab_headers_share_large_tab_font():
	var theme: Theme = load("res://assets/themes/main_theme.tres")
	var large_tab_font: Font = theme.get_font("font", "LargeTabButton")
	assert_eq(theme.get_font("font", "TabButton"), large_tab_font, "TabButton uses the same font as LargeTabButton")
	assert_eq(theme.get_font("font", "TabButtonOpen"), large_tab_font, "TabButtonOpen uses the same font as LargeTabButton")
	assert_eq(theme.get_font("font", "LargeTabButtonOpen"), large_tab_font, "LargeTabButtonOpen uses the same font as LargeTabButton")
