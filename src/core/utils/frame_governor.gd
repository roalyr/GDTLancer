# FrameGovernor: with Settings "slow_down_on_lag" on, the game slows down instead of piling up
# physics steps when frames get long. Godot runs as many physics steps (physics_fps) a frame as the frame took
# (up to 8): a slow frame brings more steps, which make the next frame slower still (a crowded fight
# on a phone fell to 5-10 FPS). The governor watches the real frame time (averaged, LAG_AVERAGE_FRAMES)
# and starts slowing the game once FPS drops below LAG_TARGET_SHARE of Settings "frame_cap" (or
# LAG_REFERENCE_FPS when uncapped), never below LAG_MIN_SPEED:
# Engine.time_scale and Engine.iterations_per_second go down together, so each step is still one physics step
# of game time (flight, weapons and AI work exactly as at full speed), only fewer run each second.
# Speed falls at once and comes back gradually (LAG_RECOVERY per frame). Off, it leaves the engine
# at full speed (and touches nothing unless it had slowed it). The HUD frame readout shows the speed.
# The evolution sim runs on Settings' defaults (off) and sets the engine itself.

extends Node
const Interp = preload("res://src/core/utils/interp.gd")


var speed: float = 1.0  # Game speed now (1: full)
var _target_speed: float = 1.0  # Continuous target speed before integer-rate quantization
var _enabled: bool = false
var _frame_cap: int = 0
var _average: float = 1.0 / 60.0  # s per frame, real time
var _last_usec: int = 0


func _ready() -> void:
	pause_mode = PAUSE_MODE_PROCESS
	_enabled = bool(Settings.get_option("slow_down_on_lag"))
	_frame_cap = int(Settings.get_option("frame_cap"))
	Settings.connect("changed", self, "_on_settings_changed")


func _exit_tree() -> void:
	_average = 1.0 / 60.0
	_set_speed(1.0)


func _on_settings_changed(key, value) -> void:
	if key == "slow_down_on_lag":
		_enabled = bool(value)
		if not _enabled:
			_average = 1.0 / 60.0
			_set_speed(1.0)
	elif key == "frame_cap":
		_frame_cap = int(value)


func _process(_delta: float) -> void:
	var now: int = OS.get_ticks_usec()
	if _last_usec == 0:
		_last_usec = now
		return
	var frame: float = (now - _last_usec) / 1000000.0
	_last_usec = now
	if not _enabled or get_tree().paused or frame <= 0.0 or frame > 1.0:
		return  # Off, paused (a menu) or a hitch such as a load: nothing to go by
	step(frame)


func step(frame: float) -> void:
	_average = lerp(_average, frame, 1.0 / Constants.LAG_AVERAGE_FRAMES)
	var wanted: float = wanted_speed(_average, _frame_cap)
	if wanted < _target_speed:
		_target_speed = wanted
	else:
		var alpha: float = 1.0 - pow(1.0 - Constants.LAG_RECOVERY, frame * 60.0)
		_target_speed = lerp(_target_speed, wanted, clamp(alpha, 0.0, 1.0))
		if abs(wanted - _target_speed) < 0.0005:
			_target_speed = wanted
	_apply_speed(_target_speed)


# Frame rate below which slowdown kicks in for a given Settings "frame_cap" (0 = uncapped).
static func target_fps(frame_cap: int = 0) -> float:
	var reference: float = float(frame_cap) if frame_cap > 0 else Constants.LAG_REFERENCE_FPS
	return reference * Constants.LAG_TARGET_SHARE


# Game speed that keeps pace with a frame of `frame_seconds` relative to target_fps(frame_cap).
static func wanted_speed(frame_seconds: float, frame_cap: int = 0) -> float:
	return clamp(1.0 / (max(frame_seconds, 0.0001) * target_fps(frame_cap)), Constants.LAG_MIN_SPEED, 1.0)


func _set_speed(value: float) -> void:
	_target_speed = clamp(value, Constants.LAG_MIN_SPEED, 1.0)
	_apply_speed(_target_speed)


# Whole steps per second (iterations_per_second is an int): speed is set to match them exactly, so a
# step stays one physics step of game time.
func _apply_speed(value: float) -> void:
	var rate: int = int(clamp(round(Interp.physics_rate() * value), 1, Interp.physics_rate()))
	var new_speed: float = float(rate) / Interp.physics_rate()
	if is_equal_approx(new_speed, speed) and Engine.iterations_per_second == rate:
		return
	if new_speed >= 1.0 and is_equal_approx(speed, 1.0):
		return  # Never slowed: leave the engine as whoever set it left it
	speed = new_speed
	Engine.iterations_per_second = rate
	Engine.time_scale = new_speed
