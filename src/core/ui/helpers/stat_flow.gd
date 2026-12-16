# StatFlow: width-aware wrapping container for ship stat cells. Packs children left-to-right
# and wraps anything that would overflow to the next row, with a scrollbar-width anti-oscillation
# guard when hosted inside a ScrollContainer.

extends Container

export var h_separation: int = 16
export var v_separation: int = 6

var _cached_height: float = 0.0
var _width_at_height: float = -1.0


func _ready() -> void:
	if is_instance_valid(Settings) and Settings.has_signal("changed"):
		Settings.connect("changed", self, "_on_settings_changed")


func _on_settings_changed(key: String, _value) -> void:
	if key == "ui_scale":
		reset_layout()


func reset_layout() -> void:
	_cached_height = 0.0
	_width_at_height = -1.0
	minimum_size_changed()
	queue_sort()


func _get_minimum_size() -> Vector2:
	return Vector2(0.0, _cached_height)


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN:
		_layout()


func _layout() -> void:
	var w: float = rect_size.x
	var x: float = 0.0
	var y: float = 0.0
	var row_h: float = 0.0
	var any: bool = false
	for child in get_children():
		if not (child is Control) or not child.visible or child.is_queued_for_deletion():
			continue
		var ms: Vector2 = child.get_combined_minimum_size()
		if w > 1.0 and x > 0.0 and x + ms.x > w:
			x = 0.0
			y += row_h + v_separation
			row_h = 0.0
		fit_child_in_rect(child, Rect2(Vector2(x, y), ms))
		x += ms.x + h_separation
		row_h = max(row_h, ms.y)
		any = true
	var total_h: float = (y + row_h) if any else 0.0
	var width_jumped: bool = _width_at_height < 0.0 or abs(w - _width_at_height) > 20.0
	if total_h > _cached_height + 0.5 or (width_jumped and abs(total_h - _cached_height) > 0.5):
		_cached_height = total_h
		_width_at_height = w
		minimum_size_changed()
