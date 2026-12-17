# Tests for Settings: option coercion, exhaust/hit effect gating, legacy bool migration, and the
# headless profile.

extends GutTest


class FakeShip extends Node:
	var player_flag: bool = false

	func is_player() -> bool:
		return player_flag

	func get_engine_thrust() -> Vector3:
		return Vector3.ZERO


func after_each():
	Settings.reset_to_defaults()
	Settings._persist = false
	Settings.use_file = false


func test_set_option_emits_changed_and_coerces_int_to_float():
	watch_signals(Settings)
	Settings.set_option("ui_scale", 1)
	assert_signal_emitted(Settings, "changed")
	var val = Settings.get_option("ui_scale")
	assert_eq(typeof(val), TYPE_REAL)
	assert_almost_eq(val, 1.0, 0.001)


func test_exhausts_and_hit_effects_shown_for_modes():
	var player := FakeShip.new()
	player.player_flag = true
	var npc := FakeShip.new()
	npc.player_flag = false
	var missile := Node.new()
	autofree(player)
	autofree(npc)
	autofree(missile)

	Settings.set_option("engine_exhausts", "all")
	assert_true(Settings.exhausts_shown_for(player))
	assert_true(Settings.exhausts_shown_for(npc))
	assert_true(Settings.exhausts_shown_for(missile))

	Settings.set_option("engine_exhausts", "player")
	assert_true(Settings.exhausts_shown_for(player))
	assert_false(Settings.exhausts_shown_for(npc))
	assert_true(Settings.exhausts_shown_for(missile), "Missiles keep plumes in player mode")

	Settings.set_option("engine_exhausts", "off")
	assert_false(Settings.exhausts_shown_for(player))
	assert_false(Settings.exhausts_shown_for(npc))
	assert_true(Settings.exhausts_shown_for(missile), "Missiles keep plumes in off mode")

	Settings.set_option("hit_effects", "player")
	assert_true(Settings.hit_effects_shown_for(player))
	assert_false(Settings.hit_effects_shown_for(npc))
	Settings.set_option("hit_effects", "off")
	assert_false(Settings.hit_effects_shown_for(player))


func test_migrate_value_converts_legacy_bools():
	assert_eq(Settings.migrate_value("engine_exhausts", true), "all")
	assert_eq(Settings.migrate_value("engine_exhausts", false), "off")
	assert_eq(Settings.migrate_value("hit_effects", true), "all")
	assert_eq(Settings.migrate_value("hit_effects", false), "off")
	assert_eq(Settings.migrate_value("engine_exhausts", "player"), "player")
	assert_eq(Settings.migrate_value("particles", false), false)


func test_apply_headless_profile_sets_low_cost_in_memory_settings():
	Settings.apply_headless_profile()
	assert_false(Settings._persist)
	assert_false(Settings.get_option("particles"))
	assert_eq(Settings.get_option("hit_effects"), "off")
	assert_eq(Settings.get_option("engine_exhausts"), "off")
	assert_eq(Settings.get_option("shadows"), "off")
	assert_almost_eq(float(Settings.get_option("render_scale")), 0.25, 0.001)
	assert_almost_eq(float(Settings.get_option("music")), 0.0, 0.001)
	assert_almost_eq(float(Settings.get_option("effects")), 0.0, 0.001)
