# ShipWindow (scenes/ui/menus/ship_window.tscn): the HUD's SHIP button. Uses the shared
# YourShipView in read-only mode (with live Now stats) so out-of-station ship overview matches
# the docked YOUR SHIP tab.

extends "res://src/core/ui/helpers/modal_window.gd"

const Fitting = preload("res://src/core/systems/fitting.gd")

onready var _title: Label = $Panel/Overflow/Layout/Header/Title
onready var _summary: Label = $Panel/Overflow/Layout/Summary
onready var _ship_view: HBoxContainer = $Panel/Overflow/Layout/YourShipView
onready var _refit_note: Label = $Panel/Overflow/Layout/RefitNote


func _ready() -> void:
	._ready()


func _on_open() -> void:
	refresh()
	_ship_view.reset_scroll()


func refresh() -> void:
	var ship = GlobalRefs.player_agent_body
	if not is_instance_valid(ship) or ship.get("fit") == null or ship.get("fit_stats") == null:
		_title.text = Strings.t("ship.title")
		_summary.text = Strings.t("ship.none")
		_summary.visible = true
		_ship_view.visible = false
		_refit_note.visible = false
		return
	_summary.visible = false
	_title.text = Strings.t("ship.title_worth", [Fitting.part_name(GameState.player_ship_template_id).to_upper(), int(ship.get_value())])
	_ship_view.populate(ship, false, true)
	_refit_note.text = Strings.t("ship.refit_note", [_station_name(GameState.home_location_id)])
	_refit_note.visible = true


func _station_name(location_id: String) -> String:
	for station in get_tree().get_nodes_in_group("dockable_station"):
		if station.get("location_id") == location_id:
			return str(station.station_name)
	return location_id
