extends GutTest


func after_each() -> void:
	get_tree().paused = false
	get_tree().set_auto_accept_quit(true)
	Strings.set_language("en")


func test_main_menu_help_button_opens_help_window():
	var menu = preload("res://scenes/ui/menus/main_menu.tscn").instance()
	add_child_autofree(menu)
	yield(get_tree(), "idle_frame")
	assert_true(is_instance_valid(menu.btn_help), "MainMenu has ButtonHelp")
	assert_true(is_instance_valid(menu.help_window), "MainMenu instances HelpWindow")
	assert_false(menu.help_window.visible, "HelpWindow starts hidden")
	menu.btn_help.emit_signal("pressed")
	assert_true(menu.help_window.visible, "Pressing HELP opens HelpWindow")


func test_help_window_topics_localization_and_close():
	var prev_lang: String = Strings.language
	Strings.set_language("en")
	var help = preload("res://scenes/ui/menus/help_window.tscn").instance()
	add_child_autofree(help)
	yield(get_tree(), "idle_frame")
	help.open()
	assert_true(help.visible)
	assert_eq(help.topic, "overview")
	assert_eq(help._topic_list.get_child_count(), help.TOPICS.size())

	for tid in help.TOPICS:
		var btn = help._topic_list.get_node("Topic_" + tid)
		btn.emit_signal("pressed")
		assert_eq(help.topic, tid)
		assert_ne(help._topic_title.text.strip_edges(), "", tid + " title EN")
		assert_ne(help._topic_body.text.strip_edges(), "", tid + " body EN")

	var en_body: String = help._topic_body.text
	Strings.set_language("uk")
	assert_ne(help._topic_body.text.strip_edges(), "", "UK body non-empty")
	assert_ne(help._topic_body.text, en_body, "Language switch updates body text")

	help._close_btn.emit_signal("pressed")
	assert_false(help.visible, "CLOSE hides HelpWindow")
	Strings.set_language(prev_lang)
