# Parity test for headless evolution mode: purely cosmetic effects are skipped while FuelLeakEffect
# physics pressure, decay in _physics_process, signature, and off-center thrust remain identical.

extends GutTest

const Agent = preload("res://src/core/agents/agent.gd")
const ToolController = preload("res://src/core/agents/components/tool_controller.gd")
const FuelLeakScene = preload("res://scenes/prefabs/effects/fuel_leak.tscn")
const WorldRendering = preload("res://src/scenes/game_world/world_rendering.gd")


func after_each() -> void:
	if get_tree().has_meta(WorldRendering.HEADLESS_SIM_META):
		get_tree().remove_meta(WorldRendering.HEADLESS_SIM_META)
	Settings.reset_to_defaults()


func _make_leak(headless: bool) -> Spatial:
	if headless:
		get_tree().set_meta(WorldRendering.HEADLESS_SIM_META, true)
	else:
		if get_tree().has_meta(WorldRendering.HEADLESS_SIM_META):
			get_tree().remove_meta(WorldRendering.HEADLESS_SIM_META)
	var leak = FuelLeakScene.instance()
	leak.outward = Vector3.RIGHT
	add_child_autofree(leak)
	return leak


func test_fuel_leak_decays_in_physics_process_and_matches_headless_parity() -> void:
	var normal_leak = _make_leak(false)
	var headless_leak = _make_leak(true)
	assert_false(headless_leak.is_processing(), "Headless leak skips _process visuals")
	for _i in range(30):
		normal_leak._physics_process(1.0 / 30.0)
		headless_leak._physics_process(1.0 / 30.0)
	assert_almost_eq(headless_leak.get_pressure(), normal_leak.get_pressure(), 0.0001, "Pressure matches exactly")
	assert_lt(headless_leak.get_pressure(), 1.0, "Pressure decays via _physics_process")


func test_headless_sim_skips_cosmetic_spawns_but_keeps_fuel_leak_damage() -> void:
	get_tree().set_meta(WorldRendering.HEADLESS_SIM_META, true)
	var ship = Agent.new()
	ship.faction = "verdant"
	ship.hull = 100.0
	ship.hull_max = 100.0
	var tools = ToolController.new()
	tools.name = "ToolController"
	ship.add_child(tools)
	add_child_autofree(ship)
	ship._add_smoulder(Vector3.ZERO, Vector3.UP, 25.0)
	ship._update_damage_trails()
	ship._spawn_explosion()
	assert_eq(ship.get_smoulder_count(), 0, "Smoulders skipped in headless sim")
	assert_eq(ship.get_damage_trail_count(), 0, "Damage trails skipped in headless sim")
	tools._spawn_beam(ship, Vector3.ZERO, 20.0)
	tools._spawn_hit_effect(ship, Vector3.ZERO, 20.0)
	var child_count_before: int = ship.get_child_count()
	ship._accumulate_leak_damage(Vector3.ZERO, Vector3.UP, Constants.FUEL_LEAK_EVERY_DAMAGE)
	assert_eq(ship.get_leak_count(), 1, "FuelLeakEffect MUST still spawn in headless sim")
	assert_eq(ship.get_child_count(), child_count_before + 1)
