# PlayerControllerShip: player input for flight, commands, targeting, docking, jumping and firing.

extends Node

# --- References ---
const ScreenSpace = preload("res://src/core/ui/screen_space.gd")
const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")
const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
var agent_script: Node = null
var agent_body: RigidBody = null
var movement_system: Node = null
var _main_camera: Camera = null
var _speed_slider: Slider = null
var _tool_controller: Node = null

# --- Thrust Throttle Control (0.0 to 1.0) ---
var current_thrust_throttle: float = 1.0

# --- State ---
var _current_input_state: InputState = null
var _states = {}
var _selected_target = null setget _set_selected_target
var _can_dock_at: String = ""
var _pending_jump_target: String = ""
var _queued_jump_target_id: String = ""
var _queued_jump_direction: Vector3 = Vector3.ZERO
var _queued_jump_selection_token: String = ""
var _nearest_dock_node: Spatial = null   # Nearest station or jump point in prompt range
var _nearest_dock_type: String = ""      # "station" or "jump"
var escort_ward = null  # The worker it escorts (INTERACT on one: Wages), if any
var _escort_out_of_pay_range_warned: bool = false

const HomePort = preload("res://src/core/systems/home_port.gd")
const Standing = preload("res://src/core/systems/standing.gd")
const Wages = preload("res://src/core/systems/wages.gd")
const Interactions = preload("res://src/core/systems/interactions.gd")

# --- Preload States ---
const StateBase = preload("res://src/modules/piloting/player_input_states/state_base.gd")
const StateDefault = preload("res://src/modules/piloting/player_input_states/state_default.gd")
const StateFreeFlight = preload(
	"res://src/modules/piloting/player_input_states/state_free_flight.gd"
)


func _ready():
	agent_body = get_parent()
	if not (agent_body is RigidBody and agent_body.has_method("command_stop")):
		printerr("PlayerController Error: Parent is not a valid agent.")
		set_process(false)
		return

	agent_script = agent_body
	movement_system = agent_body.get_node_or_null("MovementSystem")
	if not is_instance_valid(movement_system):
		printerr("PlayerController Error: MovementSystem not found on agent.")
		set_process(false)
		return

	_tool_controller = agent_body.get_node_or_null("ToolController")
	if is_instance_valid(_tool_controller) and not _tool_controller.is_connected("tool_deactivated", self, "_on_tool_deactivated"):
		_tool_controller.connect("tool_deactivated", self, "_on_tool_deactivated")
		_tool_controller.connect("projectile_fired", self, "_on_projectile_fired")
		_tool_controller.connect("hold_full", self, "_on_hold_full")

	_states = {
		"default": _register_input_state("StateDefault", StateDefault.new()),
		"free_flight": _register_input_state("StateFreeFlight", StateFreeFlight.new()),
	}

	EventBus.connect("player_docked", self, "_on_player_docked")
	EventBus.connect("player_undocked", self, "_on_player_undocked")
	EventBus.connect("player_dock_pressed", self, "_on_dock_button_pressed")
	EventBus.connect("player_interact_pressed", self, "_on_interact_button_pressed")
	EventBus.connect("player_interaction_ended", self, "_on_interaction_ended")
	EventBus.connect("player_tool_pressed", self, "_on_tool_button_pressed")
	EventBus.connect("player_lance_pressed", self, "_on_lance_button_pressed")
	EventBus.connect("player_safety_pressed", self, "_on_safety_button_pressed")
	EventBus.connect("player_afterburner_pressed", self, "_on_afterburner_button_pressed")

	call_deferred("_deferred_ready_setup")
	_change_state("default")


func _register_input_state(node_name: String, state: InputState) -> InputState:
	if state == null:
		return null
	state.name = node_name
	if state.get_parent() != self:
		add_child(state)
	return state


func _deferred_ready_setup():
	if not is_instance_valid(GlobalRefs.main_hud):
		yield(get_tree().create_timer(0.1), "timeout")
	_speed_slider = GlobalRefs.main_hud.get_node_or_null(
		"ScreenControls/CenterRightZone/SliderControlRight"
	)

	current_thrust_throttle = 1.0
	_update_throttle_and_slider_visuals()

	_connect_eventbus_signals()
	call_deferred("_get_camera_reference")


func _get_camera_reference():
	yield(get_tree(), "idle_frame")
	_main_camera = GlobalRefs.main_camera if is_instance_valid(GlobalRefs.main_camera) else null
	if not is_instance_valid(_main_camera):
		# Camera may not be ready yet, retry a few times
		for _i in range(10):
			yield(get_tree().create_timer(0.1), "timeout")
			_main_camera = GlobalRefs.main_camera if is_instance_valid(GlobalRefs.main_camera) else null
			if is_instance_valid(_main_camera):
				return
		printerr("PlayerController Error: Could not find valid Main Camera after retries.")


func _change_state(new_state_name: String):
	if _current_input_state != null:
		_current_input_state.exit()

	if _states.has(new_state_name):
		_current_input_state = _states[new_state_name]
		if _current_input_state != null:
			_current_input_state.enter(self)
	else:
		printerr("PlayerController Error: Attempted to change to unknown state: ", new_state_name)


func _physics_process(delta: float):
	if _is_jump_transition_active():
		_clear_queued_jump(false)
		return
	if _current_input_state != null:
		_current_input_state.physics_update(delta)
	# A selected target (ship, celestial, station) that slips out of sensor range or is freed is lost.
	if _selected_target != null and not _is_selected_target_valid():
		_set_selected_target(null)
	elif is_instance_valid(_selected_target) and agent_body.has_method("detects") and not agent_body.detects(_selected_target):
		_set_selected_target(null)
	if escort_ward != null:
		if not is_instance_valid(escort_ward) or escort_ward.get("is_wreck") or escort_ward.get("is_docked"):
			var ward_name: String = Interactions.name_of(escort_ward) if is_instance_valid(escort_ward) else ""
			var reason_key: String = "msg.escort_ward_docked" if is_instance_valid(escort_ward) and escort_ward.get("is_docked") else "msg.escort_ward_lost"
			set_escort_ward(null)
			if ward_name != "":
				EventBus.emit_signal("announcement", Strings.t(reason_key, [ward_name]), "warning")
		elif escort_ward.has_method("is_enemy_of") and escort_ward.is_enemy_of(agent_body):
			var ward_name: String = Interactions.name_of(escort_ward)
			set_escort_ward(null)
			EventBus.emit_signal("announcement", Strings.t("msg.escort_ward_hostile", [ward_name]), "warning")
		else:
			var ward_dist: float = escort_ward.global_transform.origin.distance_to(agent_body.global_transform.origin)
			if ward_dist > Constants.ESCORT_PICK_RANGE * 2.0:
				var ward_name: String = Interactions.name_of(escort_ward)
				set_escort_ward(null)
				EventBus.emit_signal("announcement", Strings.t("msg.escort_ward_far", [ward_name]), "warning")
			elif ward_dist > Constants.ESCORT_PAY_RANGE and not _escort_out_of_pay_range_warned:
				_escort_out_of_pay_range_warned = true
				EventBus.emit_signal("announcement", Strings.t("msg.escort_out_of_range", [Interactions.name_of(escort_ward), Constants.ESCORT_PAY_RANGE / 1000.0]), "warning")
			elif ward_dist <= Constants.ESCORT_PAY_RANGE:
				_escort_out_of_pay_range_warned = false
	_poll_docking_proximity()
	_process_queued_jump()
	_guard_lance()
	_sync_charge_command()


func _unhandled_input(event: InputEvent):
	if _is_jump_transition_active() or GameState.player_docked_at != "":
		return
	# Space toggles the laser when a ship is selected; otherwise it docks or jumps.
	# Key-only so it does not interfere with LMB targeting/drag.
	if event is InputEventKey and event.is_action_pressed("fire_weapon") and _is_tool_target(_selected_target):
		toggle_tool_for_selected()
		get_viewport().set_input_as_handled()
		return

	# Global inputs that work in any state
	if event.is_action_pressed("ui_accept"):
		_handle_interact_input()
		get_viewport().set_input_as_handled()
		return

	if Input.is_action_just_pressed("toggle_free_flight"):
		var new_state = "default" if _current_input_state is StateFreeFlight else "free_flight"
		_change_state(new_state)
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("command_speed_up"):
		var change = Constants.PLAYER_KEY_THROTTLE_STEP * event.get_action_strength("command_speed_up")
		current_thrust_throttle = clamp(current_thrust_throttle + change, 0.0, 1.0)
		_update_throttle_and_slider_visuals()
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("command_speed_down"):
		var change = (
			Constants.PLAYER_KEY_THROTTLE_STEP
			* event.get_action_strength("command_speed_down")
		)
		current_thrust_throttle = clamp(current_thrust_throttle - change, 0.0, 1.0)
		_update_throttle_and_slider_visuals()
		get_viewport().set_input_as_handled()
		return

	if Input.is_action_just_pressed("command_stop"):
		_issue_stop_command()
		get_viewport().set_input_as_handled()
		return

	if Input.is_action_just_pressed("command_approach"):
		_issue_approach_command()
		get_viewport().set_input_as_handled()
		return

	if Input.is_action_just_pressed("command_flee"):
		_issue_flee_command()
		get_viewport().set_input_as_handled()
		return

	if Input.is_action_just_pressed("command_orbit"):
		_issue_orbit_command()
		get_viewport().set_input_as_handled()
		return

	# Delegate other inputs to the current state
	if _current_input_state != null:
		_current_input_state.handle_input(event)


# Switches the tool that suits the selected target on (laser for a live ship, harpoon for a
# wreck), or off if it is already on that target.
func toggle_tool_for_selected() -> void:
	var target = _get_current_target()
	var index: int = _tool_controller.find_tool_for(target) if is_instance_valid(_tool_controller) else -1
	if index < 0:
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.tool.no_tool_for_target"))
		return
	if _tool_controller.is_active(index) and _tool_controller.get_target(index) == target:
		_tool_controller.deactivate(index)
		return
	if is_safe_from(target, _tool_controller.get_tool(index)):
		EventBus.emit_signal("attack_action_feedback", false, Strings.t(SAFETY_MESSAGE))
		return
	var result: Dictionary = _tool_controller.activate(index, target)
	if not result.get("success", false):
		EventBus.emit_signal("attack_action_feedback", false, _describe_tool_failure(result.get("reason", "")))


# HUD interact button: the interaction window on the selected ship (Interactions, InteractionWindow:
# what it may be asked, each a toggle). Tools have their own buttons.
func _on_interact_button_pressed() -> void:
	if _is_jump_transition_active() or GameState.player_docked_at != "":
		return
	var target = _selected_target
	if not Interactions.is_askable(target):
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.select_ship_to_interact"))
		return
	if is_instance_valid(GlobalRefs.main_hud) and GlobalRefs.main_hud.has_method("open_interactions"):
		GlobalRefs.main_hud.open_interactions(target)


# An NPC let go of an interaction by itself: the player hears why.
func _on_interaction_ended(ship, kind: String) -> void:
	if not is_instance_valid(ship):
		return
	var key: String = "msg.interaction_ended." + kind
	EventBus.emit_signal("announcement", Strings.t(key if Strings.has(key) else "msg.interaction_ended.other", [Interactions.name_of(ship)]), "warning")
	EventBus.emit_signal("player_interactions_changed")


# The ship the player is shooting at (a weapon on it), if any: its wing joins that fight.
func get_focus():
	if not is_instance_valid(_tool_controller):
		return null
	for index in range(_tool_controller.get_tool_count()):
		var tool_template = _tool_controller.get_tool(index)
		if tool_template != null and tool_template.tool_type in _tool_controller.WEAPON_TYPES and _tool_controller.is_active(index):
			var target = _tool_controller.get_target(index)
			if is_instance_valid(target) and target.has_method("apply_damage") and not target.get("is_wreck"):
				return target
	return null


func set_escort_ward(ward) -> void:
	if is_instance_valid(escort_ward):
		var old_ai = escort_ward.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if old_ai != null and old_ai.has_method("remove_escort"):
			old_ai.remove_escort(agent_body)
	escort_ward = ward if is_instance_valid(ward) else null
	_escort_out_of_pay_range_warned = false
	if escort_ward != null:
		var new_ai = escort_ward.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if new_ai != null and new_ai.has_method("add_escort"):
			new_ai.add_escort(agent_body)
	EventBus.emit_signal("player_escort_changed", escort_ward)
	EventBus.emit_signal("player_interactions_changed")


# A HUD tool button: that tool off if it is on, otherwise on against the selected target.
# Arms the kinetic lance (its tip strikes what it meets fast enough) or makes it safe.
func _on_lance_button_pressed() -> void:
	var lance = agent_body.get_lance() if is_instance_valid(agent_body) and agent_body.has_method("get_lance") else null
	if lance == null:
		return
	if GameState.player_docked_at != "":
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.undock_first"))
		return
	if not lance.armed:
		var why: String = lance_block_reason(_selected_target)
		if why != "":
			EventBus.emit_signal("attack_action_feedback", false, why)
			return
	agent_body.set_lances_armed(not lance.armed)  # All launchers together
	if lance.armed and worked_out(_selected_target):
		EventBus.emit_signal("attack_action_feedback", false, worked_out_notice(_selected_target))


# Why the lance may not be armed at `target` (the selected one), "" if it may be: never at what it
# cannot strike (a moon, a station, a beacon: as the laser and harpoon refuse them), safety or not;
# with the safety on, only at a rock or a hostile ship, never with an allied or neutral ship, a
# wreck or nothing selected (the lance strikes hard whatever its charge meets).
func lance_block_reason(target) -> String:
	if is_instance_valid(target) and target is Spatial and not lance_can_strike(target):
		return Strings.t("msg.lance.only_ships_rocks")
	if not GameState.weapons_safe:
		return ""
	if not (is_instance_valid(target) and target is Spatial):
		return Strings.t("msg.lance.safety_select")
	if target.is_in_group("mineable"):
		return ""
	if target is RigidBody and target.has_method("is_enemy_of") and target.get("is_wreck") == false and is_instance_valid(agent_body) and target.is_enemy_of(agent_body):
		return ""
	return Strings.t("msg.lance.safety_only_at")


# What a lance can meet: a rock, or a ship or wreck (not a loose lance: harpooned, not struck).
static func lance_can_strike(target) -> bool:
	if target.is_in_group("mineable"):
		return true
	return target is RigidBody and target.has_method("apply_damage") and not target.is_in_group("loose_lance")


# Whether the player's armed lance may be thrown at `target` now (LanceController asks before each
# throw): not while the safety keeps it from it.
func lance_may_strike(target) -> bool:
	return lance_block_reason(target) == ""


# The safety on and the selected target (or the charge's) one the lance may not be armed at: made
# safe at once, before a throw (a target switched to an ally or a neutral, a standing change).
func _guard_lance() -> void:
	var lance = agent_body.get_lance() if is_instance_valid(agent_body) and agent_body.has_method("get_lance") else null
	if lance == null or not lance.armed:
		return
	var nav = agent_body.get_node_or_null("NavigationSystem")
	var charged = nav._current_command.get("target_node", null) if is_instance_valid(nav) else null
	for target in [_selected_target, charged]:
		if is_instance_valid(target) and lance_block_reason(target) != "":
			agent_body.set_lances_armed(false)
			EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.lance.made_safe"))
			return


# The SAFETY button: the weapons safety on or off (GameState.weapons_safe).
func _on_safety_button_pressed() -> void:
	GameState.weapons_safe = not GameState.weapons_safe
	EventBus.emit_signal("attack_action_feedback", true, Strings.t("msg.safety.on") if GameState.weapons_safe else Strings.t("msg.safety.off"))


const SAFETY_MESSAGE = "msg.safety.not_hostile"  # A Strings key


# Whether the weapons safety keeps `target` from the player's weapons (tool_template: a tool's;
# null: the lance): the safety on, and a live ship that is not hostile to the player (allied or
# neutral). A harpoon is not a weapon; wrecks, rocks and loose lances are fair game.
func is_safe_from(target, tool_template = null) -> bool:
	if not GameState.weapons_safe or not (is_instance_valid(target) and target is Node):
		return false
	if tool_template != null and tool_template.get("tool_type") == "harpoon":
		return false
	if target.get("is_wreck") or not target.has_method("is_enemy_of") or not target.has_method("apply_damage"):
		return false
	if is_instance_valid(agent_body) and target == agent_body:
		return false
	return not target.is_enemy_of(agent_body)


# The AFTERBURN button: lights the afterburner or puts it out.
func _on_afterburner_button_pressed() -> void:
	if not is_instance_valid(agent_body) or not agent_body.has_method("has_afterburner") or not agent_body.has_afterburner():
		return
	if GameState.player_docked_at != "":
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.undock_first"))
		return
	if not agent_body.set_afterburner(not agent_body.afterburner_lit) and agent_body.power <= 0.0:
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.afterburner.no_power"))


func _on_tool_button_pressed(index: int) -> void:
	if _is_jump_transition_active() or not is_instance_valid(_tool_controller):
		return
	if GameState.player_docked_at != "":
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.undock_first"))
		return
	var tool_template = _tool_controller.get_tool(index)
	if tool_template == null:
		return
	if _tool_controller.is_active(index):
		_tool_controller.deactivate(index)
		return
	if tool_template.tool_type in _tool_controller.SELF_TOOLS:
		var self_res: Dictionary = _tool_controller.activate(index, agent_body)
		if not self_res.get("success", false):
			EventBus.emit_signal("attack_action_feedback", false, _describe_tool_failure(self_res.get("reason", "")))
		return
	var target = _get_current_target()
	if is_safe_from(target, tool_template):
		EventBus.emit_signal("attack_action_feedback", false, Strings.t(SAFETY_MESSAGE))
		return
	if not _tool_controller.can_target(tool_template, target):
		EventBus.emit_signal("attack_action_feedback", false, _cannot_target_message(tool_template, target))
		return
	if _tool_controller.has_magazine(index) and _tool_controller.get_ammo(index) <= 0:
		EventBus.emit_signal("attack_action_feedback", false, _empty_message(tool_template))
		return
	var result: Dictionary = _tool_controller.activate(index, target)
	if not result.get("success", false):
		EventBus.emit_signal("attack_action_feedback", false, _describe_tool_failure(result.get("reason", "")))


# The player's missiles go one per press (their stock is limited): a launch switches the rack off.
func _on_projectile_fired(index: int, _projectile) -> void:
	var tool_template = _tool_controller.get_tool(index)
	if tool_template != null and tool_template.tool_type == "missile":
		_tool_controller.deactivate(index, "fired")


# A tool that stops by itself says why: a magazine ran dry; a harpoon let go of its wreck (pressing
# it again, or a target lost, says nothing: the player saw that).
const HARPOON_RELEASES = {
	"stripped": [true, "msg.harpoon.nothing_left"],  # Strings keys
	"snapped": [false, "msg.harpoon.snapped"],
	"missed": [false, "msg.harpoon.missed"],
	"no_power": [false, "msg.harpoon.no_power"],
}


func _on_tool_deactivated(index: int, reason: String) -> void:
	var tool_template = _tool_controller.get_tool(index) if is_instance_valid(_tool_controller) else null
	if tool_template == null:
		return
	if reason == "empty":
		EventBus.emit_signal("attack_action_feedback", false, _empty_message(tool_template))
	elif tool_template.tool_type == "harpoon" and reason == "stripped":
		EventBus.emit_signal("attack_action_feedback", true, stripped_message(_tool_controller.get_stripped(index)))
	elif tool_template.tool_type == "harpoon" and HARPOON_RELEASES.has(reason):
		EventBus.emit_signal("attack_action_feedback", HARPOON_RELEASES[reason][0], Strings.t(HARPOON_RELEASES[reason][1]))


# What a harpoon that let go of a stripped wreck or chunk says: what this tow brought into the hold.
static func stripped_message(units: int) -> String:
	if units <= 0:
		return Strings.t("msg.harpoon.nothing_left")
	return Strings.t("msg.harpoon.stripped_one" if units == 1 else "msg.harpoon.stripped", [units])


func _on_hold_full(_index: int) -> void:
	EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.harpoon.hold_full"))


# Why `tool_template` cannot take `target`: off the sensors, an ore chunk still crusted or hot, or
# the wrong kind of target.
func _cannot_target_message(tool_template, target) -> String:
	if is_instance_valid(target) and agent_body.has_method("detects") and not agent_body.detects(target):
		return Strings.t("msg.tool.off_sensors", [Strings.name_of(tool_template.tool_name)])
	if tool_template.tool_type == "harpoon" and is_instance_valid(target) and target.has_method("has_crust"):
		if target.has_crust():
			return Strings.t("msg.tool.crust", [Strings.name_of(tool_template.tool_name)])
		if target.is_hot():
			return Strings.t("msg.tool.hot", [Strings.name_of(tool_template.tool_name)])
	var needs: String = {"harpoon": "msg.tool.needs_harpoon", "laser": "msg.tool.needs_laser"}.get(tool_template.tool_type, "msg.tool.needs_ship")  # Cannons and missiles: live ships only
	return Strings.t(needs, [Strings.name_of(tool_template.tool_name)])


func _empty_message(tool_template) -> String:
	return Strings.t("msg.tool.empty", [Strings.name_of(tool_template.tool_name)])


func _is_tool_target(target) -> bool:
	return is_instance_valid(target) and target != agent_body and target.has_method("apply_damage")


func _describe_tool_failure(reason: String) -> String:
	match reason:
		"invalid_target":
			return Strings.t("msg.tool.no_tool_for_target")
		"not_implemented":
			return Strings.t("msg.tool.not_implemented")
		"wrecked":
			return Strings.t("msg.tool.wrecked")
		"retracting":
			return Strings.t("msg.tool.retracting")
	return Strings.t("msg.tool.unavailable")


# The selected ship, wreck or rock (route markers are not bodies).
func _get_current_target() -> Spatial:
	if is_instance_valid(_selected_target) and (_selected_target is RigidBody or _selected_target.is_in_group("asteroid")):
		return _selected_target
	return null


func is_free_flight_active() -> bool:
	return _current_input_state is StateFreeFlight


func get_active_navigation_command_type() -> int:
	if is_instance_valid(agent_body):
		var navigation_system = agent_body.get_node_or_null("NavigationSystem")
		if is_instance_valid(navigation_system) and navigation_system.has_method("get_current_command_type"):
			return navigation_system.get_current_command_type()
	return 0


func _is_route_target(target_ref) -> bool:
	return is_instance_valid(target_ref) and target_ref.get("target_kind") == "jump_route"


func _is_selected_target_valid() -> bool:
	if _is_route_target(_selected_target):
		return true
	return is_instance_valid(_selected_target)


func _is_jump_transition_active() -> bool:
	return (
		is_instance_valid(GlobalRefs.world_manager)
		and GlobalRefs.world_manager.has_method("is_jump_transition_active")
		and GlobalRefs.world_manager.is_jump_transition_active()
	)


# --- Contextual Interact ---
# Space on a non-ship target / the Dock button: jump along a selected route, or dock at a
# selected station. Docking is only ever at a station.
func _handle_interact_input() -> void:
	if _is_jump_transition_active() or GameState.player_docked_at != "" or (is_instance_valid(agent_body) and agent_body.get("is_wreck")):
		return
	if is_instance_valid(_selected_target):
		if _is_route_target(_selected_target) or _selected_target.is_in_group("jump_point"):
			_attempt_selected_jump()
			return
		if _selected_target.is_in_group("dockable_station"):
			request_dock(_selected_target)
			return
	EventBus.emit_signal("dock_action_feedback", false, Strings.t("msg.dock.select_station"))


func request_dock(station: Spatial) -> void:
	if is_instance_valid(agent_body) and agent_body.get("is_wreck"):
		return
	_clear_queued_jump()
	var gap: float = get_docking_gap(station)
	if gap > Constants.DOCKING_ACTION_RADIUS:
		EventBus.emit_signal("dock_action_feedback", false, Strings.t("msg.dock.too_far", [gap, Constants.DOCKING_ACTION_RADIUS]))
		return
	if Standing.is_hostile(station.get("faction")):
		EventBus.emit_signal("dock_action_feedback", false, Strings.t("msg.dock.hostile", [TemplateDatabase.factions[station.faction].get("name", station.faction)]))
		return
	EventBus.emit_signal("player_docked", station.location_id)
	call_deferred("_autosave_on_dock")


# Settings "autosave_on_dock": the game saves once docking has settled (wages paid, home's service
# done), in play only (evolution keeps its own saves).
func _autosave_on_dock() -> void:
	if Settings.get_option("autosave_on_dock") and GameStateManager.mode == GameStateManager.MODE_PLAY and GameState.player_docked_at != "":
		GameStateManager.autosave()  # Its own slot: never one the player saved in


# Distance from this ship to the station's hull (its centre minus its obstacle radius).
func get_docking_gap(station: Spatial) -> float:
	var radius: float = station.get_obstacle_radius() if station.has_method("get_obstacle_radius") else 0.0
	return max(0.0, agent_body.global_transform.origin.distance_to(station.global_transform.origin) - radius)


# --- Dock/Attack Button Handlers ---
func _on_dock_button_pressed() -> void:
	_handle_interact_input()


func _set_selected_target(new_target):
	if _selected_target == new_target:
		return
	_clear_queued_jump()
	var previous = _selected_target
	_selected_target = new_target
	_guard_lance()  # Switched to a ship the safety keeps from the lance: disarmed before it can throw
	if _is_selected_target_valid():
		EventBus.emit_signal("player_target_selected", _selected_target)
	else:
		EventBus.emit_signal("player_target_deselected")
		_drop_commands_on(previous)


# The target is lost (out of sensor range, gone): whatever the ship was doing to it stops, its
# course (approach, orbit, charge, flee...) and the tools on it.
func _drop_commands_on(target) -> void:
	if target == null or not is_instance_valid(agent_body):
		return
	var nav = agent_body.get_node_or_null("NavigationSystem")
	if is_instance_valid(nav) and nav._current_command.get("target_node", null) == target and is_instance_valid(agent_script):
		agent_script.command_stop()
	if is_instance_valid(_tool_controller):
		for index in range(_tool_controller.get_tool_count()):
			if _tool_controller.is_active(index) and _tool_controller.get_target(index) == target:
				_tool_controller.deactivate(index, "target_lost")


# --- Pointer entry points (called by PointerRouter) ---

func is_pointer_input_blocked() -> bool:
	return _is_jump_transition_active()


# Click on empty space keeps the selection: only picking another target changes it (a target is
# dropped only when lost: out of sensor range or gone).
func handle_world_click(_click_pos: Vector2):
	pass


func set_free_flight(active: bool) -> void:
	if active != (_current_input_state is StateFreeFlight):
		_change_state("free_flight" if active else "default")


# Double click on a target's bracket (PointerRouter has just selected it): approach it, as the
# Approach button does (but never toggles it off).
func handle_target_double_click():
	_clear_queued_jump()
	if not is_instance_valid(agent_script):
		return
	_approach_selected()
	if _current_input_state is StateFreeFlight:
		_change_state("default")


# Double click on empty space flies toward that point.
func handle_world_double_click(click_pos: Vector2):
	_clear_queued_jump()
	if is_instance_valid(agent_script) and is_instance_valid(_main_camera):
		var ray_origin = ScreenSpace.ray_origin(_main_camera, click_pos)
		var ray_normal = ScreenSpace.ray_normal(_main_camera, click_pos)
		var target_point = ray_origin + ray_normal * Constants.TARGETING_RAY_LENGTH
		agent_script.command_move_to(target_point)


func _issue_stop_command():
	_clear_queued_jump()
	if not is_instance_valid(agent_script):
		return
	agent_script.command_stop()
	if _current_input_state is StateFreeFlight:
		_change_state("default")


func _issue_approach_command():
	_clear_queued_jump()
	if not is_instance_valid(agent_script):
		return
	if EventBus:
		EventBus.emit_signal("player_approach_pressed")
	if _current_input_state is StateFreeFlight:
		_change_state("default")


func _issue_flee_command():
	_clear_queued_jump()
	if not is_instance_valid(agent_script):
		return
	if EventBus:
		EventBus.emit_signal("player_flee_pressed")
	if _current_input_state is StateFreeFlight:
		_change_state("default")


func _issue_orbit_command():
	_clear_queued_jump()
	if not is_instance_valid(agent_script):
		return
	if EventBus:
		EventBus.emit_signal("player_orbit_pressed")
	if _current_input_state is StateFreeFlight:
		_change_state("default")


func _update_throttle_and_slider_visuals():
	if not is_instance_valid(movement_system):
		return
	# Update the movement system's thrust throttle
	movement_system.thrust_throttle = current_thrust_throttle

	if is_instance_valid(_speed_slider):
		var slider_val = 100.0 - (current_thrust_throttle * 100.0)
		if not is_equal_approx(_speed_slider.value, slider_val):
			_speed_slider.value = slider_val


func _attempt_selected_jump() -> void:
	var target_sector_id = _get_jump_target_sector_id(_selected_target)
	if target_sector_id == "":
		_clear_queued_jump()
		EventBus.emit_signal("dock_action_feedback", false, Strings.t("msg.dock.cannot"))
		return
	var jump_direction = _resolve_jump_direction_from_target(_selected_target)
	if jump_direction.length_squared() < 0.001:
		_emit_jump_request(target_sector_id)
		return
	if not _can_queue_jump_alignment():
		_emit_jump_request(target_sector_id)
		return
	_queue_jump_alignment(target_sector_id, jump_direction)


func _get_jump_target_sector_id(target_ref) -> String:
	if _is_route_target(target_ref):
		return target_ref.target_sector_id
	if is_instance_valid(target_ref) and target_ref.is_in_group("jump_point"):
		return target_ref.target_sector_id
	return ""


func _get_jump_target_selection_token(target_ref) -> String:
	if _is_route_target(target_ref):
		return target_ref.selection_key
	if is_instance_valid(target_ref):
		return "jump_point:%s" % target_ref.get_instance_id()
	return ""


func _resolve_jump_direction_from_target(target_ref) -> Vector3:
	if _is_route_target(target_ref):
		return target_ref.route_direction.normalized()
	if is_instance_valid(target_ref) and target_ref is Spatial and is_instance_valid(agent_body):
		var raw_direction = target_ref.global_transform.origin - agent_body.global_transform.origin
		if raw_direction.length_squared() < 0.001:
			return Vector3.ZERO
		return raw_direction.normalized()
	return Vector3.ZERO


func _can_queue_jump_alignment() -> bool:
	return (
		is_instance_valid(agent_body)
		and is_instance_valid(agent_script)
		and is_instance_valid(movement_system)
		and agent_script.has_method("command_align_to")
		and movement_system.has_method("is_rotation_stopped")
	)


func _is_jump_alignment_ready(jump_direction: Vector3) -> bool:
	if jump_direction.length_squared() < 0.001:
		return true
	if not _can_queue_jump_alignment():
		return true
	return _is_jump_facing_direction_ready(jump_direction) and movement_system.is_rotation_stopped()


func _is_jump_facing_direction_ready(jump_direction: Vector3) -> bool:
	if jump_direction.length_squared() < 0.001:
		return true
	if not is_instance_valid(agent_body):
		return true
	var target_direction = jump_direction.normalized()
	var current_forward = -agent_body.global_transform.basis.z.normalized()
	var deviation_angle_deg = rad2deg(current_forward.angle_to(target_direction))
	return deviation_angle_deg < Constants.JUMP_ALIGNMENT_MAX_DEVIATION_DEG or is_equal_approx(
		deviation_angle_deg,
		Constants.JUMP_ALIGNMENT_MAX_DEVIATION_DEG
	)


func _queue_jump_alignment(target_sector_id: String, jump_direction: Vector3) -> void:
	if not _can_queue_jump_alignment():
		_emit_jump_request(target_sector_id)
		return
	_queued_jump_target_id = target_sector_id
	_queued_jump_direction = jump_direction.normalized()
	_queued_jump_selection_token = _get_jump_target_selection_token(_selected_target)
	_command_jump_alignment(_queued_jump_direction)


func _command_jump_alignment(jump_direction: Vector3) -> void:
	if jump_direction.length_squared() < 0.001:
		return
	var normalized_direction = jump_direction.normalized()
	agent_script.command_align_to(
		normalized_direction,
		true,
		Constants.JUMP_ALIGNMENT_FULL_THRUST_SCALE,
		true
	)


func _process_queued_jump() -> void:
	if _queued_jump_target_id == "":
		return
	if not _is_selected_jump_queue_still_valid():
		_clear_queued_jump()
		return
	var current_jump_direction = _resolve_jump_direction_from_target(_selected_target)
	if current_jump_direction.length_squared() >= 0.001:
		_queued_jump_direction = current_jump_direction
	if _queued_jump_direction.length_squared() < 0.001:
		_emit_jump_request(_queued_jump_target_id)
		return
	if not _can_queue_jump_alignment():
		_emit_jump_request(_queued_jump_target_id)
		return
	if not _is_jump_alignment_ready(_queued_jump_direction):
		_command_jump_alignment(_queued_jump_direction)
		return
	_emit_jump_request(_queued_jump_target_id)


func _is_selected_jump_queue_still_valid() -> bool:
	if _queued_jump_target_id == "":
		return false
	if _get_jump_target_sector_id(_selected_target) != _queued_jump_target_id:
		return false
	if _get_jump_target_selection_token(_selected_target) != _queued_jump_selection_token:
		return false
	return _nearest_dock_type == "jump" and _pending_jump_target == _queued_jump_target_id


func _emit_jump_request(target_sector_id: String) -> void:
	_clear_queued_jump(false)
	EventBus.emit_signal("player_jump_requested", target_sector_id)


func _clear_queued_jump(cancel_active_jump_alignment: bool = true) -> void:
	if cancel_active_jump_alignment:
		_cancel_active_queued_jump_alignment_command()
	_queued_jump_target_id = ""
	_queued_jump_direction = Vector3.ZERO
	_queued_jump_selection_token = ""


func _cancel_active_queued_jump_alignment_command() -> void:
	if _queued_jump_target_id == "":
		return
	if not is_instance_valid(agent_script):
		return
	if agent_script.has_method("command_idle"):
		agent_script.command_idle()


# --- Signal Handlers ---
func _on_Player_Free_Flight_Toggled():
	var new_state = "default" if _current_input_state is StateFreeFlight else "free_flight"
	_change_state(new_state)


func _on_Player_Stop_Pressed():
	_issue_stop_command()


# Orbit, approach and flee toggle: pressed again on the course already flown, they let go of it
# and the ship coasts on (_coast).
func _on_Player_Orbit_Pressed():
	if _toggled_off([NavigationSystem.CommandType.ORBIT]):
		return
	if is_instance_valid(_selected_target) and _selected_target is Spatial:
		agent_script.command_orbit(_selected_target)
	else:
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.select_to_orbit"))


# Whether the ship is flying one of `types` on the selected target; if so, it lets go and coasts on.
func _toggled_off(types: Array) -> bool:
	var nav = agent_body.get_node_or_null("NavigationSystem") if is_instance_valid(agent_body) else null
	if not is_instance_valid(nav) or not nav.get_current_command_type() in types:
		return false
	if nav._current_command.get("target_node", null) != _selected_target:
		return false
	_coast()
	return true


# No course: the ship keeps going the way it is moving, at the throttle set (still: it drifts).
func _coast() -> void:
	var velocity: Vector3 = agent_body.linear_velocity if is_instance_valid(agent_body) else Vector3.ZERO
	if velocity.length() > 1.0:
		agent_script.command_move_direction(velocity.normalized())
	else:
		agent_script.command_idle()


# APPROACH: with the lance armed, at a ship or a rock with ore, the pass that throws it (command_charge);
# with weapons on the target, it closes to their range and holds there (as NPCs fight), not to the hull.
func _on_Player_Approach_Pressed():
	if _toggled_off([NavigationSystem.CommandType.APPROACH, NavigationSystem.CommandType.CHARGE]):
		return
	_approach_selected()


func _approach_selected() -> void:
	if is_instance_valid(_selected_target) and _selected_target is Spatial:
		if is_charge_ready(_selected_target):
			agent_script.command_charge(_selected_target)
		else:
			if is_charge_ready() and worked_out(_selected_target):  # Armed, but nothing to break off it
				EventBus.emit_signal("attack_action_feedback", false, worked_out_notice(_selected_target))
			agent_script.command_approach(_selected_target, true)
			var hold: float = approach_hold(_selected_target)
			if hold > 0.0:  # The button reads HOLD <distance>: say once what it means
				EventBus.emit_signal("attack_action_feedback", true, hold_notice(hold))
	else:
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.select_to_approach"))


# Where an approach on `target` stops: the fighting range of the weapons switched on against it
# (ToolController.fighting_range, as the HUD's HOLD shows it), 0 if it flies all the way in.
func approach_hold(target) -> float:
	if not preload("res://src/core/agents/components/navigation_system/command_approach.gd").is_live_ship(target):
		return 0.0
	var tools = agent_body.get_node_or_null("ToolController") if is_instance_valid(agent_body) else null
	if tools == null or not tools.has_method("fighting_range"):
		return 0.0
	return tools.fighting_range(target) * Constants.NAV_APPROACH_WEAPON_SHARE


static func hold_notice(metres: float) -> String:
	var distance: String = Strings.t("unit.km", [metres / 1000.0]) if metres >= 1000.0 else Strings.t("unit.m", [int(round(metres))])
	return Strings.t("msg.holding", [distance])


# A mineable rock with no ore left: the lance has nothing to break off it (it grows back: Asteroid).
static func worked_out(target) -> bool:
	return is_instance_valid(target) and target.get("mineable") == true and target.has_method("get_deposit") and target.get_deposit() <= 0


# What the player is told when a charge at a worked-out rock turns into an approach.
static func worked_out_notice(target) -> String:
	var wait: float = target.ore_back_in() if target.has_method("ore_back_in") else 0.0
	var when: String = Strings.t("unit.s", [int(ceil(wait))]) if wait < 60.0 else Strings.t("time.minutes", [int(ceil(wait / 60.0))])
	return Strings.t("msg.worked_out", [when])


# Whether approaching `target` means charging it: the lance armed with lances left, and something it
# can strike: a ship, a wreck or an ore chunk (shoved), or a rock with ore left (to break chunks off),
# as NPCs charge them (null: any of these would do). A station or a worked-out rock is approached.
func is_charge_ready(target = null) -> bool:
	var lance = agent_body.get_lance() if is_instance_valid(agent_body) and agent_body.has_method("get_lance") else null
	if lance == null or not lance.armed or agent_body.get_lance_nails() <= 0:
		return false
	return target == null or (is_chargeable(target) and lance_may_strike(target))


static func is_chargeable(target) -> bool:
	if not (target is Spatial and is_instance_valid(target)):
		return false
	if target is RigidBody and target.has_method("apply_damage"):
		return not target.is_in_group("loose_lance")  # Harpooned, not shoved
	return target.is_in_group("mineable") and target.has_method("get_deposit") and target.get_deposit() > 0


# Arming the lance turns an approach into a charge; making it safe turns it back. Running out ends the
# charge and makes the lance safe: the ship flies on as it goes after its last throw (drag slows it),
# the pilot's to fly.
func _sync_charge_command() -> void:
	var nav = agent_body.get_node_or_null("NavigationSystem") if is_instance_valid(agent_body) else null
	if not is_instance_valid(nav):
		return
	var type: int = nav.get_current_command_type()
	var target = nav._current_command.get("target_node", null)
	if not is_instance_valid(target):
		return
	if type == NavigationSystem.CommandType.APPROACH and is_charge_ready(target):
		agent_script.command_charge(target)
	elif type == NavigationSystem.CommandType.CHARGE and not is_charge_ready(target):
		var lance = agent_body.get_lance() if agent_body.has_method("get_lance") else null
		if lance != null and lance.armed:
			agent_script.command_idle()  # The last lance thrown: the charge is over, it flies on as it goes
			if agent_body.get_lance_nails() <= 0:
				agent_body.set_lances_armed(false)  # Nothing left to throw: safe, so it scoops its lances back up
		else:
			agent_script.command_approach(target, true)


func _on_Player_Flee_Pressed():
	if _toggled_off([NavigationSystem.CommandType.FLEE]):
		return
	if is_instance_valid(_selected_target) and _selected_target is Spatial:
		agent_script.command_flee(_selected_target)
	else:
		EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.select_to_flee"))

func _on_player_target_selection_requested(target_ref) -> void:
	_set_selected_target(target_ref)


# The selected ship is wrecked: the nearest live hostile the sensors see becomes the target, so the
# fight (and the camera tracking the target) carries on; with none, the wreck stays selected.
func _on_agent_disabled(body) -> void:
	if body != _selected_target or not is_instance_valid(agent_body) or body == agent_body:
		return
	var next = nearest_hostile()
	if next != null:
		_set_selected_target(next)


# The nearest live, undocked ship hostile to the player (TargetKinds: as its mark shows) that its
# sensors see, or null.
func nearest_hostile():
	var best = null
	var best_distance: float = INF
	for body in agent_body.get_tree().get_nodes_in_group("agent_body"):
		if not is_instance_valid(body) or body == agent_body or body.get("is_wreck") != false or body.get("is_docked"):
			continue
		if not agent_body.detects(body) or TargetKinds.side_of(body, agent_body) != "hostile":
			continue
		var distance: float = agent_body.global_transform.origin.distance_to(body.global_transform.origin)
		if distance < best_distance:
			best_distance = distance
			best = body
	return best

func _on_Player_Ship_Speed_Slider_Changed_By_HUD(slider_ui_value: float):
	current_thrust_throttle = (100.0 - slider_ui_value) / 100.0
	_update_throttle_and_slider_visuals()


# --- Connections & Cleanup ---
func _connect_eventbus_signals():
	EventBus.connect("player_free_flight_toggled", self, "_on_Player_Free_Flight_Toggled")
	EventBus.connect("player_target_selection_requested", self, "_on_player_target_selection_requested")
	EventBus.connect("player_stop_pressed", self, "_on_Player_Stop_Pressed")
	EventBus.connect("player_orbit_pressed", self, "_on_Player_Orbit_Pressed")
	EventBus.connect("player_approach_pressed", self, "_on_Player_Approach_Pressed")
	EventBus.connect("player_flee_pressed", self, "_on_Player_Flee_Pressed")
	EventBus.connect("agent_disabled", self, "_on_agent_disabled")
	EventBus.connect(
		"player_ship_speed_changed", self, "_on_Player_Ship_Speed_Slider_Changed_By_HUD"
	)


func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		if EventBus.is_connected(
			"player_free_flight_toggled", self, "_on_Player_Free_Flight_Toggled"
		):
			EventBus.disconnect(
				"player_free_flight_toggled", self, "_on_Player_Free_Flight_Toggled"
			)
		if EventBus.is_connected("player_target_selection_requested", self, "_on_player_target_selection_requested"):
			EventBus.disconnect("player_target_selection_requested", self, "_on_player_target_selection_requested")
		if EventBus.is_connected("player_stop_pressed", self, "_on_Player_Stop_Pressed"):
			EventBus.disconnect("player_stop_pressed", self, "_on_Player_Stop_Pressed")
		if EventBus.is_connected("player_orbit_pressed", self, "_on_Player_Orbit_Pressed"):
			EventBus.disconnect("player_orbit_pressed", self, "_on_Player_Orbit_Pressed")
		if EventBus.is_connected("player_approach_pressed", self, "_on_Player_Approach_Pressed"):
			EventBus.disconnect("player_approach_pressed", self, "_on_Player_Approach_Pressed")
		if EventBus.is_connected("player_flee_pressed", self, "_on_Player_Flee_Pressed"):
			EventBus.disconnect("player_flee_pressed", self, "_on_Player_Flee_Pressed")
		if EventBus.is_connected("agent_disabled", self, "_on_agent_disabled"):
			EventBus.disconnect("agent_disabled", self, "_on_agent_disabled")
		if EventBus.is_connected(
			"player_ship_speed_changed", self, "_on_Player_Ship_Speed_Slider_Changed_By_HUD"
		):
			EventBus.disconnect(
				"player_ship_speed_changed", self, "_on_Player_Ship_Speed_Slider_Changed_By_HUD"
			)
		for pair in [
			["player_docked", "_on_player_docked"],
			["player_undocked", "_on_player_undocked"],
			["player_dock_pressed", "_on_dock_button_pressed"],
			["player_interact_pressed", "_on_interact_button_pressed"],
			["player_interaction_ended", "_on_interaction_ended"],
			["player_tool_pressed", "_on_tool_button_pressed"],
			["player_lance_pressed", "_on_lance_button_pressed"],
			["player_safety_pressed", "_on_safety_button_pressed"],
			["player_afterburner_pressed", "_on_afterburner_button_pressed"],
		]:
			if EventBus.is_connected(pair[0], self, pair[1]):
				EventBus.disconnect(pair[0], self, pair[1])

# --- Proximity Polling (requires active target selection) ---
func _poll_docking_proximity():
	if not is_instance_valid(agent_body):
		return
	# Only the actively selected target can trigger dock/jump prompts
	var target = _selected_target
	var node: Spatial = null
	var dtype: String = ""
	var did: String = ""
	var dname: String = ""

	if _is_route_target(target):
		dtype = "jump"
		did = target.target_sector_id
		dname = target.display_name
	elif is_instance_valid(target):
		if target.is_in_group("dockable_station"):
			node = target
			dtype = "station"
			did = target.location_id
			dname = target.station_name
		elif target.is_in_group("jump_point"):
			node = target
			dtype = "jump"
			did = target.target_sector_id
			dname = target.target_sector_name

	var in_range := false
	if dtype == "jump" and not is_instance_valid(node):
		in_range = true
	elif is_instance_valid(node):
		var dist = agent_body.global_transform.origin.distance_to(node.global_transform.origin)
		in_range = dist <= Constants.DOCKING_PROMPT_RADIUS

	# Update state and emit signals only on change
	if in_range:
		var state_changed := (
			node != _nearest_dock_node
			or dtype != _nearest_dock_type
			or (dtype == "station" and did != _can_dock_at)
			or (dtype == "jump" and did != _pending_jump_target)
		)
		if state_changed:
			_nearest_dock_node = node
			_nearest_dock_type = dtype
			if dtype == "station":
				_can_dock_at = did
				_pending_jump_target = ""
				EventBus.emit_signal("dock_available", did)
			else:
				_pending_jump_target = did
				_can_dock_at = ""
				EventBus.emit_signal("jump_available", did, dname)
	else:
		if _nearest_dock_type != "":
			var was_type = _nearest_dock_type
			_nearest_dock_node = null
			_nearest_dock_type = ""
			_can_dock_at = ""
			_pending_jump_target = ""
			if was_type == "station":
				EventBus.emit_signal("dock_unavailable")
			else:
				EventBus.emit_signal("jump_unavailable")

func _on_player_docked(location_id):
	if Constants.VERBOSE_RUNTIME_LOGS:
		print("Player docked at: ", location_id)
	_change_state("default")
	_clear_queued_jump()
	GameState.player_docked_at = location_id
	if is_instance_valid(_tool_controller):
		_tool_controller.deactivate_all("docked")
	if is_instance_valid(agent_body) and not agent_body.get("is_wreck") and agent_body.has_method("dock_at"):
		agent_body.dock_at(_find_station(location_id))
	_collect_patrol_wage(_find_station(location_id))
	var result: Dictionary = HomePort.service(agent_body, location_id)
	if result.repaired > 0.0 or result.lances > 0 or result.rounds > 0 or result.decoys > 0 or result.repair_kits > 0:
		var parts: Array = []
		if result.repaired > 0.0:
			parts.append(Strings.t("msg.home.repaired", [result.repaired]))
		if result.lances > 0:
			parts.append(Strings.t("msg.home.lances", [result.lances, result.lance_cost]))
		if result.rounds > 0:
			parts.append(Strings.t("msg.home.rounds", [result.rounds, result.ammo_cost]))
		if result.decoys > 0:
			parts.append(Strings.t("msg.home.decoys", [result.decoys, result.decoy_cost]))
		if result.repair_kits > 0:
			parts.append(Strings.t("msg.home.repair_kits", [result.repair_kits, result.kit_cost]))
		EventBus.emit_signal("dock_action_feedback", true, PoolStringArray(parts).join(", "))
	set_process_unhandled_input(false)
	set_physics_process(false)
	# Stop the ship
	if agent_script.has_method("command_stop"):
		agent_script.command_stop()

# Docked at a faction's station that pays patrol wages and thinks well of it: paid for the time at its pickets.
func _collect_patrol_wage(station: Node) -> void:
	var faction = station.get("faction") if is_instance_valid(station) else null
	if faction == null or str(faction) == "":
		return
	var res: Dictionary = Wages.collect_player_patrol(agent_body, str(faction))
	var fname: String = TemplateDatabase.factions.get(faction, {}).get("name", faction)
	if int(res.paid) > 0:
		EventBus.emit_signal("announcement", Strings.t("msg.patrol_wage", [fname, int(res.paid)]), "info")
	elif str(res.reason) == "not_friendly":
		EventBus.emit_signal("announcement", Strings.t("msg.patrol_unpaid_standing", [fname, int(res.owed)]), "warning")
	elif str(res.reason) == "unarmed":
		EventBus.emit_signal("announcement", Strings.t("msg.patrol_unpaid_unarmed", [fname, int(res.owed)]), "warning")


func _on_player_undocked():
	if Constants.VERBOSE_RUNTIME_LOGS:
		print("Player undocked")
	_clear_queued_jump()
	if GameState.player_docked_at != "":
		HomePort.service(agent_body, GameState.player_docked_at)
	GameState.player_docked_at = ""
	if agent_body.has_method("undock"):
		agent_body.undock()
	set_process_unhandled_input(true)
	set_physics_process(true)


func _find_station(location_id: String) -> Spatial:
	for station in get_tree().get_nodes_in_group("dockable_station"):
		if station.get("location_id") == location_id:
			return station
	return null
