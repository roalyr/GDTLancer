# Tests for player input states (state_default, state_free_flight): mouse mode, camera rotation,
# and free-flight steering commands.

extends GutTest

const StateDefault = preload("res://src/modules/piloting/player_input_states/state_default.gd")
const StateFreeFlight = preload("res://src/modules/piloting/player_input_states/state_free_flight.gd")


class FakeCamera extends Spatial:
	var rotating_calls: Array = []
	var rotation_input_calls: Array = []

	func set_is_rotating(active: bool) -> void:
		rotating_calls.append(active)

	func set_rotation_input_active(active: bool) -> void:
		rotation_input_calls.append(active)


class FakeAgent extends Node:
	var move_dirs: Array = []
	var stops: int = 0

	func command_move_direction(dir: Vector3) -> void:
		move_dirs.append(dir)

	func command_stop() -> void:
		stops += 1


class FakeController extends Node:
	var _main_camera = null
	var agent_script = null


var _saved_mouse_mode: int = Input.MOUSE_MODE_VISIBLE


func before_each():
	_saved_mouse_mode = Input.get_mouse_mode()


func after_each():
	Input.set_mouse_mode(_saved_mouse_mode)


func test_state_default_enter_shows_mouse_and_stops_camera_rotation():
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	var cam := FakeCamera.new()
	add_child_autofree(cam)
	var ctrl := FakeController.new()
	ctrl._main_camera = cam
	add_child_autofree(ctrl)

	var state = autofree(StateDefault.new())
	state.enter(ctrl)
	assert_eq(Input.get_mouse_mode(), Input.MOUSE_MODE_VISIBLE)
	assert_eq(cam.rotating_calls, [false])


func test_state_free_flight_enter_and_exit_toggle_mouse_and_camera_rotation():
	var cam := FakeCamera.new()
	add_child_autofree(cam)
	var ctrl := FakeController.new()
	ctrl._main_camera = cam
	add_child_autofree(ctrl)

	var state = autofree(StateFreeFlight.new())
	state.enter(ctrl)
	assert_eq(Input.get_mouse_mode(), Input.MOUSE_MODE_CAPTURED)
	assert_eq(cam.rotation_input_calls, [true])

	state.exit()
	assert_eq(Input.get_mouse_mode(), Input.MOUSE_MODE_VISIBLE)
	assert_eq(cam.rotation_input_calls, [true, false])


func test_state_free_flight_physics_update_commands_camera_forward_or_stop():
	var cam := FakeCamera.new()
	cam.rotation_degrees = Vector3(0, 90, 0)
	add_child_autofree(cam)
	var agent := FakeAgent.new()
	add_child_autofree(agent)
	var ctrl := FakeController.new()
	ctrl._main_camera = cam
	ctrl.agent_script = agent
	add_child_autofree(ctrl)

	var state = autofree(StateFreeFlight.new())
	state.enter(ctrl)
	state.physics_update(0.016)
	assert_eq(agent.move_dirs.size(), 1)
	assert_almost_eq(agent.move_dirs[0], -cam.global_transform.basis.z.normalized(), Vector3(0.001, 0.001, 0.001))

	ctrl._main_camera = null
	state.physics_update(0.016)
	assert_eq(agent.stops, 1)
