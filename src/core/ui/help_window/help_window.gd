# HelpWindow: main-menu reference manual with a topic sidebar and localized body text.
extends Control

const TabLook = preload("res://src/core/ui/helpers/tab_look.gd")

const TOPICS = ["overview", "flight", "hud", "combat", "interactions", "fitting", "map", "factions", "mining"]

var topic: String = "overview"

onready var _title: Label = $Panel/Overflow/Layout/Header/Title
onready var _close_btn: Button = $Panel/Overflow/Layout/Header/ButtonClose
onready var _note: Label = $Panel/Overflow/Layout/Note
onready var _topic_list: VBoxContainer = $Panel/Overflow/Layout/Body/SidebarScroll/TopicList
onready var _text_scroll: ScrollContainer = $Panel/Overflow/Layout/Body/TextScroll
onready var _topic_title: Label = $Panel/Overflow/Layout/Body/TextScroll/TextBox/TopicTitle
onready var _topic_body: Label = $Panel/Overflow/Layout/Body/TextScroll/TextBox/TopicBody


func _ready() -> void:
	pause_mode = Node.PAUSE_MODE_PROCESS
	_close_btn.connect("pressed", self, "close")
	if is_instance_valid(Strings) and Strings.has_signal("changed"):
		Strings.connect("changed", self, "_on_language_changed")
	_rebuild_topics()
	refresh()


func open() -> void:
	refresh()
	visible = true


func close() -> void:
	visible = false


func select_topic(topic_id: String) -> void:
	if not topic_id in TOPICS:
		return
	topic = topic_id
	refresh()
	if is_instance_valid(_text_scroll):
		_text_scroll.scroll_vertical = 0


func refresh() -> void:
	if is_instance_valid(_title):
		_title.text = Strings.t("help.title")
	if is_instance_valid(_close_btn):
		_close_btn.text = Strings.t("common.close")
	if is_instance_valid(_note):
		_note.text = Strings.t("help.note")
	if is_instance_valid(_topic_list):
		for tid in TOPICS:
			var btn = _topic_list.get_node_or_null("Topic_" + tid)
			if btn != null:
				TabLook.show(btn, Strings.t("help.topic.%s.title" % tid), tid == topic)
	if is_instance_valid(_topic_title):
		_topic_title.text = Strings.t("help.topic.%s.title" % topic)
	if is_instance_valid(_topic_body):
		_topic_body.text = Strings.t("help.topic.%s.body" % topic)


func _rebuild_topics() -> void:
	if not is_instance_valid(_topic_list):
		return
	for child in _topic_list.get_children():
		child.queue_free()
	for tid in TOPICS:
		var btn := Button.new()
		btn.name = "Topic_" + tid
		btn.theme_type_variation = "TabButton"
		btn.rect_min_size = Vector2(0, 52)
		btn.size_flags_horizontal = SIZE_EXPAND_FILL
		btn.focus_mode = FOCUS_NONE
		btn.align = Button.ALIGN_LEFT
		btn.connect("pressed", self, "select_topic", [tid])
		_topic_list.add_child(btn)


func _on_language_changed(_lang = null) -> void:
	refresh()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		get_tree().set_input_as_handled()
		close()
