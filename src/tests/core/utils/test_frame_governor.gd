# Tests for FrameGovernor (Settings "slow_down_on_lag"): long frames slow the game down
# once FPS drops below LAG_TARGET_SHARE of frame_cap (or LAG_REFERENCE_FPS when uncapped),
# keeping each physics step at 1 / physics_rate() seconds of game time.

extends GutTest
const Interp = preload("res://src/core/utils/interp.gd")

const FrameGovernor = preload("res://src/core/utils/frame_governor.gd")

var _saved = []


func before_each():
	_saved = [
		Engine.time_scale,
		Engine.iterations_per_second,
		Settings.get_option("slow_down_on_lag"),
		Settings.get_option("frame_cap"),
	]


func after_each():
	Engine.time_scale = _saved[0]
	Engine.iterations_per_second = _saved[1]
	Settings.set_option("slow_down_on_lag", _saved[2])
	Settings.set_option("frame_cap", _saved[3])


func test_wanted_speed_scales_with_frame_cap():
	assert_almost_eq(FrameGovernor.target_fps(0), 51.0, 0.001, "Uncapped uses 85% of 60 FPS")
	assert_almost_eq(FrameGovernor.target_fps(60), 51.0, 0.001, "60 FPS cap uses 51 FPS threshold")
	assert_eq(FrameGovernor.wanted_speed(1.0 / 60.0, 0), 1.0, "60 FPS uncapped: full speed")
	assert_eq(FrameGovernor.wanted_speed(1.0 / 51.0, 60), 1.0, "At 51 FPS threshold: full speed")
	assert_lt(FrameGovernor.wanted_speed(1.0 / 30.0, 0), 1.0, "30 FPS when uncapped triggers slowdown")
	assert_almost_eq(FrameGovernor.wanted_speed(1.0 / 30.0, 0), 30.0 / 51.0, 0.001, "30 FPS uncapped slows proportionally")
	assert_almost_eq(FrameGovernor.wanted_speed(2.0 / 51.0, 0), 0.5, 0.001, "Half of 51 FPS threshold: half speed")
	assert_eq(FrameGovernor.wanted_speed(10.0, 0), Constants.LAG_MIN_SPEED, "Never below the floor (uncapped)")

	assert_almost_eq(FrameGovernor.target_fps(30), 25.5, 0.001, "30 FPS cap uses 25.5 FPS threshold")
	assert_eq(FrameGovernor.wanted_speed(1.0 / 30.0, 30), 1.0, "30 FPS at 30 FPS cap: full speed")
	assert_eq(FrameGovernor.wanted_speed(1.0 / 27.0, 30), 1.0, "Jitter margin below 30 FPS stays full speed")
	assert_almost_eq(FrameGovernor.wanted_speed(2.0 / 25.5, 30), 0.5, 0.001, "Half of 25.5 FPS threshold: half speed")
	assert_eq(FrameGovernor.wanted_speed(10.0, 30), Constants.LAG_MIN_SPEED, "Never below the floor (30 FPS cap)")


func test_slowed_each_step_stays_a_sixtieth_of_game_time():
	Settings.set_option("slow_down_on_lag", true)
	var governor = FrameGovernor.new()
	add_child_autofree(governor)
	governor._set_speed(0.5)
	assert_eq(Engine.iterations_per_second, Interp.physics_rate() / 2, "Half the steps a second")
	assert_almost_eq(Engine.time_scale / Engine.iterations_per_second, 1.0 / Interp.physics_rate(), 0.00001, "each one physics step of game time")
	assert_eq(governor.speed, 0.5)
	governor._set_speed(0.41)
	assert_almost_eq(Engine.time_scale * Interp.physics_rate(), float(Engine.iterations_per_second), 0.0001, "Speed matched to whole steps")


func test_turned_off_it_puts_the_engine_back_and_otherwise_leaves_it_alone():
	Settings.set_option("slow_down_on_lag", true)
	var governor = FrameGovernor.new()
	add_child_autofree(governor)
	governor._set_speed(0.5)
	Settings.set_option("slow_down_on_lag", false)
	assert_eq(Engine.time_scale, 1.0)
	assert_eq(Engine.iterations_per_second, Interp.physics_rate())
	Engine.iterations_per_second = 480  # As the evolution sim sets it
	Engine.time_scale = 8.0
	governor._process(0.0)
	assert_eq(Engine.time_scale, 8.0, "Off: not its business")
	assert_eq(Engine.iterations_per_second, 480)


func test_recovers_back_to_full_speed_at_30_and_60_fps_without_exceeding_one():
	Settings.set_option("slow_down_on_lag", true)
	for fps in [60.0, 30.0]:
		Settings.set_option("frame_cap", int(fps))
		var governor = FrameGovernor.new()
		add_child_autofree(governor)
		for _i in range(20):
			governor.step(0.2)
		assert_lt(governor.speed, 0.6, "Lagging slows down at %d FPS path" % int(fps))
		for _i in range(int(fps * 6)):
			governor.step(1.0 / fps)
			assert_true(Engine.time_scale <= 1.0, "Never exceeds 1.0x at %d FPS" % int(fps))
		assert_eq(governor.speed, 1.0, "Recovers back to full speed at %d FPS" % int(fps))
		assert_eq(Engine.time_scale, 1.0)
		assert_eq(Engine.iterations_per_second, Interp.physics_rate())

	Settings.set_option("frame_cap", 30)
	var stalled = FrameGovernor.new()
	add_child_autofree(stalled)
	stalled._set_speed(0.5)
	for _i in range(180):
		stalled.step(1.0 / 30.0)
		assert_true(Engine.time_scale <= 1.0)
	assert_eq(stalled.speed, 1.0, "Recovers from 0.5x where quantized lerp used to stall")


func test_slows_down_at_30_fps_when_uncapped_and_updates_when_cap_changes():
	Settings.set_option("slow_down_on_lag", true)
	Settings.set_option("frame_cap", 0)
	var governor = FrameGovernor.new()
	add_child_autofree(governor)
	for _i in range(40):
		governor.step(1.0 / 30.0)
	assert_lt(governor.speed, 0.7, "Uncapped 30 FPS slows down below 1.0x")

	Settings.set_option("frame_cap", 30)
	for _i in range(180):
		governor.step(1.0 / 30.0)
	assert_eq(governor.speed, 1.0, "Switching to 30 FPS cap lets 30 FPS recover to 1.0x")
