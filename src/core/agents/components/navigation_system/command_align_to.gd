# Navigation command: rotate to face a direction, optionally thrusting forward.

extends Reference

var _nav_sys: Node
var _agent_body: RigidBody
var _movement_system: Node


func initialize(nav_system):
	_nav_sys = nav_system
	_agent_body = nav_system.agent_body
	_movement_system = nav_system.movement_system


func execute(delta: float):
	if not is_instance_valid(_movement_system) or not is_instance_valid(_agent_body):
		return
	
	var target_dir = _nav_sys._current_command.get("target_dir", Vector3.ZERO)
	var persist_until_cleared = _nav_sys._current_command.get("persist_until_cleared", false)
	if target_dir.length_squared() < 0.001:
		_nav_sys.set_command_idle()
		return

	# Check if aligned (use tighter threshold for alignment command)
	var current_fwd = -_agent_body.global_transform.basis.z.normalized()
	var aligned: bool = current_fwd.dot(target_dir.normalized()) > 0.999
	if aligned and _agent_body.angular_velocity.length() >= 0.1:
		_movement_system.request_rotation_damping_pid(delta)
	else:
		_movement_system.request_rotation_to_pid(target_dir, delta)
		if aligned and not persist_until_cleared:
			_nav_sys.set_command_idle()
	if _nav_sys._current_command.get("apply_forward_thrust", false):
		_movement_system.request_thrust_forward(
			_nav_sys._current_command.get("forward_thrust_scale", 1.0)
		)