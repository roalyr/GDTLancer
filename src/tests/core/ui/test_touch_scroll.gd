extends GutTest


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
