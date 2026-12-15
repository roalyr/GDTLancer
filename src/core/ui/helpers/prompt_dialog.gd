# PromptDialog: the game's one prompt for every question and notice: a title, any text, and as many
# answers as it needs (one, OK, for a notice). scenes/ui/shared/prompt_dialog.tscn is its look, in
# the main theme (its frame: the theme's PanelContainer style; its hidden Choice button is the
# pattern for the answers). Blocks the pointer as a whole while it shows; frees itself once answered.
#     var prompt = PromptDialog.ask(self, "Save before exiting?", "...", [["save", "SAVE AND EXIT"], ["cancel", "CANCEL"]])
#     prompt.connect("chosen", self, "_on_exit_chosen")
#     PromptDialog.tell(self, "Saved", "THE GAME IS SAVED.")  # A notice: one OK
#     PromptDialog.ask_list(self, "Load", "", [["1", "SLOT 1 ..."], ["2", "SLOT 2: EMPTY", true]])  # One under another; true: greyed out

extends Control

signal chosen(choice)

const SCENE_PATH = "res://scenes/ui/shared/prompt_dialog.tscn"
const LIST_WIDTH = 1000.0  # px: a list answer's width (ask_list)


var _choices: Array = []


static func ask(parent: Node, title: String, text: String, choices: Array) -> Control:
	var prompt = load(SCENE_PATH).instance()
	prompt.build(title, text, choices)
	parent.add_child(prompt)
	return prompt


# The answers one under another, wide (a list of save slots): the last one (a cancel) stays in the
# row below. A choice's third item, true, greys it out (shown, not pickable).
static func ask_list(parent: Node, title: String, text: String, choices: Array) -> Control:
	var prompt = load(SCENE_PATH).instance()
	prompt.build(title, text, choices, true)
	parent.add_child(prompt)
	return prompt


# A notice: `text` and an OK.
static func tell(parent: Node, title: String, text: String) -> Control:
	return ask(parent, title, text, [["ok", Strings.t("common.ok")]])


func build(title: String, text: String, choices: Array, vertical: bool = false) -> void:
	_choices = choices
	$Overflow/Center/Frame/Box/Title.text = title.to_upper()
	$Overflow/Center/Frame/Box/Text.text = text
	$Overflow/Center/Frame/Box/Text.visible = text != ""
	var viewport_w: float = get_viewport().get_visible_rect().size.x if get_viewport() != null else 1920.0
	var max_list_w: float = min(LIST_WIDTH, max(480.0, (viewport_w - 160.0) / max(UiScale.factor, 0.5)))
	var text_node: Label = $Overflow/Center/Frame/Box/Text
	text_node.rect_min_size = Vector2(min(640.0, max_list_w), 0)
	var pattern: Button = $Overflow/Center/Frame/Box/Choices/Choice
	var choice_count: int = 1 if vertical else max(1, choices.size())
	var max_choice_w: float = min(UiScale.base_of(pattern, "rect_min_size").x, max(160.0, (max_list_w - 16.0 * (choice_count - 1)) / choice_count))
	var list: VBoxContainer = null
	if vertical:
		list = VBoxContainer.new()
		list.name = "List"
		list.mouse_filter = MOUSE_FILTER_IGNORE
		list.add_constant_override("separation", 8)
		$Overflow/Center/Frame/Box.add_child_below_node($Overflow/Center/Frame/Box/Text, list)
	for index in range(choices.size()):
		var choice: Array = choices[index]
		var button: Button = pattern.duplicate()
		button.name = "Choice_%s" % choice[0]
		button.text = str(choice[1]).to_upper()
		button.visible = true
		button.disabled = choice.size() > 2 and bool(choice[2])
		button.connect("pressed", self, "_on_choice", [choice[0]])
		if list != null and index < choices.size() - 1:
			button.rect_min_size = Vector2(max_list_w, UiScale.base_of(pattern, "rect_min_size").y)  # At UI scale 1.0: UiScale scales it
			button.clip_text = true
			list.add_child(button)
		else:
			button.rect_min_size = Vector2(max_choice_w, UiScale.base_of(pattern, "rect_min_size").y)
			pattern.get_parent().add_child(button)


func _unhandled_input(event: InputEvent) -> void:
	if not visible or not event.is_action_pressed("ui_cancel"):
		return
	for choice in _choices:
		if str(choice[0]) == "cancel" and not (choice.size() > 2 and bool(choice[2])):
			get_tree().set_input_as_handled()
			_on_choice(choice[0])
			return
	if _choices.size() == 1 and not (_choices[0].size() > 2 and bool(_choices[0][2])):
		get_tree().set_input_as_handled()
		_on_choice(_choices[0][0])


func _on_choice(choice) -> void:
	emit_signal("chosen", choice)
	queue_free()
