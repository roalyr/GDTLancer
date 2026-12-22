# PilotView: shared 2-column diplomacy, bounty board & active work view.
# Used both in-space (PilotWindow) and docked (FittingWindow PILOT tab).

extends HBoxContainer

signal status_changed(text)

const Standing = preload("res://src/core/systems/standing.gd")
const Wages = preload("res://src/core/systems/wages.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const Interactions = preload("res://src/core/systems/interactions.gd")
const TabLook = preload("res://src/core/ui/helpers/tab_look.gd")
const ModalWindow = preload("res://src/core/ui/helpers/modal_window.gd")
const InfoWindow = preload("res://src/core/ui/info_window/info_window.gd")
const HeadingScene = preload("res://scenes/ui/menus/fitting/fitting_heading.tscn")
const RowScene = preload("res://scenes/ui/menus/fitting/fitting_row.tscn")
const NoteScene = preload("res://scenes/ui/menus/fitting/fitting_note.tscn")
const RowButtonScene = preload("res://scenes/ui/menus/fitting/fitting_row_button.tscn")

const BAR_SIZE = Vector2(200, 10)
const BAR_BACK = Color(1, 1, 1, 0.12)
const STANDING_SIDES = {"HOSTILE": "hostile", "FRIENDLY": "allied", "NEUTRAL": "neutral"}
const BOUNTY_BOARD_MAX = 15

onready var _factions_scroll: ScrollContainer = $Factions/Scroll
onready var _factions_list: VBoxContainer = $Factions/Scroll/List
onready var _right_scroll: ScrollContainer = $Right/Scroll
onready var _right_list: VBoxContainer = $Right/Scroll/List

var _ship_body = null
var _docked: bool = false
var _docked_location_id: String = ""
var _bounty_tab: String = "vouchers"


func populate(ship_body, docked: bool = false, docked_location_id: String = "") -> void:
	_ship_body = ship_body
	_docked = docked
	_docked_location_id = docked_location_id
	_clear_list(_factions_list)
	_clear_list(_right_list)
	_fill_standing()
	_fill_bounties()
	if not _docked:
		_fill_work()
		_fill_bounty_tabs_section()


func reset_scroll() -> void:
	if is_instance_valid(_factions_scroll):
		_factions_scroll.scroll_vertical = 0
	if is_instance_valid(_right_scroll):
		_right_scroll.scroll_vertical = 0


func _fill_standing() -> void:
	_add_heading(_factions_list, Strings.t("pilot.standing"))
	var ids: Array = TemplateDatabase.factions.keys()
	ids.sort()
	for faction in ids:
		var spec: Dictionary = TemplateDatabase.factions[faction]
		var fname: String = str(spec.get("name", faction))
		var tag: String = str(spec.get("tag", ""))
		var display: String = ("[%s] %s" % [tag.to_upper(), fname]) if tag != "" else fname
		var war: Array = []
		for enemy in spec.get("enemies", []):
			war.append(str(TemplateDatabase.factions.get(enemy, {}).get("name", enemy)))
		var war_line: String = Strings.t("pilot.at_war", [PoolStringArray(war).join(", ")]) if not war.empty() else Strings.t("pilot.at_war_none")
		var rivals: Array = []
		for rival in spec.get("rivals", []):
			rivals.append(str(TemplateDatabase.factions.get(rival, {}).get("name", rival)))
		var rival_line: String = (" " + Strings.t("pilot.closed_docks", [PoolStringArray(rivals).join(", ")])) if not rivals.empty() else ""
		if not Standing.has_standing(faction):
			_add_row(_factions_list, display, Strings.t("pilot.no_standing") + " " + war_line + rival_line)
			continue
		var word: String = Standing.label(faction)
		var row: Control = _add_row(_factions_list, "%s  %s" % [display, Strings.t("standing." + word.to_lower())], standing_meaning(faction, word) + " " + war_line + rival_line)
		var side_color: Color = TargetKinds.side_color(STANDING_SIDES[word])
		row.get_node("Row/Text/Name").add_color_override("font_color", side_color)
		row.get_node("Row").add_child(_standing_bar(Standing.of(faction), side_color))


static func standing_meaning(faction: String, word: String) -> String:
	var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
	match word:
		"HOSTILE":
			return Strings.t("pilot.hostile_means")
		"FRIENDLY":
			return Strings.t("pilot.friendly_means") + (" " + Strings.t("pilot.friendly_pays") if spec.get("patrol_wages", false) else "")
	return Strings.t("pilot.neutral_means") + (" " + Strings.t("pilot.neutral_pays") if spec.get("patrol_wages", false) else "")


func _standing_bar(value: float, color: Color) -> Control:
	var holder := CenterContainer.new()
	var bar := ColorRect.new()
	bar.rect_min_size = BAR_SIZE
	bar.color = BAR_BACK
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	holder.add_child(bar)
	var fill := ColorRect.new()
	fill.name = "Fill"
	fill.color = color
	fill.mouse_filter = MOUSE_FILTER_IGNORE
	var share: float = 0.5 + 0.5 * clamp(value, -1.0, 1.0)
	fill.anchor_left = min(0.5, share)
	fill.anchor_right = max(0.5, share)
	fill.anchor_bottom = 1.0
	bar.add_child(fill)
	var middle := ColorRect.new()
	middle.color = Color(1, 1, 1, 0.5)
	middle.mouse_filter = MOUSE_FILTER_IGNORE
	middle.anchor_left = 0.5
	middle.anchor_right = 0.5
	middle.anchor_bottom = 1.0
	middle.margin_left = -1.0
	middle.margin_right = 1.0
	bar.add_child(middle)
	return holder


func _fill_bounties() -> void:
	_add_heading(_right_list, Strings.t("pilot.bounties"))
	var total: int = 0
	var loc_faction: String = Havens.faction_of(_docked_location_id) if _docked and _docked_location_id != "" else ""
	for faction in GameState.player_bounties:
		var amount: int = int(GameState.player_bounties[faction])
		if amount <= 0:
			continue
		total += amount
		var fname: String = str(TemplateDatabase.factions.get(faction, {}).get("name", faction))
		var row: Control = _add_row(_right_list, "%s  %s" % [fname, Strings.t("unit.wp", [amount])], "")
		if _docked and _docked_location_id != "":
			var cost: int = Bounty.payoff_cost(str(faction), _docked_location_id)
			if cost > 0:
				var btn: Button = RowButtonScene.instance()
				btn.text = Strings.t("pilot.bounty_payoff" if loc_faction == str(faction) else "pilot.bounty_broker", [cost])
				btn.focus_mode = FOCUS_NONE
				btn.connect("pressed", self, "_on_payoff_pressed", [str(faction), cost])
				row.get_node("Row").add_child(btn)
	if total <= 0:
		_add_note(_right_list, Strings.t("pilot.bounties_none"))
	else:
		_add_note(_right_list, Strings.t("pilot.bounties_note"))


func _fill_bounty_tabs_section() -> void:
	_add_heading(_right_list, Strings.t("pilot.bounty_board"))
	var tabs := HBoxContainer.new()
	tabs.add_constant_override("separation", 6)
	for pair in [
		["vouchers", "bounty.tab.vouchers"],
		["posted", "bounty.tab.posted"],
		["war", "bounty.tab.war"],
	]:
		var btn := Button.new()
		btn.theme_type_variation = "TabButton"
		btn.focus_mode = FOCUS_NONE
		btn.size_flags_horizontal = SIZE_EXPAND_FILL
		TabLook.show(btn, Strings.t(pair[1]), _bounty_tab == pair[0])
		btn.connect("pressed", self, "_on_bounty_tab_pressed", [pair[0]])
		tabs.add_child(btn)
	_right_list.add_child(tabs)
	match _bounty_tab:
		"posted":
			_fill_bounty_board("posted")
		"war":
			_fill_bounty_board("war")
		_:
			_fill_vouchers()


func _on_bounty_tab_pressed(tab: String) -> void:
	if _bounty_tab == tab:
		return
	_bounty_tab = tab
	populate(_ship_body, _docked, _docked_location_id)


func _fill_vouchers() -> void:
	var keys: Array = GameState.player_bounty_claims.keys()
	keys.sort()
	var any: bool = false
	for faction in keys:
		var amount: int = int(GameState.player_bounty_claims[faction])
		if amount <= 0:
			continue
		any = true
		var fname: String = str(TemplateDatabase.factions.get(faction, {}).get("name", faction))
		_add_row(_right_list, "%s  %s" % [fname, Strings.t("unit.wp", [amount])], "")
	if not any:
		_add_note(_right_list, Strings.t("jobs.vouchers_none"))
	else:
		_add_note(_right_list, Strings.t("jobs.vouchers_note"))


func _fill_bounty_board(kind: String) -> void:
	var empty_key: String = "bounty.posted_none" if kind == "posted" else "bounty.war_none"
	if not is_instance_valid(_ship_body) or not is_inside_tree():
		_add_note(_right_list, Strings.t(empty_key))
		return
	var wanted: Array = Bounty.live_wanted_ships(get_tree(), _ship_body, kind)
	if wanted.empty():
		_add_note(_right_list, Strings.t(empty_key))
		return
	var shown: int = 0
	for entry in wanted:
		if shown >= BOUNTY_BOARD_MAX:
			break
		shown += 1
		var target = entry.ship
		var title: String = "%s  %s" % [Interactions.name_of(target), Strings.t("unit.wp", [entry.payout])]
		var parts: Array = []
		var seen_text: String = Bounty.format_sighting_text(entry)
		if seen_text != "":
			parts.append(seen_text)
		if kind == "posted":
			for f in entry.posted:
				var fname: String = str(TemplateDatabase.factions.get(f, {}).get("name", f))
				parts.append("%s (%s)" % [fname, Strings.t("unit.wp", [entry.posted[f]])])
		elif kind == "war":
			var wf_names: Array = []
			for wf in entry.get("war_factions", []):
				wf_names.append(str(TemplateDatabase.factions.get(wf, {}).get("name", wf)))
			if not wf_names.empty():
				parts.append("%s (%s)" % [Strings.t("pilot.bounty_war"), PoolStringArray(wf_names).join(", ")])
		_add_row(_right_list, title, PoolStringArray(parts).join(" · "))


func _fill_work() -> void:
	_add_heading(_right_list, Strings.t("pilot.work"))
	var ship = _ship_body
	var any: bool = false
	var wings: Array = Interactions.wingmen(ship)
	if not wings.empty():
		any = true
		var share_pct: int = int(round(100.0 / float(wings.size() + 1)))
		for w in wings:
			_add_row(_right_list, Strings.t("pilot.wingman", [Interactions.name_of(w)]), Strings.t("pilot.wingman_note", [share_pct]))
	var controller = ship.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(ship) else null
	var ward = controller.get("escort_ward") if controller != null else null
	if is_instance_valid(ward):
		any = true
		_add_row(_right_list, Strings.t("pilot.escorting", [Interactions.name_of(ward)]), Strings.t("pilot.escorting_note"))
	for pf in GameState.player_patrol_factions:
		any = true
		var p_spec: Dictionary = TemplateDatabase.factions.get(pf, {})
		_add_row(_right_list, Strings.t("pilot.patrol_duty", [p_spec.get("name", pf)]), Strings.t("pilot.patrol_duty_note"))
	var time: Dictionary = ship.get_meta("patrol_time") if is_instance_valid(ship) and ship.has_meta("patrol_time") else {}
	for faction in time:
		var seconds: float = float(time[faction])
		if seconds < 1.0:
			continue
		any = true
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		var wage: int = Wages.patrol_wage(faction, ship.get_value(), seconds)
		_add_row(_right_list, Strings.t("pilot.patrol", [spec.get("name", faction), InfoWindow.duration_text(seconds)]),
			Strings.t("pilot.patrol_note", [wage]) if Standing.of(faction) >= Constants.STANDING_FRIENDLY else Strings.t("pilot.patrol_note_if_friend", [wage]))
	if not any:
		_add_note(_right_list, Strings.t("pilot.work_none"))


func _on_payoff_pressed(faction: String, cost: int) -> void:
	var err: String = Bounty.pay_off_player_bounty(faction, _docked_location_id)
	var fname: String = str(TemplateDatabase.factions.get(faction, {}).get("name", faction))
	var msg: String = err if err != "" else Strings.t("pilot.bounty_paid_off", [fname, cost])
	populate(_ship_body, _docked, _docked_location_id)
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
