# DamageIndicator: pure-2D center-ring damage indicator on MainHUD (works regardless of FX /
# hit_effects settings). Shows a directional arc toward a Spatial attacker just inside ThreatRing,
# or a full-ring pulse for non-directional / hazard damage, fading out with zero idle cost.

extends Control

const Interp = preload("res://src/core/utils/interp.gd")
const ThreatRing = preload("res://src/core/ui/main_hud/threat_ring.gd")

const MAX_HITS = 8
const ARC_SEGMENTS = 12
const RING_SEGMENTS = 48

var _canvas: Control = null
var _hits: Array = []  # [{"id": int, "source": WeakRef, "point": Vector3, "intensity": float}]
var _ring_intensity: float = 0.0


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	anchor_right = 1.0
	anchor_bottom = 1.0
	_canvas = Control.new()
	_canvas.name = "Canvas"
	_canvas.mouse_filter = MOUSE_FILTER_IGNORE
	_canvas.anchor_right = 1.0
	_canvas.anchor_bottom = 1.0
	_canvas.visible = false
	_canvas.connect("draw", self, "_draw_canvas")
	add_child(_canvas)
	if EventBus:
		if not EventBus.is_connected("agent_damaged", self, "_on_agent_damaged"):
			EventBus.connect("agent_damaged", self, "_on_agent_damaged")
		if not EventBus.is_connected("zone_unloading", self, "_on_clear"):
			EventBus.connect("zone_unloading", self, "_on_clear")
		if not EventBus.is_connected("player_docked", self, "_on_clear"):
			EventBus.connect("player_docked", self, "_on_clear")
	set_process(false)


func _on_clear(_arg = null) -> void:
	_hits = []
	_ring_intensity = 0.0
	set_process(false)
	if is_instance_valid(_canvas):
		_canvas.visible = false
		_canvas.update()


func _on_agent_damaged(body, amount, source) -> void:
	if not is_instance_valid(body) or body != GlobalRefs.player_agent_body or float(amount) <= 0.0:
		return
	var hull_max: float = max(float(body.get("hull_max")) if body.get("hull_max") != null else 100.0, 1.0)
	var intensity: float = clamp(float(amount) / hull_max * Constants.DAMAGE_INDICATOR_SCALE, Constants.DAMAGE_INDICATOR_MIN_INTENSITY, 1.0)
	if is_instance_valid(source) and source is Spatial and source != body:
		var id: int = source.get_instance_id()
		var point: Vector3 = Interp.origin(source)
		var updated := false
		for entry in _hits:
			if entry.id == id:
				entry.point = point
				entry.intensity = min(1.0, max(entry.intensity, intensity) + intensity * 0.35)
				updated = true
				break
		if not updated:
			if _hits.size() >= MAX_HITS:
				var weakest: int = 0
				for i in range(1, _hits.size()):
					if _hits[i].intensity < _hits[weakest].intensity:
						weakest = i
				_hits.remove(weakest)
			_hits.append({"id": id, "source": weakref(source), "point": point, "intensity": intensity})
	else:
		_ring_intensity = min(1.0, max(_ring_intensity, intensity) + intensity * 0.35)
	set_process(true)
	if is_instance_valid(_canvas):
		_canvas.visible = true
		_canvas.update()


func _process(delta: float) -> void:
	var decay: float = delta / max(Constants.DAMAGE_INDICATOR_FADE_TIME, 0.01)
	_ring_intensity = max(0.0, _ring_intensity - decay)
	for i in range(_hits.size() - 1, -1, -1):
		var entry: Dictionary = _hits[i]
		entry.intensity -= decay
		if entry.intensity <= 0.0:
			_hits.remove(i)
			continue
		var src = entry.source.get_ref()
		if is_instance_valid(src) and src is Spatial and src.is_inside_tree():
			entry.point = Interp.origin(src)
	if _ring_intensity <= 0.0 and _hits.empty():
		set_process(false)
		if is_instance_valid(_canvas):
			_canvas.visible = false
			_canvas.update()
	elif is_instance_valid(_canvas):
		_canvas.visible = true
		_canvas.update()


func _draw_canvas() -> void:
	if not is_instance_valid(_canvas) or (_ring_intensity <= 0.0 and _hits.empty()):
		return
	var centre: Vector2 = _canvas.rect_size * 0.5
	var radius: float = min(_canvas.rect_size.x, _canvas.rect_size.y) * Constants.DAMAGE_INDICATOR_RADIUS_SHARE
	if _ring_intensity > 0.0:
		var colour: Color = Constants.DAMAGE_INDICATOR_COLOR
		colour.a *= _ring_intensity * 0.85
		var width: float = Constants.DAMAGE_INDICATOR_WIDTH * lerp(0.45, 0.85, _ring_intensity)
		_canvas.draw_arc(centre, radius, 0.0, TAU, RING_SEGMENTS, Color(0, 0, 0, colour.a * 0.55), width + 3.0, true)
		_canvas.draw_arc(centre, radius, 0.0, TAU, RING_SEGMENTS, colour, width, true)
	if not _hits.empty():
		var camera = GlobalRefs.main_camera
		if is_instance_valid(camera):
			for entry in _hits:
				_draw_arc(centre, radius, ThreatRing.screen_direction(camera.global_transform, entry.point), entry.intensity)


func _draw_arc(centre: Vector2, radius: float, direction: Vector2, intensity: float) -> void:
	var center_angle: float = direction.angle()
	var half_span: float = deg2rad(Constants.DAMAGE_INDICATOR_ARC_DEG) * 0.5
	var half_thickness: float = Constants.DAMAGE_INDICATOR_WIDTH * lerp(0.5, 1.0, intensity) * 0.5
	var outer := PoolVector2Array()
	var inner := PoolVector2Array()
	for i in range(ARC_SEGMENTS + 1):
		var t: float = float(i) / float(ARC_SEGMENTS)
		var angle: float = lerp(center_angle - half_span, center_angle + half_span, t)
		var normal := Vector2(cos(angle), sin(angle))
		var taper: float = 0.15 + 0.85 * sin(t * PI)
		outer.append(centre + normal * (radius + half_thickness * taper))
		inner.append(centre + normal * (radius - half_thickness * taper))
	var poly := PoolVector2Array()
	for p in outer:
		poly.append(p)
	for i in range(inner.size() - 1, -1, -1):
		poly.append(inner[i])
	var colour: Color = Constants.DAMAGE_INDICATOR_COLOR
	colour.a *= intensity
	_canvas.draw_colored_polygon(poly, colour)
	var outline := PoolVector2Array()
	for p in poly:
		outline.append(p)
	outline.append(poly[0])
	_canvas.draw_polyline(outline, Color(0, 0, 0, colour.a * 0.65), 1.5, true)
