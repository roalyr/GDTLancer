# Projectile: a round in flight (a missile, a cannon shell), moved by hand rather than by the
# physics. It meets a ship when its path this step, relative to that ship, passes within
# Constants.PROJECTILE_FUSE_MARGIN of the ship's hull box (as a lance tip does: closing speeds of
# hundreds of m/s cover metres a step, more than a thin hull is deep); a rock in the way (a ray along
# the path) stops it. Either way it bursts; past its flight time it burns out harmlessly.
# Subclasses steer (_steer) and choose the burst (_burst_effect). Added to the agent container.

extends Spatial
const Interp = preload("res://src/core/utils/interp.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")

const LanceController = preload("res://src/core/agents/components/lance_controller.gd")
const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")

signal hit(projectile, body, damage)  # body: the ship or rock it met
signal expired(projectile)

var shooter: Spatial = null
var target: Spatial = null
var damage: float = 0.0
var velocity: Vector3 = Vector3.ZERO
var flight_time: float = 5.0  # s it flies before it burns out
var age: float = 0.0
var done: bool = false
var visual_only: bool = false


func launch(p_shooter: Spatial, p_target: Spatial, position: Vector3, p_velocity: Vector3, p_damage: float, p_flight_time: float) -> void:
	shooter = p_shooter
	target = p_target
	velocity = p_velocity
	damage = p_damage
	flight_time = p_flight_time
	var holder: Node = GlobalRefs.agent_container if is_instance_valid(GlobalRefs.agent_container) else p_shooter.get_parent()
	holder.add_child(self)
	global_transform = Transform(_basis_along(velocity if velocity.length_squared() > 0.01 else -p_shooter.global_transform.basis.z), position)
	Interp.placed(self)


# Timed as the profiler's "rounds" section (FrameProfiler; free when none runs).
func _physics_process(delta: float) -> void:
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "rounds")
	_fly(delta)
	FrameProfiler.end(tree, "rounds")


func _fly(delta: float) -> void:
	if done:
		return
	age += delta
	if age >= flight_time:
		_finish(null)
		emit_signal("expired", self)
		return
	_steer(delta)
	if done:
		return  # Steering ended it (a missile bursting on a decoy)
	var from: Vector3 = global_transform.origin
	var to: Vector3 = from + velocity * delta
	if visual_only:
		global_transform = Transform(_basis_along(velocity) if velocity.length_squared() > 0.01 else global_transform.basis, to)
		return
	var met: Dictionary = _first_ship_on(from, to, delta)
	var rock: Dictionary = _first_rock_on(from, to)
	if not rock.empty() and (met.empty() or from.distance_to(rock.position) < from.distance_to(met.point)):
		global_transform.origin = rock.position
		_finish(rock.collider)
		emit_signal("hit", self, rock.collider, 0.0)
		return
	if not met.empty():
		global_transform.origin = met.point
		_strike(met.body, met.point)
		return
	global_transform = Transform(_basis_along(velocity) if velocity.length_squared() > 0.01 else global_transform.basis, to)


# How it flies: a shell keeps its velocity; a missile turns and burns.
func _steer(_delta: float) -> void:
	pass


# The first live ship (not its shooter) whose hull box its path this step, relative to that ship,
# meets: {"body", "point"} (world), or {}.
func _first_ship_on(from: Vector3, to: Vector3, delta: float) -> Dictionary:
	var best: Dictionary = {}
	var best_t: float = INF
	var step: float = from.distance_to(to)
	for ship in hittable_ships(get_tree()):
		var body = ship[0]
		var reach: float = ship[2] + step + ship[3] * delta + Constants.PROJECTILE_FUSE_MARGIN
		if body == shooter or from.distance_squared_to(ship[1]) > reach * reach:
			continue
		if not is_instance_valid(body) or body.get("is_wreck") != false or body.get("is_docked"):
			continue  # Wrecked or docked earlier this step
		var to_local: Transform = body.global_transform.affine_inverse()
		var shift: Vector3 = body.linear_velocity * delta  # Its own motion this step: the path relative to it
		var entry: Dictionary = LanceController._segment_into_box(to_local.xform(from), to_local.xform(to - shift), body.hull_bounds.grow(Constants.PROJECTILE_FUSE_MARGIN))
		if entry.empty():
			continue
		var point: Vector3 = body.global_transform.xform(entry.point)
		var t: float = from.distance_squared_to(point)
		if t < best_t:
			best_t = t
			best = {"body": body, "point": point}
	return best


const _SHIPS := {"frame": -1, "list": []}


# Every ship a round can meet (live, flown or off-screen, not docked) as [body, centre, apparent
# radius, speed]: worked out once a physics step in the game world (StepCache) and shared by every
# round in flight, which each walked every ship's properties every step; fresh anywhere else.
static func hittable_ships(tree: SceneTree) -> Array:
	var frame: int = Engine.get_physics_frames()
	var cached: bool = StepCache.active()
	if cached and _SHIPS.frame == frame:
		return _SHIPS.list
	var ships: Array = []
	for body in StepCache.group(tree, "agent_body"):
		if not is_instance_valid(body) or not body is RigidBody or body.get("is_wreck") != false or body.get("is_docked"):
			continue
		var radius: float = body.get_apparent_radius() if body.has_method("get_apparent_radius") else 10.0
		ships.append([body, body.global_transform.origin, radius, body.linear_velocity.length()])
	if cached:
		_SHIPS.frame = frame
		_SHIPS.list = ships
	return ships


func _first_rock_on(from: Vector3, to: Vector3) -> Dictionary:
	if not is_inside_tree() or from.distance_squared_to(to) < 0.0001:
		return {}
	if StepCache.active() and not NavigationSystem.segment_near_asteroid(from, to, NavigationSystem.get_obstacle_index(get_tree()).tree):
		return {}
	var exclude: Array = [shooter] if is_instance_valid(shooter) else []
	var hit: Dictionary = get_world().direct_space_state.intersect_ray(from, to, exclude, Constants.SHOT_BLOCK_MASK)
	if hit.empty() or not (hit.collider is Node and hit.collider.is_in_group("asteroid")):
		return {}
	return hit


func _strike(body: Spatial, point: Vector3) -> void:
	var from: Vector3 = point - velocity.normalized() * 5.0
	if body.has_method("register_hit"):
		body.register_hit(from, damage, point)
	if body.has_method("apply_damage"):
		body.apply_damage(damage, shooter if is_instance_valid(shooter) else null)
	_finish(body)
	emit_signal("hit", self, body, damage)


func _finish(body) -> void:
	done = true
	_burst_effect(body)
	queue_free()


func _burst_effect(_body) -> void:
	pass


static func _basis_along(direction: Vector3) -> Basis:
	var forward: Vector3 = direction.normalized()
	var up: Vector3 = Vector3.UP if abs(forward.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	return Transform().looking_at(forward, up).basis
