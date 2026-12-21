# JobsView: shared docked JOBS tab for assigned work (Patrol Duty, wing, escort, accrued patrol
# wages) and bounties (redeemable bounty vouchers + live sector wanted list).

extends HBoxContainer

signal status_changed(text)

const Standing = preload("res://src/core/systems/standing.gd")
const Wages = preload("res://src/core/systems/wages.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const Interactions = preload("res://src/core/systems/interactions.gd")
const ModalWindow = preload("res://src/core/ui/helpers/modal_window.gd")
const InfoWindow = preload("res://src/core/ui/info_window/info_window.gd")
const HeadingScene = preload("res://scenes/ui/menus/fitting/fitting_heading.tscn")
const RowScene = preload("res://scenes/ui/menus/fitting/fitting_row.tscn")
const NoteScene = preload("res://scenes/ui/menus/fitting/fitting_note.tscn")
const RowButtonScene = preload("res://scenes/ui/menus/fitting/fitting_row_button.tscn")

const BOUNTY_BOARD_MAX = 15

onready var _work_scroll: ScrollContainer = $Work/Scroll
onready var _work_list: VBoxContainer = $Work/Scroll/List
onready var _bounties_scroll: ScrollContainer = $Bounties/Scroll
onready var _bounties_list: VBoxContainer = $Bounties/Scroll/List

var _ship_body = null
var _docked_location_id: String = ""


func populate(ship_body, docked_location_id: String = "") -> void:
	_ship_body = ship_body
	_docked_location_id = docked_location_id
	_clear_list(_work_list)
	_clear_list(_bounties_list)
	_fill_patrol_duty()
	_fill_work()
	_fill_vouchers()
	_fill_bounty_board()


func reset_scroll() -> void:
	if is_instance_valid(_work_scroll):
		_work_scroll.scroll_vertical = 0
	if is_instance_valid(_bounties_scroll):
		_bounties_scroll.scroll_vertical = 0


func _fill_patrol_duty() -> void:
	_add_heading(_work_list, Strings.t("jobs.patrol_section"))
	var station = _find_station(_docked_location_id)
	var loc_faction: String = str(station.get("faction")) if is_instance_valid(station) and station.get("faction") != null else Havens.faction_of(_docked_location_id)
	if loc_faction == "" or not TemplateDatabase.factions.get(loc_faction, {}).get("patrol_wages", false):
		_add_note(_work_list, Strings.t("jobs.patrol_unavailable"))
		return
	var fname: String = str(TemplateDatabase.factions.get(loc_faction, {}).get("name", loc_faction))
	var patrol_active: bool = Interactions.is_patrol_active(loc_faction)
	var row: Control = _add_row(_work_list, "%s  %s" % [fname, Strings.t("interact.option.patrol")], Strings.t("interact.about.patrol", [fname]))
	if is_instance_valid(station) and (patrol_active or Interactions.can_patrol_station(_ship_body, station) == ""):
		var btn: Button = RowButtonScene.instance()
		btn.text = "%s: %s" % [Strings.t("interact.option.patrol"), Strings.t("hud.on") if patrol_active else Strings.t("hud.off")]
		btn.focus_mode = FOCUS_NONE
		btn.connect("pressed", self, "_on_patrol_toggled", [station])
		row.get_node("Row").add_child(btn)
	elif is_instance_valid(station):
		_add_note(_work_list, Interactions.can_patrol_station(_ship_body, station))


func _fill_work() -> void:
	_add_heading(_work_list, Strings.t("pilot.work"))
	var ship = _ship_body
	var any: bool = false
	var wings: Array = Interactions.wingmen(ship)
	if not wings.empty():
		any = true
		var share_pct: int = int(round(100.0 / float(wings.size() + 1)))
		for w in wings:
			_add_row(_work_list, Strings.t("pilot.wingman", [Interactions.name_of(w)]), Strings.t("pilot.wingman_note", [share_pct]))
	var controller = ship.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(ship) else null
	var ward = controller.get("escort_ward") if controller != null else null
	if is_instance_valid(ward):
		any = true
		_add_row(_work_list, Strings.t("pilot.escorting", [Interactions.name_of(ward)]), Strings.t("pilot.escorting_note"))
	for pf in GameState.player_patrol_factions:
		any = true
		var p_spec: Dictionary = TemplateDatabase.factions.get(pf, {})
		_add_row(_work_list, Strings.t("pilot.patrol_duty", [p_spec.get("name", pf)]), Strings.t("pilot.patrol_duty_note"))
	var time: Dictionary = ship.get_meta("patrol_time") if is_instance_valid(ship) and ship.has_meta("patrol_time") else {}
	for faction in time:
		var seconds: float = float(time[faction])
		if seconds < 1.0:
			continue
		any = true
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		var wage: int = Wages.patrol_wage(faction, ship.get_value(), seconds)
		_add_row(_work_list, Strings.t("pilot.patrol", [spec.get("name", faction), InfoWindow.duration_text(seconds)]),
			Strings.t("pilot.patrol_note", [wage]) if Standing.of(faction) >= Constants.STANDING_FRIENDLY else Strings.t("pilot.patrol_note_if_friend", [wage]))
	if not any:
		_add_note(_work_list, Strings.t("pilot.work_none"))


func _fill_vouchers() -> void:
	_add_heading(_bounties_list, Strings.t("jobs.vouchers"))
	var loc_faction: String = Havens.faction_of(_docked_location_id)
	var keys: Array = GameState.player_bounty_claims.keys()
	keys.sort()
	var any: bool = false
	for faction in keys:
		var amount: int = int(GameState.player_bounty_claims[faction])
		if amount <= 0:
			continue
		any = true
		var fname: String = str(TemplateDatabase.factions.get(faction, {}).get("name", faction))
		var row: Control = _add_row(_bounties_list, "%s  %s" % [fname, Strings.t("unit.wp", [amount])], "")
		var payout: int = Bounty.claim_payout(str(faction), _docked_location_id)
		if payout > 0:
			var btn: Button = RowButtonScene.instance()
			btn.text = Strings.t("jobs.claim" if loc_faction == str(faction) else "jobs.claim_broker", [payout])
			btn.focus_mode = FOCUS_NONE
			btn.connect("pressed", self, "_on_claim_pressed", [str(faction)])
			row.get_node("Row").add_child(btn)
	if not any:
		_add_note(_bounties_list, Strings.t("jobs.vouchers_none"))


func _fill_bounty_board() -> void:
	_add_heading(_bounties_list, Strings.t("pilot.bounty_board"))
	if not is_instance_valid(_ship_body) or not is_inside_tree():
		_add_note(_bounties_list, Strings.t("pilot.bounty_board_none"))
		return
	var wanted: Array = Bounty.live_wanted_ships(get_tree(), _ship_body)
	if wanted.empty():
		_add_note(_bounties_list, Strings.t("pilot.bounty_board_none"))
		return
	var shown: int = 0
	for entry in wanted:
		if shown >= BOUNTY_BOARD_MAX:
			break
		shown += 1
		var target = entry.ship
		var title: String = "%s  %s" % [Interactions.name_of(target), Strings.t("unit.wp", [entry.payout])]
		var parts: Array = []
		if bool(entry.detected):
			parts.append(Strings.t("unit.km", [float(entry.distance) / 1000.0]))
		else:
			parts.append(Strings.t("pilot.bounty_untracked"))
		if int(entry.war) > 0:
			parts.append("%s (%s)" % [Strings.t("pilot.bounty_war"), Strings.t("unit.wp", [entry.war])])
		for f in entry.posted:
			var fname: String = str(TemplateDatabase.factions.get(f, {}).get("name", f))
			parts.append("%s (%s)" % [fname, Strings.t("unit.wp", [entry.posted[f]])])
		_add_row(_bounties_list, title, PoolStringArray(parts).join(" · "))


func _on_patrol_toggled(station: Node) -> void:
	var msg: String = Interactions.toggle(_ship_body, station, "patrol")
	populate(_ship_body, _docked_location_id)
	emit_signal("status_changed", msg)


func _on_claim_pressed(faction: String) -> void:
	var res: Dictionary = Bounty.redeem_player_claim(_ship_body, faction, _docked_location_id)
	var fname: String = str(TemplateDatabase.factions.get(faction, {}).get("name", faction))
	var msg: String = str(res.error) if str(res.error) != "" else Strings.t("jobs.claimed", [fname, int(res.paid)])
	populate(_ship_body, _docked_location_id)
	emit_signal("status_changed", msg)


func _find_station(location_id: String):
	if not is_inside_tree():
		return null
	for station in get_tree().get_nodes_in_group("dockable_station"):
		if station.get("location_id") == location_id:
			return station
	return null


func _add_heading(container: VBoxContainer, text: String) -> void:
	if container.get_child_count() > 0:
		var gap := Control.new()
		gap.rect_min_size = Vector2(0, 10)
		container.add_child(gap)
	var heading: Label = HeadingScene.instance()
	heading.text = text.to_upper()
	container.add_child(heading)


func _add_row(container: VBoxContainer, title: String, detail: String) -> Control:
	var panel: PanelContainer = RowScene.instance()
	var rows: int = 0
	for child in container.get_children():
		rows = rows + 1 if child is PanelContainer else 0
	ModalWindow.stripe_row(panel, rows)
	container.add_child(panel)
	panel.get_node("Row/Text/Name").text = title.to_upper()
	var detail_label: Label = panel.get_node("Row/Text/Detail")
	detail_label.text = detail
	detail_label.visible = detail != ""
	return panel


func _add_note(container: VBoxContainer, text: String) -> void:
	var note: Label = NoteScene.instance()
	note.text = text
	container.add_child(note)


func _clear_list(container: VBoxContainer) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
