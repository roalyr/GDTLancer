# ModalWindow: shared base for full-screen modal windows (Options, Help, Map, Pilot, Ship,
# Interaction, Fitting, Debug). Centralizes open/close, pause save/restore, Esc (ui_cancel),
# auto-close on docking, and row striping.

extends Control

export var pauses_game: bool = true
export var close_on_dock: bool = true

var _was_paused: bool = false


func _ready() -> void:
	pause_mode = PAUSE_MODE_PROCESS
	var close_btn: Node = get_node_or_null("Panel/Overflow/Layout/Header/ButtonClose")
	if close_btn is BaseButton and not close_btn.is_connected("pressed", self, "close"):
		close_btn.connect("pressed", self, "close")
	if close_on_dock and is_instance_valid(EventBus) and EventBus.has_signal("player_docked"):
		if not EventBus.is_connected("player_docked", self, "_on_player_docked"):
			EventBus.connect("player_docked", self, "_on_player_docked")


func open() -> void:
	if not visible:
		if pauses_game:
			_was_paused = get_tree().paused
			get_tree().paused = true
		visible = true
	_on_open()


func close() -> void:
	if not visible:
		return
	visible = false
	if pauses_game:
		get_tree().paused = _was_paused
	_on_close()


func toggle() -> void:
	if visible:
		close()
	else:
		open()


func _on_open() -> void:
	pass


func _on_close() -> void:
	pass


func _on_cancel() -> void:
	close()


func _on_player_docked(_location_id) -> void:
	if close_on_dock:
		close()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		get_tree().set_input_as_handled()
		_on_cancel()


static func stripe_row(row: Control, index: int) -> void:
	row.theme_type_variation = "StoreRow" if index % 2 == 0 else "StoreRowAlt"
