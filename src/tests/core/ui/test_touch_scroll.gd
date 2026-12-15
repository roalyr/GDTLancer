extends GutTest

const MapViewScript = preload("res://src/core/ui/map_window/map_view.gd")


func test_scroll_container_gets_touch_scroll_automatically() -> void:
	var scroll := ScrollContainer.new()
	scroll.rect_min_size = Vector2(300, 200)
	scroll.rect_size = Vector2(300, 200)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var button := Button.new()
	button.rect_min_size = Vector2(280, 120)
	button.text = "TEST"
	list.add_child(button)
	var spacer := Control.new()
	spacer.rect_min_size = Vector2(280, 400)
	list.add_child(spacer)
	scroll.add_child(list)
	add_child_autofree(scroll)
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")

	assert_gt(scroll.scroll_deadzone, 0, "ScrollContainer receives a positive scroll_deadzone automatically.")
	assert_not_null(scroll.get_node_or_null("TouchScroll"), "ScrollContainer receives TouchScroll handler automatically.")

	watch_signals(button)
	var center: Vector2 = button.get_global_rect().position + button.get_global_rect().size * 0.5
	var press := InputEventMouseButton.new()
	press.button_index = BUTTON_LEFT
	press.pressed = true
	press.position = center
	Input.parse_input_event(press)
	yield(get_tree(), "idle_frame")

	var drag := InputEventMouseMotion.new()
	drag.button_mask = BUTTON_MASK_LEFT
	drag.position = center + Vector2(0, -60)
	drag.relative = Vector2(0, -60)
	Input.parse_input_event(drag)
	yield(get_tree(), "idle_frame")

	var release := InputEventMouseButton.new()
	release.button_index = BUTTON_LEFT
	release.pressed = false
	release.position = center + Vector2(0, -60)
	Input.parse_input_event(release)
	yield(get_tree(), "idle_frame")

	assert_gt(scroll.scroll_vertical, 0, "Dragging past deadzone scrolls the ScrollContainer.")
	assert_signal_not_emitted(button, "pressed", "Dragging a child button to scroll must not fire pressed on release.")
	assert_eq(button.get_draw_mode(), BaseButton.DRAW_NORMAL, "Dragged button must not stay stuck in pressed/hover draw mode.")


func test_map_view_inside_scroll_container_pans_without_scroll_stealing_drag() -> void:
	var scroll := ScrollContainer.new()
	scroll.rect_min_size = Vector2(400, 300)
	scroll.rect_size = Vector2(400, 300)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var map_view: Control = MapViewScript.new()
	map_view.rect_min_size = Vector2(380, 260)
	box.add_child(map_view)
	var spacer := Control.new()
	spacer.rect_min_size = Vector2(380, 300)
	box.add_child(spacer)
	scroll.add_child(box)
	add_child_autofree(scroll)
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")

	var before: Vector2 = map_view.centre
	var center: Vector2 = map_view.get_global_rect().position + map_view.get_global_rect().size * 0.5
	var press := InputEventMouseButton.new()
	press.button_index = BUTTON_LEFT
	press.pressed = true
	press.position = center
	Input.parse_input_event(press)
	yield(get_tree(), "idle_frame")

	var drag := InputEventMouseMotion.new()
	drag.button_mask = BUTTON_MASK_LEFT
	drag.position = center + Vector2(-50, -40)
	drag.relative = Vector2(-50, -40)
	Input.parse_input_event(drag)
	yield(get_tree(), "idle_frame")

	var release := InputEventMouseButton.new()
	release.button_index = BUTTON_LEFT
	release.pressed = false
	release.position = center + Vector2(-50, -40)
	Input.parse_input_event(release)
	yield(get_tree(), "idle_frame")

	assert_ne(map_view.centre, before, "Dragging MapView pans the map even inside an overflow ScrollContainer.")
	assert_eq(scroll.scroll_vertical, 0, "Ancestor ScrollContainer does not steal MapView pan.")
