# InteractionWindow (scenes/ui/menus/interaction_window.tscn): single-view ship interaction and
# pilot info window, opened by the HUD's INTERACT button. The main area lists what is public of the
# ship's pilot (PilotLevel.public_record: call sign, side, level, ship, bounties...); the right
# sidebar holds one button per interaction that applies to that ship now or is going with it, tapped
# to start it (ON) or end it (OFF), with a note under each or why nothing is offered.
# Open, it pauses the game, as the options window does; closing puts the pause back as it was.

extends Control

const Interactions = preload("res://src/core/systems/interactions.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")

var target = null  # The ship asked
var _was_paused: bool = false

onready var _title: Label = $Center/Panel/Overflow/Layout/Header/Title
onready var _side: Label = $Center/Panel/Overflow/Layout/Side
onready var _options: VBoxContainer = $Center/Panel/Overflow/Layout/Body/OptionsColumn/Scroll/Options
onready var _card_pattern: PanelContainer = $Center/Panel/Overflow/Layout/Body/OptionsColumn/Scroll/Options/OptionCard
onready var _empty_note_pattern: Label = $Center/Panel/Overflow/Layout/Body/OptionsColumn/Scroll/Options/EmptyNote
onready var _pilot: GridContainer = $Center/Panel/Overflow/Layout/Body/PilotColumn/Scroll/Pilot
onready var _key_pattern: Label = $Center/Panel/Overflow/Layout/Body/PilotColumn/Scroll/Pilot/Key
onready var _value_pattern: Label = $Center/Panel/Overflow/Layout/Body/PilotColumn/Scroll/Pilot/Value
onready var _note: Label = $Center/Panel/Overflow/Layout/Note


func _ready() -> void:
	pause_mode = PAUSE_MODE_PROCESS
	$Center/Panel/Overflow/Layout/Header/ButtonClose.connect("pressed", self, "close")


func open(ship) -> void:
	target = ship
	if not visible:
		_was_paused = get_tree().paused
		get_tree().paused = true
		visible = true
	refresh()


func close() -> void:
	if not visible:
		return
	visible = false
	target = null
	get_tree().paused = _was_paused


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_tree().set_input_as_handled()


func refresh() -> void:
	for child in _options.get_children():
		if child != _card_pattern and child != _empty_note_pattern:
			_options.remove_child(child)
			child.queue_free()
	for child in _pilot.get_children():
		if child != _key_pattern and child != _value_pattern:
			_pilot.remove_child(child)
			child.queue_free()
	var player = GlobalRefs.player_agent_body
	_note.text = Strings.t("interact.note.ask")
	if not Interactions.is_askable(target):
		_title.text = Strings.t("hud.button.interact")
		_side.text = Strings.t("interact.no_ship")
		return
	_title.text = Interactions.name_of(target).to_upper()
	var side: String = TargetKinds.side_of(target, player)
	if Interactions.is_station(target):
		_side.text = Strings.word(side).to_upper()
		_side.add_color_override("font_color", TargetKinds.side_color(side))
		_fill_station(target)
	else:
		var activity: String = ""
		var ai = Interactions.ai_of(target)
		if ai != null and ai.has_method("get_activity_label"):
			activity = Strings.word(ai.get_activity_label())
		_side.text = Strings.word(side).to_upper() + ((" · " + activity) if activity != "" else "")
		_side.add_color_override("font_color", TargetKinds.side_color(side))
		_fill_pilot(player)
	var options: Array = Interactions.options(player, target)
	for option in options:
		var card: PanelContainer = _card_pattern.duplicate()
		card.name = "Card_%s" % option.kind
		var button: Button = card.get_node("Box/Option")
		button.name = "Option_%s" % option.kind
		button.text = "%s: %s" % [option.label, Strings.t("hud.on") if option.active else Strings.t("hud.off")]
		button.modulate = Constants.UI_SWITCH_ON_MODULATE if option.active else Constants.UI_SWITCH_OFF_MODULATE
		button.connect("pressed", self, "_on_option_pressed", [option.kind])
		var note: Label = card.get_node("Box/OptionNote")
		note.name = "Note_%s" % option.kind
		note.text = str(option.note).to_upper()
		card.visible = true
		_options.add_child(card)
	if options.empty():
		var note: Label = _empty_note_pattern.duplicate()
		note.name = "Note_none"
		note.text = Strings.t("interact.nothing", [_why_nothing(player)]).to_upper()
		note.visible = true
		_options.add_child(note)


func _fill_station(station) -> void:
	var faction: String = str(station.get("faction")) if station.get("faction") != null else ""
	var fname: String = TemplateDatabase.factions.get(faction, {}).get("name", faction)
	var pays: bool = TemplateDatabase.factions.get(faction, {}).get("patrol_wages", false)
	var rows := [
		["STATION", str(station.get("station_name")) if station.get("station_name") != null else str(station.name)],
		["FACTION", fname if fname != "" else "NO ONE"],
		["PATROL WAGES", "YES" if pays else "NO"],
	]
	for row in rows:
		var key: Label = _key_pattern.duplicate()
		key.name = "Key_%s" % str(row[0]).replace(" ", "_")
		key.text = Strings.word(str(row[0]))
		key.visible = true
		_pilot.add_child(key)
		var value: Label = _value_pattern.duplicate()
		value.name = "Value_%s" % str(row[0]).replace(" ", "_")
		value.text = Strings.word(str(row[1]))
		value.visible = true
		_pilot.add_child(value)


# The PILOT tab: one row per public fact, its name dim on the left.
func _fill_pilot(player) -> void:
	for row in PilotLevel.public_record(player, target):
		var key: Label = _key_pattern.duplicate()
		key.name = "Key_%s" % str(row[0]).replace(" ", "_")
		key.text = Strings.word(str(row[0]))  # The rows' captions and fixed words are English (their nodes' names)
		key.visible = true
		_pilot.add_child(key)
		var value: Label = _value_pattern.duplicate()
		value.name = "Value_%s" % str(row[0]).replace(" ", "_")
		value.text = Strings.word(str(row[1]))
		value.visible = true
		_pilot.add_child(value)


# The reasons the interactions give for not applying (hostile, not allied...), each once.
func _why_nothing(player) -> String:
	var reasons: Array = []
	var kinds: Array = Interactions.STATION_KINDS if Interactions.is_station(target) else Interactions.KINDS
	for kind in kinds:
		var why: String = Interactions.why_not(player, target, kind)
		if why != "" and not why in reasons:
			reasons.append(why)
	return PoolStringArray(reasons).join("; ")


func _on_option_pressed(kind: String) -> void:
	var was: bool = Interactions.is_active(GlobalRefs.player_agent_body, target, kind)
	var line: String = Interactions.toggle(GlobalRefs.player_agent_body, target, kind)
	if Interactions.is_active(GlobalRefs.player_agent_body, target, kind) == was and line != "":
		EventBus.emit_signal("attack_action_feedback", false, line)  # Refused: why (the button shows the rest)
	elif line != "":
		EventBus.emit_signal("announcement", line, "info")
	refresh()
