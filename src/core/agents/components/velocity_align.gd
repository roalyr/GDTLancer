# VelocityAlign (MovementSystem adds it): a gentle weathervane torque that turns the nose toward
# the ship's velocity vector without affecting roll, capped to a small share of angular thrust so
# explicit steering, cannon aiming, and charge navigation always win.
# Its own script: GUT doubles of MovementSystem cannot override a typed static func.

extends Reference


static func torque(basis: Basis, velocity: Vector3, angular_velocity: Vector3, inverse_inertia: Vector3, turning_torque: float, already_ortho: bool = false) -> Vector3:
	var speed: float = velocity.length()
	if speed <= Constants.VELOCITY_ALIGN_MIN_SPEED or turning_torque <= 0.0:
		return Vector3.ZERO
	var speed_scale: float = clamp((speed - Constants.VELOCITY_ALIGN_MIN_SPEED) / max(Constants.VELOCITY_ALIGN_FULL_SPEED - Constants.VELOCITY_ALIGN_MIN_SPEED, 0.001), 0.0, 1.0)
	var ortho: Basis = basis if already_ortho else basis.orthonormalized()
	var forward: Vector3 = -ortho.z
	var vel_dir: Vector3 = velocity / speed
	var angle: float = forward.angle_to(vel_dir)
	var axis: Vector3 = forward.cross(vel_dir)
	if axis.length_squared() > 1e-12:
		axis = axis.normalized()
	elif angle < 0.1:
		axis = Vector3.ZERO
	else:
		axis = ortho.y  # Flying straight backwards: turn about local up
	var wanted_spin: Vector3 = axis * min(angle * Constants.VELOCITY_ALIGN_GAIN, Constants.VELOCITY_ALIGN_MAX_RATE)
	var pitch_yaw_spin: Vector3 = angular_velocity - forward * angular_velocity.dot(forward)
	var change: Vector3 = (wanted_spin - pitch_yaw_spin) / Constants.VELOCITY_ALIGN_RESPONSE
	var local: Vector3 = ortho.xform_inv(change)
	for i in range(3):
		local[i] = local[i] / inverse_inertia[i] if inverse_inertia[i] > 1e-12 else 0.0
	var out: Vector3 = ortho.xform(local)
	var cap: float = turning_torque * Constants.VELOCITY_ALIGN_TORQUE_SHARE * speed_scale
	if out.length() > cap:
		out = out.normalized() * cap
	return out
