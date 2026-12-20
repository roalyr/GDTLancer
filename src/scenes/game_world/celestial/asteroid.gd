# Asteroid: a hand-placed rock. Static, solid (blocks ships and laser fire), shows hits, and is an obstacle the autopilot steers around. Pick its look with `model` (a rock mesh from
# assets/models/rocks/), size it with the node's uniform scale. The rock material is applied here,
# since the rock meshes come without one.
# Mining (Constants MINING): it holds a deposit (`deposit_id`, units by size unless `deposit` is set).
# A lance thrown into it breaks a few OreChunks off its face (break_chunks); lasers only chip it.
# A worked rock grows its ore back, all of it in MINING_REGROW_TIME (a derelict's piece:
# MINING_REGROW_TIME_DERELICT; regrow_time()) of world time, counted when
# asked (no per-frame cost); while short of full its ore is in GameState.rock_deposits, so a save
# keeps it (keyed by sector and the rock's path in the zone: fields are built the same every load;
# restore_deposit puts it back).

extends StaticBody
const Interp = preload("res://src/core/utils/interp.gd")

const MeshLod = preload("res://src/core/agents/components/mesh_lod.gd")
const ViewDetail = preload("res://src/core/agents/components/view_detail.gd")
const CollisionHull = preload("res://src/core/agents/components/collision_hull.gd")
const RockDustScene = preload("res://scenes/prefabs/effects/rock_dust.tscn")
const RockDustEffect = preload("res://src/core/agents/effects/rock_dust_effect.gd")
const RockMaterial = preload("res://assets/art/materials_generic/rock_asteroid.tres")
const OreChunk = preload("res://src/scenes/game_world/celestial/ore_chunk.gd")
const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")

export var model: PackedScene = null  # Rock mesh scene; the prefab's default is used if unset
export var stretch: Vector3 = Vector3.ONE  # Per-axis model stretch, for a non-spherical rock
export var deposit_id: String = Constants.MINING_DEPOSIT
export var deposit: int = -1  # Units; negative: by size (MINING_ORE_PER_METRE)
export var mineable: bool = true
export var surface: Material = null  # The rock material if unset
export var display_name: String = "Asteroid"
export var chunk_derelict: bool = false  # A derelict's piece (Megastructure): breaks into derelict debris in its surface, not rock


var hull_bounds: AABB = AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
var _full := -1  # The deposit when untouched
var _worked_at := -1.0  # World time the regrowth below `deposit` counts from; negative: not counted yet
var _radius := -1.0  # get_apparent_radius() cache, for _radius_basis
var _radius_basis := Basis()

onready var _model: Spatial = $Model
onready var _collision: CollisionShape = $CollisionShape


func _ready() -> void:
	add_to_group("asteroid")
	add_to_group("obstacle")
	if model != null:
		for child in _model.get_children():
			_model.remove_child(child)
			child.queue_free()
		_model.add_child(model.instance())
	_model.scale = stretch
	hull_bounds = _measure_model_bounds()
	for node in _all_nodes(_model):
		if node is MeshInstance:
			node.material_override = _surface()
	# Collision follows the rock's outline (convex hull of its lowest level of detail, stretch baked
	# in), so ships and shots touch rock, not air. Failing that, a sphere that fits inside the rock.
	var hull_shape = CollisionHull.shape_for(_model, _model.transform)
	if hull_shape != null:
		_collision.shape = hull_shape
		_collision.transform = Transform.IDENTITY
	else:
		var collision_radius: float = min(hull_bounds.size.x, min(hull_bounds.size.y, hull_bounds.size.z)) * 0.45
		_collision.transform = Transform(Basis().scaled(Vector3.ONE * collision_radius), hull_bounds.position + hull_bounds.size * 0.5)
	var detail = ViewDetail.attach(self, get_apparent_radius())
	detail.connect("band_changed", self, "_on_view_band_changed")
	MeshLod.attach(_model, detail, Constants.LOD_LEVEL_BY_BAND_DENSE)
	_on_view_band_changed(detail.band)
	NavigationSystem.forget_obstacles(get_tree())  # An obstacle now, sized
	if mineable:
		add_to_group("mineable")
	else:
		deposit = 0


func _on_view_band_changed(band: int) -> void:
	if is_instance_valid(_model):
		_model.visible = band < Constants.VIEW_DOT


# The autopilot's obstacle list (NavigationSystem.get_obstacle_index) is kept while none comes or goes.
func _enter_tree() -> void:
	NavigationSystem.forget_obstacles(get_tree())


func _exit_tree() -> void:
	NavigationSystem.forget_obstacles(get_tree())


func get_display_name() -> String:
	return Strings.name_of(display_name)


func _surface() -> Material:
	return surface if surface != null else RockMaterial


func get_deposit() -> int:
	if deposit < 0:
		deposit = int(round(get_apparent_radius() * Constants.MINING_ORE_PER_METRE))
	if _full < 0:
		_full = deposit
	if mineable and deposit < _full and regrow_time() > 0.0:
		var now: float = GameState.world_time
		if _worked_at < 0.0 or _worked_at > now:  # A clock set back (a load): counted from now
			_worked_at = now
		var per_unit: float = regrow_time() / float(max(_full, 1))
		var grown: int = int(min(floor((now - _worked_at) / per_unit), _full - deposit))
		if grown > 0:
			deposit += grown
			_worked_at += grown * per_unit  # The part of a unit already grown is kept
			_remember()
	return deposit


func take_deposit(amount: int) -> int:
	if amount <= 0 or not mineable:
		return 0
	var have: int = get_deposit()
	var taken: int = int(min(amount, have))
	if taken > 0:
		deposit = have - taken
		_worked_at = GameState.world_time
		_remember()
	return taken


# Seconds of world time until it is full again (0: full).
func regrow_left() -> float:
	var left: int = get_full_deposit() - get_deposit()
	if left <= 0 or regrow_time() <= 0.0:
		return 0.0
	var per_unit: float = regrow_time() / float(max(_full, 1))
	return max(0.0, left * per_unit - (GameState.world_time - _worked_at))


# Seconds of world time until it has ore to strike again (0: it has some now).
func ore_back_in() -> float:
	if get_deposit() > 0:
		return 0.0
	var per_unit: float = regrow_time() / float(max(get_full_deposit(), 1))
	return max(0.0, per_unit - (GameState.world_time - _worked_at))


# s of world time it takes to grow all its ore back.
func regrow_time() -> float:
	return Constants.MINING_REGROW_TIME_DERELICT if chunk_derelict else Constants.MINING_REGROW_TIME


# The full deposit, as untouched.
func get_full_deposit() -> int:
	get_deposit()
	return _full


# This rock's key in GameState.rock_deposits: its sector and its path in the zone.
func deposit_key() -> String:
	var zone = GameState.current_zone_instance
	var path: String = str(zone.get_path_to(self)) if is_instance_valid(zone) and zone.is_a_parent_of(self) else str(get_path())
	return "%s:%s" % [GameState.current_sector_id, path]


# Its ore as worked into GameState (gone once it is full again), for the save.
func _remember() -> void:
	if not is_inside_tree():
		return
	if deposit >= _full:
		GameState.rock_deposits.erase(deposit_key())
	else:
		GameState.rock_deposits[deposit_key()] = [deposit, _worked_at]


# Its ore from GameState, if it was worked (a save loaded, or the zone built again). WorldManager
# calls it on every mineable rock once the zone and sector are set (the key needs both).
func restore_deposit() -> void:
	var saved = GameState.rock_deposits.get(deposit_key())
	if not (saved is Array and saved.size() == 2):
		return
	get_deposit()
	deposit = int(clamp(int(saved[0]), 0, _full))
	_worked_at = float(saved[1])


# A lance went in at `point`, along `axis`, for `damage`: breaks damage / MINING_DAMAGE_PER_UNIT
# units of the deposit (at most MINING_CHUNK_MAX, and what is left) off the face, in 1 to
# MINING_PIECES_MAX pieces drifting apart off the face, no more than ORE_CHUNK_MAX leaves room for. Returns the chunks, biggest first; none from
# a worked-out rock.
func break_chunks(point: Vector3, axis: Vector3, damage: float) -> Array:
	if get_deposit() <= 0 or not is_inside_tree():
		return []
	var units: int = int(clamp(round(damage / Constants.MINING_DAMAGE_PER_UNIT), 1, min(Constants.MINING_CHUNK_MAX, get_deposit())))
	if deposit >= _full:
		_worked_at = GameState.world_time  # Regrowth counts from the first strike
	deposit -= units
	_remember()
	var pieces: int = int(min(1 + randi() % Constants.MINING_PIECES_MAX, units))
	pieces = int(min(pieces, OreChunk.make_room(get_tree(), pieces)))  # Capped: fewer, bigger pieces (ORE_CHUNK_MAX)
	var outward: Vector3 = (point - global_transform.origin).normalized()
	if outward.length_squared() < 0.5:
		outward = -axis.normalized()
	var side: Vector3 = outward.cross(Vector3.UP if abs(outward.y) < 0.9 else Vector3.RIGHT).normalized()
	var chunks: Array = []
	var models: Array = Constants.MINING_CHUNK_MODELS
	for index in range(pieces):
		var share: int = units / pieces + (1 if index < units % pieces else 0)  # Biggest first
		var chunk = OreChunk.new()
		var radius: float = Constants.MINING_CHUNK_RADIUS * pow(float(share), 1.0 / 3.0)
		if chunk_derelict:
			chunk.setup({deposit_id: share}, null, radius, _surface())
		else:
			chunk.setup({deposit_id: share}, load(models[randi() % models.size()]), radius)
		get_parent().add_child(chunk)
		var heading: Vector3 = outward
		if pieces > 1:  # Fanned round the face
			heading = outward.rotated(side.rotated(outward, TAU * index / pieces), deg2rad(Constants.MINING_PIECE_SPREAD)).normalized()
		chunk.global_transform = Transform(Basis(Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5).normalized(), randf() * TAU), point + heading * chunk.get_apparent_radius() * 1.5)  # Turned at random: two models look like many
		Interp.placed(chunk)
		chunk.linear_velocity = heading * Constants.MINING_CHUNK_SPEED
		chunks.append(chunk)
	return chunks


func _measure_model_bounds() -> AABB:
	var bounds := AABB()
	var found := false
	var to_body: Transform = global_transform.affine_inverse()
	for node in _all_nodes(_model):
		if node is GeometryInstance:
			var box: AABB = (to_body * node.global_transform).xform(node.get_aabb())
			bounds = box if not found else bounds.merge(box)
			found = true
	return bounds if found else AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)


static func _all_nodes(root: Node) -> Array:
	var out: Array = [root]
	for child in root.get_children():
		out += _all_nodes(child)
	return out


# World-space radius the autopilot keeps clear of.
func get_obstacle_radius() -> float:
	return get_apparent_radius()


# Detected like anything else (see Constants SIGNATURE block): by its size.
func get_signature() -> float:
	return get_apparent_radius() * Constants.SIG_PER_METRE_OF_SIZE


# Cached: rocks do not move, and ships and the HUD ask every frame. Worked out again if the rock's
# placement changes (it is scaled and placed after the model is in).
func get_apparent_radius() -> float:
	var basis: Basis = global_transform.basis
	if _radius < 0.0 or basis != _radius_basis:
		var size: Vector3 = hull_bounds.size * basis.get_scale()
		_radius = max(size.x, max(size.y, size.z)) * 0.5
		_radius_basis = basis
	return _radius


# A shot from `from_global` lands on the rock: raises a dust puff and returns the world point it
# hit. The shot line meets the rock's collision hull; failing that, the rock point facing the shooter.
func register_hit(from_global: Vector3, damage: float) -> Vector3:
	var aim: Vector3 = global_transform.xform(hull_bounds.position + hull_bounds.size * 0.5)
	var hit: Dictionary = CollisionHull.ray_onto(self, from_global, aim, get_apparent_radius() * 2.0)
	var point: Vector3 = hit.position if not hit.empty() else get_hull_point_facing(from_global)
	if damage > 0.0 and is_inside_tree() and RockDustEffect.is_wanted(get_tree(), get_viewport(), point):
		var dust = RockDustScene.instance()
		dust.outward = (from_global - point).normalized()
		add_child(dust)
		dust.global_transform = Transform(Basis(), point)  # Unscaled: rocks are scaled up a lot
		Interp.placed(dust)
	return point


func get_hull_point_facing(from_global: Vector3) -> Vector3:
	var to_rock: Vector3 = global_transform.origin - from_global
	return global_transform.origin - to_rock.normalized() * get_apparent_radius() * 0.8
