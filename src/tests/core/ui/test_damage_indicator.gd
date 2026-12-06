# Tests for DamageIndicator: directional hit arcs, hazard full-ring pulses, fadeout, and clearing.

extends GutTest

const DamageIndicator = preload("res://src/core/ui/main_hud/damage_indicator.gd")


class DummyShip extends Spatial:
	var hull_max: float = 100.0


var _camera: Camera = null
var _player: DummyShip = null
var _indicator: Control = null


func before_each() -> void:
	Settings.reset_to_defaults()
	_camera = Camera.new()
	add_child_autofree(_camera)
	_camera.current = true
	GlobalRefs.main_camera = _camera
	_player = DummyShip.new()
	add_child_autofree(_player)
	GlobalRefs.player_agent_body = _player
	_indicator = DamageIndicator.new()
	add_child_autofree(_indicator)


func after_each() -> void:
	GlobalRefs.player_agent_body = null
	GlobalRefs.main_camera = null
	Settings.reset_to_defaults()


func test_starts_idle_and_ignores_other_ships_or_zero_damage() -> void:
	assert_false(_indicator.is_processing())
	assert_false(_indicator._canvas.visible)
	var other := DummyShip.new()
	add_child_autofree(other)
	EventBus.emit_signal("agent_damaged", other, 50.0, _player)
	EventBus.emit_signal("agent_damaged", _player, 0.0, other)
	assert_false(_indicator.is_processing())
	assert_false(_indicator._canvas.visible)


func test_directional_hit_shows_arc_even_with_fx_off_and_fades_out() -> void:
	Settings.set_option("hit_effects", "off")
	Settings.set_option("particles", false)
	var attacker := DummyShip.new()
	attacker.translation = Vector3(50, 0, -50)
	add_child_autofree(attacker)

	EventBus.emit_signal("agent_damaged", _player, 10.0, attacker)
	assert_true(_indicator.is_processing())
	assert_true(_indicator._canvas.visible)
	assert_true(_indicator.visible, "DamageIndicator.visible stays owned by MainHUD")
	assert_eq(_indicator._hits.size(), 1)
	var first_intensity: float = _indicator._hits[0].intensity
	assert_true(first_intensity >= Constants.DAMAGE_INDICATOR_MIN_INTENSITY)

	EventBus.emit_signal("agent_damaged", _player, 10.0, attacker)
	assert_eq(_indicator._hits.size(), 1, "Repeated hits from same attacker merge")
	assert_gt(_indicator._hits[0].intensity, first_intensity)

	_indicator._process(Constants.DAMAGE_INDICATOR_FADE_TIME + 0.1)
	assert_true(_indicator._hits.empty())
	assert_false(_indicator.is_processing())
	assert_false(_indicator._canvas.visible)


func test_hazard_damage_pulses_full_ring_and_clears_on_dock_or_unload() -> void:
	EventBus.emit_signal("agent_damaged", _player, 25.0, null)
	assert_true(_indicator.is_processing())
	assert_true(_indicator._canvas.visible)
	assert_gt(_indicator._ring_intensity, 0.0)
	assert_true(_indicator._hits.empty())

	EventBus.emit_signal("player_docked", "home")
	assert_false(_indicator.is_processing())
	assert_false(_indicator._canvas.visible)
	assert_eq(_indicator._ring_intensity, 0.0)

	EventBus.emit_signal("agent_damaged", _player, 25.0, null)
	assert_true(_indicator._canvas.visible)
	EventBus.emit_signal("zone_unloading", null)
	assert_false(_indicator.is_processing())
	assert_false(_indicator._canvas.visible)
