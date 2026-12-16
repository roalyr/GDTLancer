# OreChunk: a piece a lance broke off a rock (Asteroid.break_chunks; Constants MINING). It drifts,
# holds its rock's deposit as salvage, and passes for a wreck: brackets show it and salvagers look for
# it the same way (it is in the agent_body group with is_wreck set). It comes crusted: laser fire
# burns the crust off (MINING_CRUST_HP) and bares the ore, a cluster of smooth metal lumps in place
# of the rock, glowing hot and fading as it cools (MINING_COOL_TIME); cooled, a harpoon tows and
# strips it. Stripped bare, it is gone (take_salvage).
# Named as it goes: "Rock chunk" crusted, "Molten ore" bared and hot, "Ore" cooled.
# A derelict's piece (setup with derelict: Asteroid.chunk_derelict, the megastructure's debris) is a
# fragment of its structure instead, in its material: "Derelict debris"; bared, a few molten alloy
# ingots ("Molten derelict alloy" while hot, "Derelict alloy" cooled).

extends RigidBody

const LanceController = preload("res://src/core/agents/components/lance_controller.gd")
const Interp = preload("res://src/core/utils/interp.gd")
const MeshLod = preload("res://src/core/agents/components/mesh_lod.gd")
const RockMaterial = preload("res://assets/art/materials_generic/rock_asteroid.tres")
const OreMaterial = preload("res://assets/art/materials_generic/rock_ore.tres")
const ORE_LUMPS = 3  # Smooth lumps the bared ore is drawn as

var is_wreck: bool = true
var is_docked: bool = false
var faction: String = ""
var salvage: Dictionary = {}  # Commodity id -> units left to strip
var wreck_time_ms: int = 0
var hull_bounds: AABB = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
var crust: float = Constants.MINING_CRUST_HP  # Laser damage left before the ore is bared
var heat: float = 0.0  # s of cooling left once bared
var derelict: bool = false  # A piece of a derelict: structure debris, bared to alloy ingots
var _radius: float = 1.0
var _slag_material: ShaderMaterial = null
var _surface: Material = RockMaterial
var _interp_prev: Transform = Transform.IDENTITY
var _interp_curr: Transform = Transform.IDENTITY
var _interp_ready: bool = false


# `model`: a rock mesh scene; `radius`: m. `derelict_surface`: a derelict's piece, in this material
# (a structure fragment, not a rock: `model` is not used).
func setup(units: Dictionary, model: PackedScene, radius: float, derelict_surface: Material = null) -> void:
	salvage = units.duplicate()
	_radius = max(radius, 0.5)
	name = "OreChunk"
	if derelict_surface != null:
		derelict = true
		_surface = derelict_surface
	gravity_scale = 0.0
	can_sleep = false
	var unit_mass := 0.0
	for commodity_id in salvage:
		var commodity = TemplateDatabase.get_template(commodity_id)
		unit_mass += int(salvage[commodity_id]) * (float(commodity.unit_mass) if commodity is CommodityTemplate else 50.0)
	mass = Constants.MINING_CHUNK_BASE_MASS + unit_mass
	var shape := CollisionShape.new()
	var sphere := SphereShape.new()
	sphere.radius = _radius * 0.8
	shape.shape = sphere
	add_child(shape)
	var holder := Spatial.new()
	holder.name = "Model"
	add_child(holder)
	if derelict:
		holder.add_child(_fragment())
	elif model != null:
		holder.add_child(model.instance())
	var bounds := AABB()
	var found := false
	for node in _all_nodes(holder):
		if node is MeshInstance:
			node.material_override = _surface
			if node.mesh != null:
				bounds = node.get_aabb() if not found else bounds.merge(node.get_aabb())
				found = true
	var model_radius: float = max(bounds.size.x, max(bounds.size.y, bounds.size.z)) * 0.5 if found else 1.0
	holder.scale = Vector3.ONE * _radius / max(model_radius, 0.001)
	hull_bounds = AABB(-Vector3.ONE * _radius, Vector3.ONE * _radius * 2.0)


func _integrate_forces(state: PhysicsDirectBodyState) -> void:
	Interp.track_step(self, state.transform)
	if state.linear_velocity.length_squared() < 0.01 and state.angular_velocity.length_squared() < 0.0001:
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		can_sleep = true
		sleeping = true


func _ready() -> void:
	add_to_group("agent_body")
	add_to_group("wreck")
	add_to_group("ore_chunk")
	wreck_time_ms = OS.get_ticks_msec()
	EventBus.emit_signal("debris_spawned", self)
	set_process(false)


func has_crust() -> bool:
	return crust > 0.0


func is_hot() -> bool:
	return crust <= 0.0 and heat > 0.0


# Bared and cooled: a harpoon can take it.
func is_ready_to_strip() -> bool:
	return crust <= 0.0 and heat <= 0.0


# Laser damage on the crust; bared at 0, hot for MINING_COOL_TIME.
func cut(damage: float) -> void:
	if damage <= 0.0 or not has_crust():
		return
	crust = max(0.0, crust - damage)
	if crust <= 0.0:
		heat = Constants.MINING_COOL_TIME
		_slag_material = OreMaterial.duplicate()
		_slag_material.set_shader_param("emission", Constants.MINING_SLAG_COLOR)
		_bare_ore()
		_show_heat()
		set_process(true)


# A derelict's fragment: a plate and a strut of its structure, crossed, a shape of their own for
# each chunk (unit size; setup scales it).
func _fragment() -> Spatial:
	var rng := RandomNumberGenerator.new()
	rng.seed = get_instance_id()
	var fragment := Spatial.new()
	var plate := CubeMesh.new()
	plate.size = Vector3(rng.randf_range(1.2, 2.0), rng.randf_range(0.15, 0.35), rng.randf_range(0.8, 1.6))
	var strut := CubeMesh.new()
	strut.size = Vector3(rng.randf_range(0.2, 0.4), rng.randf_range(0.2, 0.4), rng.randf_range(1.4, 2.0))
	for mesh in [plate, strut]:
		var part := MeshInstance.new()
		part.mesh = mesh
		part.transform = Transform(Basis(Vector3(rng.randf(), rng.randf(), rng.randf()).normalized(), rng.randf_range(0, 0.6)), Vector3.ZERO)
		fragment.add_child(part)
	return fragment


# The rock model gives way to the ore: ORE_LUMPS smooth low-poly lumps round the middle, a shape
# of their own for each chunk (a derelict's: ORE_LUMPS alloy ingots).
func _bare_ore() -> void:
	var model = get_node_or_null("Model")
	if model != null:
		model.visible = false
	var rng := RandomNumberGenerator.new()
	rng.seed = get_instance_id()
	var ore := Spatial.new()
	ore.name = "Ore"
	add_child(ore)
	for index in range(ORE_LUMPS):
		var size: float = _radius * rng.randf_range(0.45, 0.7)
		var part := MeshInstance.new()
		if derelict:  # An ingot
			var ingot := CubeMesh.new()
			ingot.size = Vector3(size * 1.8, size * 0.6, size * 0.9)
			part.mesh = ingot
		else:
			var lump := SphereMesh.new()
			lump.radius = size
			lump.height = size * rng.randf_range(1.3, 2.0)
			lump.radial_segments = 7
			lump.rings = 4
			part.mesh = lump
		part.material_override = _slag_material
		var offset := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized() * _radius * 0.3
		part.transform = Transform(Basis(Vector3(rng.randf(), rng.randf(), rng.randf()).normalized(), rng.randf_range(0, TAU)), offset)
		ore.add_child(part)


func _process(delta: float) -> void:
	heat = max(0.0, heat - delta)
	_show_heat()
	if heat <= 0.0:
		set_process(false)


# The slag's glow, from bright to none as it cools.
func _show_heat() -> void:
	if _slag_material != null:
		_slag_material.set_shader_param("emission_strength", 0.8 * heat / Constants.MINING_COOL_TIME)


static func _all_nodes(root: Node) -> Array:
	var out: Array = [root]
	for child in root.get_children():
		out += _all_nodes(child)
	return out


func get_display_name() -> String:
	var units := 0
	for commodity_id in salvage:
		units += int(salvage[commodity_id])
	if derelict:
		if has_crust():
			return Strings.t("chunk.debris", [units])
		return Strings.t("chunk.molten_alloy" if is_hot() else "chunk.alloy", [units])
	if has_crust():
		return Strings.t("chunk.rock", [units])
	return Strings.t("chunk.molten_ore" if is_hot() else "chunk.ore", [units])


func is_player() -> bool:
	return false


func apply_damage(_amount: float, _source: Node = null) -> void:
	pass  # Rock: shots only chip it


func register_hit(from_global: Vector3, damage: float, _aim_at = null) -> Vector3:
	cut(damage)
	return get_hull_point_facing(from_global)


func get_hull_point_facing(from_global: Vector3) -> Vector3:
	var to_chunk: Vector3 = global_transform.origin - from_global
	return global_transform.origin - to_chunk.normalized() * _radius * 0.8


func get_random_aim_point() -> Vector3:
	return global_transform.origin


func get_apparent_radius() -> float:
	return _radius


func get_hull_radius() -> float:
	return _radius


func get_signature() -> float:
	return max(Constants.SIG_MIN, _radius * Constants.SIG_PER_METRE_OF_SIZE)


func get_value() -> float:
	return 0.0


func get_salvage_units() -> int:
	var units := 0
	for commodity_id in salvage:
		units += int(salvage[commodity_id])
	return units


# Removes up to `units`, in name order; returns {id: units}.
func take_salvage(units: int) -> Dictionary:
	var taken := {}
	var ids: Array = salvage.keys()
	ids.sort()
	for commodity_id in ids:
		if units <= 0:
			break
		var amount: int = int(min(units, int(salvage[commodity_id])))
		if amount <= 0:
			continue
		taken[commodity_id] = amount
		units -= amount
		salvage[commodity_id] = int(salvage[commodity_id]) - amount
		if salvage[commodity_id] <= 0:
			salvage.erase(commodity_id)
	if salvage.empty() and not taken.empty():
		call_deferred("despawn")  # Stripped: nothing of it is left to see or harpoon again
	return taken


func recoverable_lances_for(salvager) -> int:
	return LanceController.recoverable_from(self, salvager)


func recover_lance_into(salvager) -> bool:
	return LanceController.recover_from(self, salvager)


# Room for `wanted` new chunks under ORE_CHUNK_MAX: how many may come (at least 1). With none
# free, the oldest chunks no ship holds (a laser or harpoon on it) are cleared to make room for one.
static func make_room(tree: SceneTree, wanted: int) -> int:
	var chunks: Array = tree.get_nodes_in_group("ore_chunk")
	var free_slots: int = Constants.ORE_CHUNK_MAX - chunks.size()
	if free_slots >= 1:
		return int(min(wanted, free_slots))
	trim(tree, Constants.ORE_CHUNK_MAX - 1)
	return 1


# Clears the oldest chunks no ship holds until at most `keep` are left (held ones stay, so there
# may be more).
static func trim(tree: SceneTree, keep: int) -> void:
	var chunks: Array = []
	for chunk in tree.get_nodes_in_group("ore_chunk"):
		if not chunk.is_queued_for_deletion():
			chunks.append(chunk)
	var excess: int = chunks.size() - keep
	if excess <= 0:
		return
	var held := {}
	for body in tree.get_nodes_in_group("agent_body"):
		var tools = body.get_node_or_null("ToolController") if not body.get("is_wreck") else null
		if tools != null:
			for index in range(tools.get_tool_count()):
				if is_instance_valid(tools.get_target(index)):
					held[tools.get_target(index)] = true
	chunks.sort_custom(OreChunkOrder, "older_first")
	for chunk in chunks:
		if excess <= 0:
			break
		if not held.has(chunk):
			chunk.despawn()
			excess -= 1


class OreChunkOrder:
	static func older_first(a, b) -> bool:
		return a.wreck_time_ms < b.wreck_time_ms


func despawn() -> void:
	if is_queued_for_deletion():
		return
	remove_from_group("ore_chunk")  # Gone from the count at once (make_room), not at the frame's end
	EventBus.emit_signal("agent_despawning", self)
	queue_free()
