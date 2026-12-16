# MainMenu: new game, save, load, settings (OptionsWindow) and exit; it asks nothing at start. Load reads the game's own saves
# only (GameStateManager mode "play": never evolution's); exiting a game in progress (the button or
# closing the window) asks whether to save first; a new game starts a fresh world, its havens flying
# the presets. Save and load ask for a slot (a list: the player's slots, and for loading the
# autosave's too); saving over a game asks first. The autosave's slot is never offered for saving.
# Save needs a game running (before one there is nothing to save), and New during one asks first, as
# Exit does. The clock in the corner is the device's time, kept current while the menu shows.

extends Control

onready var btn_new_game = $ScreenControls/MainButtonsHBoxContainer/ButtonStartNewGame
onready var btn_load_game = $ScreenControls/MainButtonsHBoxContainer/ButtonLoadGame
onready var btn_save_game = $ScreenControls/MainButtonsHBoxContainer/ButtonSaveGame
onready var btn_exit_game = $ScreenControls/MainButtonsHBoxContainer/ButtonExitgame
onready var btn_close = $ScreenControls/ButtonClose
onready var btn_help = $ScreenControls/ButtonHelp
onready var btn_settings = $ScreenControls/MainButtonsHBoxContainer/ButtonSettings
onready var time_label: Label = $ScreenControls/TimeLabel
onready var version_label: Label = $ScreenControls/VersionLabel
var options_window: Control = null
var help_window: Control = null
const OptionsWindowScene = preload("res://scenes/ui/menus/options_window.tscn")
const HelpWindowScene = preload("res://scenes/ui/menus/help_window.tscn")

const PromptDialog = preload("res://src/core/ui/helpers/prompt_dialog.gd")



func _ready() -> void:
	pause_mode = Node.PAUSE_MODE_PROCESS

	if is_instance_valid(btn_new_game) and not btn_new_game.is_connected("pressed", self, "_on_new_game_pressed"):
		btn_new_game.connect("pressed", self, "_on_new_game_pressed")
	if is_instance_valid(btn_load_game) and not btn_load_game.is_connected("pressed", self, "_on_load_game_pressed"):
		btn_load_game.connect("pressed", self, "_on_load_game_pressed")
	if is_instance_valid(btn_save_game) and not btn_save_game.is_connected("pressed", self, "_on_save_game_pressed"):
		btn_save_game.connect("pressed", self, "_on_save_game_pressed")
	if is_instance_valid(btn_exit_game) and not btn_exit_game.is_connected("pressed", self, "_on_exit_game_pressed"):
		btn_exit_game.connect("pressed", self, "_on_exit_game_pressed")
	if is_instance_valid(btn_close) and not btn_close.is_connected("pressed", self, "_on_close_pressed"):
		btn_close.connect("pressed", self, "_on_close_pressed")
	UiScale.connect("changed", self, "_on_ui_scale_changed")
	$ScreenControls.connect("resized", self, "fit_buttons")
	call_deferred("fit_buttons")  # After UiScale scaled the menu as it came in
	options_window = OptionsWindowScene.instance()
	add_child(options_window)
	if is_instance_valid(btn_settings):
		btn_settings.disabled = false
		btn_settings.connect("pressed", options_window, "open")
	help_window = HelpWindowScene.instance()
	add_child(help_window)
	if is_instance_valid(btn_help):
		btn_help.connect("pressed", help_window, "open")

	if is_instance_valid(EventBus) and EventBus.has_signal("main_menu_requested"):
		if not EventBus.is_connected("main_menu_requested", self, "_show_menu"):
			EventBus.connect("main_menu_requested", self, "_show_menu")

	_update_load_button_state()
	_refresh_close_button_state()
	if is_instance_valid(version_label):
		version_label.text = version_text()
	get_tree().set_auto_accept_quit(false)  # Closing the window asks first (_notification)
	# If nothing else requests it, show menu on boot.
	call_deferred("_show_menu")


func _process(_delta: float) -> void:
	if visible and is_instance_valid(time_label):
		var text: String = clock_text(OS.get_time())
		if time_label.text != text:
			time_label.text = text


# "HH:MM" of OS.get_time()'s {hour, minute}.
static func clock_text(time: Dictionary) -> String:
	return "%02d:%02d" % [int(time.get("hour", 0)), int(time.get("minute", 0))]


static func version_text() -> String:
	if Constants.BUILD_TIMESTAMP != "":
		return "%s-%s" % [Constants.APP_VERSION, Constants.BUILD_TIMESTAMP]
	return Constants.APP_VERSION


func _notification(what: int) -> void:
	if what == MainLoop.NOTIFICATION_WM_QUIT_REQUEST:
		_request_exit()


# --- Prompts ---

func _request_exit() -> void:
	if not _has_active_game_session():
		get_tree().quit()
		return
	_show_menu()
	var prompt = PromptDialog.ask(self, Strings.t("menu.exit.title"), Strings.t("menu.exit.text"), [["save", Strings.t("menu.exit.save")], ["exit", Strings.t("menu.exit.exit")], ["cancel", Strings.t("common.cancel")]])
	prompt.connect("chosen", self, "_on_exit_chosen")


func _on_exit_chosen(choice) -> void:
	match choice:
		"save":
			_pick_save_slot(true)  # Quits once saved
		"exit":
			get_tree().quit()


func _on_new_game_pressed() -> void:
	if not _has_active_game_session():
		_start_new_game()
		return
	var prompt = PromptDialog.ask(self, Strings.t("menu.new.title"), Strings.t("menu.new.text"), [["new", Strings.t("menu.new.yes")], ["cancel", Strings.t("common.cancel")]])
	prompt.connect("chosen", self, "_on_new_game_chosen")


func _on_new_game_chosen(choice) -> void:
	if choice == "new":
		_start_new_game()


func _start_new_game() -> void:
	visible = false
	if is_instance_valid(EventBus) and EventBus.has_signal("new_game_requested"):
		EventBus.emit_signal("new_game_requested")
	else:
		printerr("MainMenu: EventBus missing signal 'new_game_requested'.")


func _on_load_game_pressed() -> void:
	if not is_instance_valid(GameStateManager):
		printerr("MainMenu: GameStateManager unavailable.")
		return

	if not GameStateManager.has_any_save():
		_update_load_button_state()
		return
	var choices: Array = []
	for slot in [GameStateManager.AUTOSAVE_SLOT] + GameStateManager.manual_slots():
		choices.append([str(slot), GameStateManager.slot_label(slot), not GameStateManager.has_save_file(slot)])
	choices.append(["cancel", Strings.t("common.cancel")])
	PromptDialog.ask_list(self, Strings.t("menu.load.title"), Strings.t("menu.load.text"), choices).connect("chosen", self, "_on_load_slot_chosen")


func _on_load_slot_chosen(choice) -> void:
	if choice == "cancel":
		return
	if GameStateManager.load_game(int(choice)):
		visible = false
	else:
		_show_menu()


func _on_save_game_pressed() -> void:
	if not is_instance_valid(GameStateManager):
		printerr("MainMenu: GameStateManager unavailable.")
		return
	if not _has_active_game_session():  # Nothing to save yet (the button is greyed out then)
		_refresh_close_button_state()
		return
	_pick_save_slot(false)


# The player's slots (not the autosave's), to save in; `then_quit`: the exit's SAVE AND EXIT.
func _pick_save_slot(then_quit: bool) -> void:
	var choices: Array = []
	for slot in GameStateManager.manual_slots():
		choices.append([str(slot), GameStateManager.slot_label(slot)])
	choices.append(["cancel", Strings.t("common.cancel")])
	PromptDialog.ask_list(self, Strings.t("menu.save.title"), Strings.t("menu.save.text"), choices).connect("chosen", self, "_on_save_slot_chosen", [then_quit])


func _on_save_slot_chosen(choice, then_quit: bool) -> void:
	if choice == "cancel":
		return
	var slot: int = int(choice)
	if GameStateManager.has_save_file(slot):
		var prompt = PromptDialog.ask(self, Strings.t("menu.overwrite.title", [slot]), GameStateManager.slot_label(slot), [["save", Strings.t("menu.overwrite.yes")], ["cancel", Strings.t("common.cancel")]])
		prompt.connect("chosen", self, "_on_overwrite_chosen", [slot, then_quit])
		return
	_save_in(slot, then_quit)


func _on_overwrite_chosen(choice, slot: int, then_quit: bool) -> void:
	if choice == "save":
		_save_in(slot, then_quit)


func _save_in(slot: int, then_quit: bool) -> void:
	var success: bool = GameStateManager.save_game(slot)
	_update_load_button_state()
	if success and then_quit:
		get_tree().quit()
		return
	_show_save_notification(success, slot)


func _show_save_notification(success: bool, slot: int = -1) -> void:
	if success:
		PromptDialog.tell(self, Strings.t("menu.saved.title"), Strings.t("menu.saved.slot", [slot]) if slot > 0 else Strings.t("menu.saved.text"))
	else:
		PromptDialog.tell(self, Strings.t("menu.save_failed.title"), Strings.t("menu.save_failed.text"))


func _on_exit_game_pressed() -> void:
	_request_exit()


func _on_close_pressed() -> void:
	if not _has_active_game_session():
		return
	visible = false
	get_tree().paused = false


func _update_load_button_state() -> void:
	if not is_instance_valid(btn_load_game):
		return
	if is_instance_valid(GameStateManager) and GameStateManager.has_method("has_any_save"):
		btn_load_game.disabled = not GameStateManager.has_any_save()
	else:
		btn_load_game.disabled = true
	btn_load_game.modulate.a = 0.35 if btn_load_game.disabled else 1.0


# The row of big buttons at the menu's scale (its ScreenControls is a UiScale layout) while it fits
# across the screen and between the title and the version and time lines; past that as large as
# fits. Their words keep the UI scale.
func fit_buttons() -> void:
	var row: Control = $ScreenControls/MainButtonsHBoxContainer
	if not row.has_meta(UiScale.BASE):
		return  # Not yet scaled: UiScale's "changed" comes after
	var scale: float = UiScale.layout_factor
	var area: Vector2 = $ScreenControls.rect_size
	var width: float = 0.0
	var height: float = 0.0
	for button in row.get_children():
		var size: Vector2 = UiScale.base_of(button, "rect_min_size")
		width += size.x
		height = max(height, size.y)
	width += UiScale.base_of(row, "separation") * max(0, row.get_child_count() - 1)
	var side: float = UiScale.base_of($ScreenControls/VersionLabel, "margin_left") * scale  # The version line's margin
	var top: float = UiScale.base_of($ScreenControls/TitleLabel, "margin_bottom") * scale + side  # Clear of the title
	var fit: float = scale
	if width > 0.0:
		fit = min(fit, (area.x - 2.0 * side) / width)
	if height > 0.0:
		fit = min(fit, (area.y - 2.0 * top) / height)
	UiScale.set_subtree_factor(row, max(fit, 0.25))


func _on_ui_scale_changed(_factor: float) -> void:
	fit_buttons()


# Close and Save need a game running: Close is not shown without one, Save is dimmed.
func _refresh_close_button_state() -> void:
	if is_instance_valid(btn_close):
		btn_close.visible = _has_active_game_session()
	if is_instance_valid(btn_save_game):
		btn_save_game.disabled = not _has_active_game_session()
		btn_save_game.modulate.a = 0.35 if btn_save_game.disabled else 1.0


func _has_active_game_session() -> bool:
	return GameState.current_sector_id != "" or is_instance_valid(GameState.current_zone_instance)


func _show_menu() -> void:
	visible = true
	get_tree().paused = true
	_update_load_button_state()
	_refresh_close_button_state()
	if is_instance_valid(version_label):
		version_label.text = version_text()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel") and _has_active_game_session():
		_on_close_pressed()
		get_tree().set_input_as_handled()
