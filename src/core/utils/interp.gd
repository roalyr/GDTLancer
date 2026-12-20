# Interp: physics interpolation (project setting physics/common/physics_interpolation) and the
# drawn place of things. With it on, the physics runs at its own rate (physics_fps) and every node
# moved in physics steps is drawn between its last two steps, so motion stays smooth at any frame
# rate. Whatever is drawn per frame must go by those drawn places:
# - The camera follows every frame (OrbitCamera._process), from its target's drawn transform, and
#   is itself left out of interpolation; HUD marks project drawn places (origin()).
# - A node moved per frame in _process (a cable's hook, a marker's ring, a light) is left out of
#   interpolation (keep_out()), or it would trail a frame behind.
# - A node put somewhere new (spawned, docked, an effect placed at a hit) is reset there (placed()),
#   or it would be drawn sliding in from where it was for a step.
# With interpolation off, all of these are the plain transforms and do nothing.

extends Reference


const _STATE := {}  # The project settings, read once (brackets ask every frame); set_enabled changes it


static func enabled() -> bool:
	if not _STATE.has("on"):
		_STATE["on"] = bool(ProjectSettings.get_setting("physics/common/physics_interpolation"))
	return _STATE.on


# Switches interpolation for the whole tree (used by tests and headless tools).
static func set_enabled(tree: SceneTree, on: bool) -> void:
	_STATE["on"] = on
	tree.physics_interpolation = on


# Physics steps per second of game time (project setting physics/common/physics_fps).
static func physics_rate() -> int:
	return int(ProjectSettings.get_setting("physics/common/physics_fps"))


# RigidBody nodes track their own 1-tick previous transform via track_step() in _integrate_forces()
# because Godot 3.6's get_global_transform_interpolated() spans 2 ticks on multi-tick low-FPS frames
# while VisualServer renders a 1-tick span, causing camera/HUD jitter along the velocity vector.
static func track_step(node: Spatial, current: Transform) -> void:
	if node._interp_ready:
		node._interp_prev = node._interp_curr
	else:
		node._interp_prev = current
		node._interp_ready = true
	node._interp_curr = current


static func transform(node: Spatial) -> Transform:
	if enabled() and node.is_inside_tree():
		if node.get("_interp_ready") == true:
			return node._interp_prev.interpolate_with(node.global_transform, Engine.get_physics_interpolation_fraction())
		return node.get_global_transform_interpolated()
	return node.global_transform


static func origin(node: Spatial) -> Vector3:
	if node is StaticBody:
		return node.global_transform.origin
	if enabled() and node.is_inside_tree() and node.get("_interp_ready") == true:
		return node._interp_prev.origin.linear_interpolate(node.global_transform.origin, Engine.get_physics_interpolation_fraction())
	return transform(node).origin


static func placed(node: Node) -> void:
	if is_instance_valid(node) and node.get("_interp_ready") != null:
		var current: Transform = node.global_transform if node.is_inside_tree() else node.transform
		node._interp_prev = current
		node._interp_curr = current
		node._interp_ready = true
	if enabled() and is_instance_valid(node) and node.is_inside_tree():
		node.reset_physics_interpolation()


static func keep_out(node: Node) -> void:
	if is_instance_valid(node):
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
