# TouchScroll: attached automatically to every ScrollContainer by UiScale so single-finger /
# mouse drags scroll reliably even when the drag starts on a child Button, without firing it.

extends Node

var _scroll: ScrollContainer = null
var _pressing: bool = false
var _dragging: bool = false
var _press_pos: Vector2 = Vector2.ZERO
var _last_pos: Vector2 = Vector2.ZERO


func _ready() -> void:
	pause_mode = Node.PAUSE_MODE_PROCESS
	_scroll = get_parent() as ScrollContainer
	if is_instance_valid(_scroll):
		_scroll.connect("visibility_changed", self, "_sync_input")
	_sync_input()


func _sync_input() -> void:
	var active: bool = is_instance_valid(_scroll) and _scroll.is_visible_in_tree()
	set_process_input(active)
	if not active:
		_cancel()


func _notification(what: int) -> void:
	if what == MainLoop.NOTIFICATION_WM_FOCUS_OUT:
		_cancel()


func _cancel() -> void:
	_pressing = false
	_dragging = false


func _input(event: InputEvent) -> void:
	if not is_instance_valid(_scroll) or not _scroll.is_visible_in_tree():
		_cancel()
		return
	if event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
		if event.pressed:
			if not _can_claim_press(event.position):
				return
			_pressing = true
			_dragging = false
			_press_pos = event.position
			_last_pos = event.position
		elif _pressing:
			var was_dragging: bool = _dragging
			_cancel()
			if was_dragging:
				_release_pressed_buttons(_scroll)
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _pressing:
		var total: Vector2 = event.position - _press_pos
		var deadzone: float = float(max(_scroll.scroll_deadzone, 1))
		if not _dragging and total.length() > deadzone:
			_dragging = true
			_release_pressed_buttons(_scroll)
		if _dragging:
			var step: Vector2 = event.position - _last_pos
			_last_pos = event.position
			if _scroll.scroll_vertical_enabled:
				_scroll.scroll_vertical -= int(round(step.y))
			if _scroll.scroll_horizontal_enabled:
				_scroll.scroll_horizontal -= int(round(step.x))
			get_viewport().set_input_as_handled()


func _can_claim_press(pos: Vector2) -> bool:
	if not _scroll.get_global_rect().has_point(pos):
		return false
	var vbar: ScrollBar = _scroll.get_v_scrollbar()
	var hbar: ScrollBar = _scroll.get_h_scrollbar()
	var can_v: bool = _scroll.scroll_vertical_enabled and is_instance_valid(vbar) and vbar.max_value > vbar.page
	var can_h: bool = _scroll.scroll_horizontal_enabled and is_instance_valid(hbar) and hbar.max_value > hbar.page
	if not can_v and not can_h:
		return false
	if is_instance_valid(vbar) and vbar.visible and vbar.get_global_rect().has_point(pos):
		return false
	if is_instance_valid(hbar) and hbar.visible and hbar.get_global_rect().has_point(pos):
		return false
	if _has_inner_scroll_or_drag_control(_scroll, pos):
		return false
	return true


static func _has_inner_scroll_or_drag_control(node: Node, pos: Vector2) -> bool:
	for child in node.get_children():
		if not (child is Control) or not child.is_visible_in_tree():
			continue
		if (child is ScrollContainer or child is Slider or child is LineEdit or child is ViewportContainer or child.has_meta("touch_scroll_ignore")) and child.get_global_rect().has_point(pos):
			return true
		if _has_inner_scroll_or_drag_control(child, pos):
			return true
	return false


static func _release_pressed_buttons(node: Node) -> void:
	for child in node.get_children():
		if child is BaseButton and child.is_visible_in_tree():
			if not child.disabled:
				child.disabled = true
				child.disabled = false
			child.notification(Control.NOTIFICATION_MOUSE_EXIT)
		_release_pressed_buttons(child)
