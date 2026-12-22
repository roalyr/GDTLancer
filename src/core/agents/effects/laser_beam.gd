# LaserBeam: a faint line from a shooter to where its laser shot landed, so it reads who is firing
# at whom. Lasers are invisible in vacuum: this is a gameplay cue, kept barely visible
# (Constants.LASER_BEAM_BRIGHTNESS), fading out over Constants.LASER_BEAM_DURATION.
# - One ImmediateGeometry line, top level (world space). Both ends follow their bodies while it
#   fades: the shooter's centre (inside its hull) and the hit point, kept in the hit body's space.
# - Shared material (laser_beam_material.tres); colour and brightness per beam in the vertex colour.

extends ImmediateGeometry
const Interp = preload("res://src/core/utils/interp.gd")

const BeamMaterial = preload("res://assets/art/effects/laser_beam_material.tres")

var _from: Spatial = null
var _to: Spatial = null
var _to_local := Vector3.ZERO  # Hit point in the hit body's space
var _color := Color.white
var _age := 0.0


func _init() -> void:
	Interp.keep_out(self)
	set_as_toplevel(true)


# A beam from `from_body` to `hit_point` (world) on `to_body`, in `color`.
func setup(from_body: Spatial, to_body: Spatial, hit_point: Vector3, color: Color) -> void:
	_from = from_body
	_to = to_body
	_to_local = to_body.to_local(hit_point)
	_color = color


func _ready() -> void:
	Interp.keep_out(self)
	set_as_toplevel(true)
	material_override = BeamMaterial
	cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	_redraw()
	Interp.placed(self)


func _process(delta: float) -> void:
	_age += delta
	if _age >= Constants.LASER_BEAM_DURATION or not is_instance_valid(_from) or not is_instance_valid(_to) \
			or not _from.is_inside_tree() or not _to.is_inside_tree() \
			or _from.get("is_docked") or _to.get("is_docked"):
		queue_free()
		return
	_redraw()


# Brightness now (vertex alpha): full when fired, fading linearly to 0.
func get_brightness() -> float:
	return Constants.LASER_BEAM_BRIGHTNESS * clamp(1.0 - _age / Constants.LASER_BEAM_DURATION, 0.0, 1.0)


func get_end_points() -> Array:
	return [Interp.origin(_from), Interp.transform(_to).xform(_to_local)]  # Where they are drawn


func _redraw() -> void:
	if not is_instance_valid(_from) or not is_instance_valid(_to):
		return
	var ends: Array = get_end_points()
	global_transform = Transform(Basis(), ends[0])
	clear()
	begin(Mesh.PRIMITIVE_LINES)
	set_color(Color(_color.r, _color.g, _color.b, get_brightness()))
	add_vertex(Vector3.ZERO)
	add_vertex(ends[1] - ends[0])
	end()
