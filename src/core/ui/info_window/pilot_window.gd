# PilotWindow (scenes/ui/menus/pilot_window.tscn): the HUD's PILOT button. Uses the shared
# PilotView in in-space mode (read-only standing + live bounty board with TARGET + active work).

extends "res://src/core/ui/helpers/modal_window.gd"

const Fitting = preload("res://src/core/systems/fitting.gd")
const InfoWindow = preload("res://src/core/ui/info_window/info_window.gd")
const PilotView = preload("res://src/core/ui/helpers/pilot_view.gd")

onready var _title: Label = $Panel/Overflow/Layout/Header/Title
onready var _summary: Label = $Panel/Overflow/Layout/Summary
onready var _pilot_view: HBoxContainer = $Panel/Overflow/Layout/PilotView


func _ready() -> void:
	._ready()
	_pilot_view.connect("target_selected", self, "_on_target_selected")


func _on_open() -> void:
	refresh()
	_pilot_view.reset_scroll()


func refresh() -> void:
	_title.text = Strings.t("pilot.title", [GameState.player_bank])
	var stored: int = 0
	for part_id in GameState.player_storage:
		stored += int(GameState.player_storage[part_id])
	_summary.text = Strings.t("pilot.summary", [
		_station_name(GameState.home_location_id).to_upper(), Fitting.part_name(GameState.player_ship_template_id).to_upper(),
		stored, InfoWindow.duration_text(GameState.play_time).to_upper()])
	_pilot_view.populate(GlobalRefs.player_agent_body, false, "")


static func standing_meaning(faction: String, word: String) -> String:
	return PilotView.standing_meaning(faction, word)


func _on_target_selected(ship) -> void:
	var player = GlobalRefs.player_agent_body
	var ctrl = player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(player) else null
	if ctrl != null and ctrl.has_method("_set_selected_target") and is_instance_valid(ship):
		ctrl._set_selected_target(ship)
	close()


func _station_name(location_id: String) -> String:
	for station in get_tree().get_nodes_in_group("dockable_station"):
		if station.get("location_id") == location_id:
			return str(station.station_name)
	return location_id
