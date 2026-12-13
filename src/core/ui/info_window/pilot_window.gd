# PilotWindow (scenes/ui/menus/pilot_window.tscn): the HUD's PILOT button. The player, read only:
# bank, home, ship and storage, play time; standing with each faction (a bar and its word, what it
# means for you, whom the faction is at war with); the bounties posted on you; and work: whom you
# escort and the patrol time each faction owes you, paid when you dock at one of its havens.

extends "res://src/core/ui/info_window/info_window.gd"

const Fitting = preload("res://src/core/systems/fitting.gd")
const Standing = preload("res://src/core/systems/standing.gd")
const Wages = preload("res://src/core/systems/wages.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const Interactions = preload("res://src/core/systems/interactions.gd")

const BAR_SIZE = Vector2(240, 10)
const BAR_BACK = Color(1, 1, 1, 0.12)
const STANDING_SIDES = {"HOSTILE": "hostile", "FRIENDLY": "allied", "NEUTRAL": "neutral"}  # Its colour, as the HUD's sides


func fill() -> void:
	_title.text = Strings.t("pilot.title", [GameState.player_bank])
	var stored: int = 0
	for part_id in GameState.player_storage:
		stored += int(GameState.player_storage[part_id])
	_summary.text = Strings.t("pilot.summary", [
		station_name(GameState.home_location_id).to_upper(), Fitting.part_name(GameState.player_ship_template_id).to_upper(),
		stored, duration_text(GameState.play_time).to_upper()])
	_fill_standing()
	_fill_bounties()
	_fill_work()


func _fill_standing() -> void:
	add_heading(Strings.t("pilot.standing"))
	var ids: Array = TemplateDatabase.factions.keys()
	ids.sort()
	for faction in ids:
		var spec: Dictionary = TemplateDatabase.factions[faction]
		var name: String = str(spec.get("name", faction))
		var tag: String = str(spec.get("tag", ""))
		var display: String = ("[%s] %s" % [tag.to_upper(), name]) if tag != "" else name
		var war: Array = []
		for enemy in spec.get("enemies", []):
			war.append(str(TemplateDatabase.factions.get(enemy, {}).get("name", enemy)))
		var war_line: String = Strings.t("pilot.at_war", [PoolStringArray(war).join(", ")]) if not war.empty() else Strings.t("pilot.at_war_none")
		if not Standing.has_standing(faction):
			add_row(display, Strings.t("pilot.no_standing") + " " + war_line)
			continue
		var word: String = Standing.label(faction)
		var row: Control = add_row("%s  %s" % [display, Strings.t("standing." + word.to_lower())], standing_meaning(faction, word) + " " + war_line)
		row.get_node("Row/Text/Name").add_color_override("font_color", TargetKinds.side_color(STANDING_SIDES[word]))
		row.get_node("Row").add_child(_standing_bar(Standing.of(faction), TargetKinds.side_color(STANDING_SIDES[word])))


# What a standing means for the player, in a line.
static func standing_meaning(faction: String, word: String) -> String:
	var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
	match word:
		"HOSTILE":
			return Strings.t("pilot.hostile_means")
		"FRIENDLY":
			return Strings.t("pilot.friendly_means") + (" " + Strings.t("pilot.friendly_pays") if spec.get("patrol_wages", false) else "")
	return Strings.t("pilot.neutral_means") + (" " + Strings.t("pilot.neutral_pays") if spec.get("patrol_wages", false) else "")


# A bar from hated (left) to trusted (right), filled from its middle to the standing.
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
	add_heading(Strings.t("pilot.bounties"))
	var total: int = 0
	for faction in GameState.player_bounties:
		var amount: int = int(GameState.player_bounties[faction])
		if amount <= 0:
			continue
		total += amount
		add_row("%s  %s" % [TemplateDatabase.factions.get(faction, {}).get("name", faction), Strings.t("unit.wp", [amount])], "")
	if total <= 0:
		add_note(Strings.t("pilot.bounties_none"))
	else:
		add_note(Strings.t("pilot.bounties_note"))


func _fill_work() -> void:
	add_heading(Strings.t("pilot.work"))
	var ship = GlobalRefs.player_agent_body
	var any: bool = false
	var wings: Array = Interactions.wingmen(ship)
	if not wings.empty():
		any = true
		var share_pct: int = int(round(100.0 / float(wings.size() + 1)))
		for w in wings:
			add_row(Strings.t("pilot.wingman", [Interactions.name_of(w)]), Strings.t("pilot.wingman_note", [share_pct]))
	var hires: Array = Interactions.hired_escorts(ship)
	if not hires.empty():
		any = true
		var cut_pct: int = int(Constants.HIRE_ESCORT_SHARE * 100)
		for h in hires:
			add_row(Strings.t("pilot.hired_escort", [Interactions.name_of(h)]), Strings.t("pilot.hired_escort_note", [cut_pct]))
	var controller = ship.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(ship) else null
	var ward = controller.get("escort_ward") if controller != null else null
	if is_instance_valid(ward):
		any = true
		add_row(Strings.t("pilot.escorting", [Interactions.name_of(ward)]),
			Strings.t("pilot.escorting_note"))
	for partner in Interactions.partners(ship):
		if Interactions.is_active(ship, partner, "caravan"):
			any = true
			var ai = Interactions.ai_of(partner)
			var dest = ai.bound_for() if ai != null and ai.has_method("bound_for") else null
			var where: String = str(dest.get("station_name")) if is_instance_valid(dest) and dest.get("station_name") != null else ""
			add_row(Strings.t("pilot.caravan", [Interactions.name_of(partner)]),
				Strings.t("pilot.caravan_to", [where]) if where != "" else Strings.t("pilot.caravan_note"))
	for pf in GameState.player_patrol_factions:
		any = true
		var p_spec: Dictionary = TemplateDatabase.factions.get(pf, {})
		add_row(Strings.t("pilot.patrol_duty", [p_spec.get("name", pf)]), Strings.t("pilot.patrol_duty_note"))
	var time: Dictionary = ship.get_meta("patrol_time") if is_instance_valid(ship) and ship.has_meta("patrol_time") else {}
	for faction in time:
		var seconds: float = float(time[faction])
		if seconds < 1.0:
			continue
		any = true
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		var wage: int = Wages.patrol_wage(faction, ship.get_value(), seconds)
		add_row(Strings.t("pilot.patrol", [spec.get("name", faction), duration_text(seconds)]),
			Strings.t("pilot.patrol_note", [wage]) if Standing.of(faction) >= Constants.STANDING_FRIENDLY else Strings.t("pilot.patrol_note_if_friend", [wage]))
	if not any:
		add_note(Strings.t("pilot.work_none"))
