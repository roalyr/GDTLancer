# ShipControllerAI: state machine for NPC agents. Patrols, fights enemies (other factions at war
# with its own, or ships that shot it), flees fights not worth it (shooting back at its pursuer
# as it goes), strips wrecks, and with a full
# hold flies back to where it came from and leaves the sector.
# Haven NPCs (the evolving ones: SectorLayout, Evolution) instead live in their sector and never
# leave its play area: they spawn DOCKED at their haven, go about the sector by its beacons
# (BeaconNetwork: patrols round their pickets and to trouble, raiders hunting busy beacons, miners to
# rich fields, the unarmed to fights' leavings), flying planned routes round hazards and hot spots
# as their caution goes; they flee to a haven that welcomes them (and dock: safe, repaired as far as
# it does that), haul their hold to the one that pays best for it on the way, and retire there when
# old. Their behaviour genes set when they
# start and break off a fight, how close they fight, and at what hull they run whatever the odds.
# Runners: a ship running from its target's fight shoots back or not (a roll on its return_fire gene,
# per flight). The pursuer chases only while it reckons it can catch the runner before it is safe
# (pursuit gene), and may let a runner go that is not shooting back (mercy gene): careful ships lose
# gracefully, reckless ones fight to the death. Every NPC has them (defaults in the Constants AI block),
# and every gene bends with desperation: a broke pilot (little WP for its ship's worth) fights at
# worse odds, chases harder, spares less, shoots back more and runs later.
# Prospectors (prospect gene, with a laser, a lance and a harpoon) mine when they have nothing else to
# do: burn a rock's shell off with the laser, charge the bared rock, then harpoon and strip the chunk
# (SALVAGE) and haul it home (Constants MINING).
# Ships with a kinetic lance (lances left, fast enough to strike) charge instead of closing to laser
# range and orbiting, their lasers firing as they reach; the lance is armed only while charging.
# Decisions take time (skill, how close the call is): meanwhile the ship HESITATES, a state of its
# own the player can read. It turns its nose on the ship in question and eases off to a drift,
# holding fire; one wavering over breaking off a fight keeps fighting meanwhile. Being shot while
# hesitating turns any pending decision into one about the shooter, without starting over.
# Pilots misjudge: by its level (PilotLevel) an NPC may read an opponent as weaker or stronger than
# it is (read_of), and so pick a fight it loses or run from one it would win.
# Uses the same commands and ToolController as the player. Child of AgentBody in npc_agent.tscn.

extends Node

const Havens = preload("res://src/core/systems/havens.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const Wages = preload("res://src/core/systems/wages.gd")

const CombatAssessment = preload("res://src/core/systems/combat_assessment.gd")
const BeaconNetwork = preload("res://src/scenes/game_world/sector_layout/beacon_network.gd")
const Market = preload("res://src/core/systems/market.gd")
const Radio = preload("res://src/core/systems/radio.gd")
const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")

enum AIState { IDLE, PATROL, COMBAT, FLEE, DISABLED, SALVAGE, DEPART, HESITATE, DOCKED, MINE }

# What the player reads off a ship's behaviour (see the parity rule in the README).
const ACTIVITY_LABELS = {
	AIState.PATROL: "PATROLLING", AIState.COMBAT: "FIGHTING", AIState.FLEE: "FLEEING",
	AIState.SALVAGE: "SALVAGING", AIState.DEPART: "HAULING", AIState.HESITATE: "HESITATING",
	AIState.DOCKED: "DOCKED", AIState.MINE: "MINING",
}

# Which pending decision gives way to which (higher wins): being shot outranks anything else.
const DECISION_PRIORITY = {"engage": 0, "disengage": 0, "let_go": 0, "assist": 1, "respond": 2, "guard": 2}
const WORKER_JOBS = ["mine", "trade", "scavenge"]
const COMBAT_JOBS = ["patrol", "escort", "hunt"]


var agent_script: RigidBody = null
var _tool_controller: Node = null
var _current_state: int = AIState.IDLE
var _target_agent: RigidBody = null
var _home_position: Vector3 = Vector3.ZERO  # Middle of its patrol
var _home_point: Vector3 = Vector3.ZERO  # Where it came from; it leaves the sector from there
var _visit_station: Spatial = null  # Station a traveller visits and docks at before leaving the sector
var _depart_after_dock: bool = false  # Traveller undocks straight into DEPART toward its jump exit
var _patrol_destination: Vector3 = Vector3.ZERO
var _has_patrol_destination: bool = false
var _repath_timer: float = 0.0
var _scan_timer: float = 0.0
var _orbiting: bool = false
var _provoked: bool = false  # Shot at: chase the attacker from any distance
var skill: float = 0.5  # 0 novice .. 1 veteran: decision speed
var judgement: float = 1.0  # Chance it reads an opponent right (PilotLevel); misread, it seems weaker or stronger
var _reads: Dictionary = {}  # Instance id -> [how it reads that ship (desire times this), Evolution.game_time it reads it again]
var _pending: Dictionary = {}  # A decision being made: {"kind", "target", "timer"}
var _resume_state: int = AIState.PATROL  # What it was doing before it started hesitating
var _resume_target: RigidBody = null  # and on what
var _think_elapsed: float = 0.0  # s since it last thought
var _think_due: float = randf() * Constants.AI_THINK_INTERVAL  # First think staggered across ships
var _thinking := false  # Inside _think: get_engagement_range keeps its answer for the think (_range_memo)
var _range_memo: Array = []  # [target, covering, range] worked out this think
var _threat = null  # The latest scan's enemy too strong for it that has not seen it (_keep_clear)
var _avoided = null  # The one it last kept clear of
var _havens: Dictionary = {}  # Haven NPCs: {"zone_id" (its haven), "stations" (where it is welcome), "refuges" (faction -> those), "centre", "radius" (the play area), "territorial"}
var _roam_beacons: bool = false  # Travellers: roam sector beacons by job without a haven
var _hive_guard: bool = false  # Territorial fighters only: true guards the hive sphere, false roams sector beacons
var _beacon: Node = null  # The beacon it is going to or staying at (BeaconNetwork)
var _ward: Node = null  # The worker it escorts (Wages), if any; or the player, who hired it or leads it (Interactions)
var _wing: bool = false  # Its ward is the player leading it: it also joins the player's fights (Interactions)
var _player_mate: Node = null  # The player, travelling in its caravan at its asking (a trader: Interactions)
var _job_override: String = ""  # Optional per-roster-entry job ("mine", "scavenge", "hunt", "patrol", "trade")
var _charge_log: Dictionary = {}  # The charge under way, for Evolution.log_charge (_begin_charge_log)
var _last_outlook: Dictionary = {}  # charge_outlook as charge_worth last weighed it
var _orbiting_ward: bool = false
var _escorts: Array = []  # Ships that have taken it as their ward (NPCs and the player): get_escorts
var _distress_seen: int = 0  # The BeaconNetwork distress_serial it last chose by
var _next_distress: float = 0.0  # Evolution.game_time from which it may call a mayday again
var _quiet_now: bool = false  # Throttled down: keeping clear of, or stalking, a ship that has not seen it, or running dark
var _stalking: bool = false  # Closing quiet on a target that has not seen it (Constants AI tactics)
var _dark: bool = false  # Running dark: out of its pursuer's reach, coasting quiet, holding fire
var _covering = null  # The friend whose attacker it took on, drawing that attacker's fire (sturdier than the friend)
var _route: Array = []  # Waypoints still to fly to it, the next first
var _loiter_left: float = 0.0  # s it stays at _beacon before choosing again
var _trip: Array = []  # Waypoints to the station it runs or hauls to, the station's last
var _station: Spatial = null  # The station it is heading for or docked at
var _dock_timer: float = 0.0  # s left docked
var _engage_desire: float = Constants.AI_ENGAGE_DESIRE  # Behaviour genes (Constants EVO_BEHAVIOR_RANGES)
var _disengage_desire: float = Constants.AI_DISENGAGE_DESIRE
var _range_factor: float = 1.0
var _retreat_hull: float = 0.0
var _pursuit: float = Constants.AI_PURSUIT  # Chases a runner while catch time * this <= its time to safety
var _mercy: float = Constants.AI_MERCY  # Chance of letting a runner go that is not shooting back
var _return_fire: float = Constants.AI_RETURN_FIRE  # Chance, per flight, that it shoots back running
var _teamwork: float = 1.0  # Times its desire to help friends and join its leader (gene)
var _quiet: float = 0.3  # Share of its thrust it cuts while keeping clear of an unseen enemy (gene)
var _cruise_share: float = rand_range(Constants.AI_CRUISE_SPEED_SHARE[0], Constants.AI_CRUISE_SPEED_SHARE[1])  # Of its top speed, when in no hurry
var _caution: float = Constants.AI_AVOID_SHARE  # Keeps clear of unseen enemies this much stronger (gene)
var _burn_reserve: float = Constants.AI_AFTERBURNER_RESERVE  # Power share kept from the afterburner (gene)
var _shooting_back: bool = true  # This flight's roll of _return_fire
var _since_hit: float = INF  # s since the ship it fights last hit it
var _runner_judged: bool = false  # Its target's current run has had its mercy roll
var _letting_go: bool = false  # and the roll was to let it go
var _spared: Dictionary = {}  # Instance id -> s left during which it does not go after that ship again
var _in_charge: bool = false  # Charging its target with an armed lance (command_charge)
var _outran_by = null  # The last ship that outran a charge of its, not charged again for _outran_left s (_charge)
var _outran_left: float = 0.0
var _prospect: float = 0.0  # Behaviour gene: mines when idle at 0.5 or more (can_mine)
var _trade: float = 0.0  # Behaviour gene: trades at 0.5 or more (is_trader)
var _last_dock: Spatial = null  # Where it last docked: a trader buys and sells elsewhere
var _caravan: Array = []  # Traders of its faction bound for the same station near it (caravan_mates), kept for CARAVAN_CHECK s
var _caravan_timer: float = 0.0
var _caravan_noted := false  # This trip counted as a caravan's (Evolution.note "in_caravan")
var _muster_left := 0.0  # s it still holds by its station gathering a caravan (start_muster)
var _muster_at: Spatial = null
var _muster_moving := false  # Sent to its muster point
var _haul: float = Constants.AI_HAUL_SHARE  # Behaviour gene: goes home to sell once its hold is worth this share of its ship
var _rock: Spatial = null  # The rock it is mining
var _mine_time: float = 0.0  # s on _rock without a chunk
var _given_up: Dictionary = {}  # Rocks, wrecks, chunks and loose lances it gave up on (instance id -> true)
var _salvage_time: float = 0.0  # s on its salvage target since it last got something off it
var _salvage_repositioning: bool = false  # Orbiting to clear an asteroid between ship and target
var _last_chunk_crust: float = -1.0  # Last observed crust HP on the chunk being worked
var _scanner_pulse_left: float = 0.0  # s remaining in the current Active Scanner ping
var _scanner_cooldown: float = 0.0  # s until the AI may start its next Active Scanner ping


func _ready() -> void:
	var parent = get_parent()
	if not (parent is RigidBody and parent.has_method("command_move_to")):
		printerr("AI Controller Error: Parent node is not an Agent RigidBody with command methods!")
		set_physics_process(false)
		return
	agent_script = parent
	_tool_controller = parent.get_node_or_null("ToolController")
	_home_position = parent.global_transform.origin
	_scanner_cooldown = rand_range(15.0, Constants.AI_SCANNER_COOLDOWN_MAX)
	EventBus.connect("agent_disabled", self, "_on_agent_disabled")
	EventBus.connect("agent_despawning", self, "_on_agent_despawning")
	EventBus.connect("agent_damaged", self, "_on_agent_damaged")
	EventBus.connect("agent_charged", self, "_on_agent_charged")


func initialize(config: Dictionary) -> void:
	_home_position = config.get("patrol_center", agent_script.global_transform.origin)
	_home_point = config.get("home_point", agent_script.global_transform.origin)
	skill = clamp(float(config.get("skill", skill)), 0.0, 1.0)
	judgement = clamp(float(config.get("judgement", judgement)), 0.0, 1.0)
	_havens = config.get("havens", {})
	_roam_beacons = bool(config.get("roam_beacons", false))
	_job_override = str(config.get("job_override", ""))
	_hive_guard = bool(config.get("hive_guard", randf() < 0.5))
	var behavior: Dictionary = config.get("behavior", {})
	_engage_desire = float(behavior.get("engage", Constants.AI_ENGAGE_DESIRE))
	_disengage_desire = float(behavior.get("disengage", Constants.AI_DISENGAGE_DESIRE))
	_range_factor = float(behavior.get("range", 1.0))
	_retreat_hull = float(behavior.get("retreat_hull", 0.0))
	_pursuit = float(behavior.get("pursuit", Constants.AI_PURSUIT))
	_mercy = float(behavior.get("mercy", Constants.AI_MERCY))
	_return_fire = float(behavior.get("return_fire", Constants.AI_RETURN_FIRE))
	_teamwork = float(behavior.get("teamwork", 1.0))
	_caution = float(behavior.get("caution", Constants.AI_AVOID_SHARE))
	_burn_reserve = float(behavior.get("burn", Constants.AI_AFTERBURNER_RESERVE))
	_prospect = float(behavior.get("prospect", 0.0))
	_haul = float(behavior.get("haul", Constants.AI_HAUL_SHARE))
	_trade = float(behavior.get("trade", 0.0))
	_quiet = float(behavior.get("quiet", Constants.EVO_BEHAVIOR_RANGES.quiet[2]))
	if is_instance_valid(_tool_controller) and not _tool_controller.is_connected("lance_recovered", self, "_on_lance_recovered"):
		_tool_controller.connect("lance_recovered", self, "_on_lance_recovered")
		_tool_controller.connect("ammo_recovered", self, "_on_ammo_recovered")
		_tool_controller.connect("salvage_stripped", self, "_on_salvage_stripped")
	for lance in (agent_script.get_lances() if agent_script.has_method("get_lances") else []):
		if not lance.is_connected("struck", self, "_on_lance_struck"):
			lance.connect("struck", self, "_on_lance_struck")
			lance.connect("glanced", self, "_on_lance_glanced")
	var docked_at = config.get("docked_at")
	if docked_at is Spatial:
		_dock(docked_at, false)
	else:
		_change_state(AIState.PATROL)


func get_state() -> int:
	return _current_state


func get_activity_label() -> String:
	if _in_charge and _current_state == AIState.COMBAT:
		return "CHARGING"
	if _quiet_now and _current_state == AIState.PATROL:
		return "LYING LOW"
	if _stalking and _current_state == AIState.COMBAT:
		return "STALKING"
	if _dark and _current_state == AIState.FLEE:
		return "RUNNING DARK"
	if _covering != null and _current_state == AIState.COMBAT:
		return "COVERING"
	if _current_state == AIState.PATROL and get_ward() != null:
		return "IN WING" if _wing else "ESCORTING"
	if _current_state == AIState.DEPART and _havens.empty():
		if is_instance_valid(_visit_station):
			return "HAULING" if agent_script.get_cargo_value() > 0.0 else "DOCKING"
		return "DEPARTING"
	if _current_state == AIState.DEPART and is_trader() and not get_caravan().empty():
		return "IN CARAVAN"
	if mustering_at() != null:
		return "FORMING CARAVAN"
	return ACTIVITY_LABELS.get(_current_state, "")


# --- Escorts (Wages) ---

# The worker it escorts while that one is out and near enough; otherwise none (and it lets it go).
func get_ward() -> Node:
	if _ward == null:
		return null
	if not is_instance_valid(_ward) or not _ward.is_inside_tree() or _ward.get("is_wreck"):
		_note("lost_ward")  # Killed, or gone
		_drop_ward()
		return null
	if _ward_is_player():
		if _wing:
			return _ward  # Wingmen are distance-independent and persist across flee/dock
		if _ward.global_transform.origin.distance_to(agent_script.global_transform.origin) > Constants.ESCORT_PICK_RANGE * 2.0:
			_note("left_ward")
			_drop_ward(false)
			return null
		return _ward
	if _ward.get("is_docked"):
		_note("ward_docked")
		_drop_ward()
		return null
	if not (Wages.is_worker(_ward) and _ward.global_transform.origin.distance_to(agent_script.global_transform.origin) <= Constants.ESCORT_PICK_RANGE * 2.0):
		_note("left_ward")  # Too far, or no worker any more
		_drop_ward()
		return null
	return _ward


# The ships escorting this one now (an NPC that still has it for its ward, or the player).
func get_escorts() -> Array:
	var found: Array = []
	for escort in _escorts:
		if not (is_instance_valid(escort) and escort.is_inside_tree()) or escort.get("is_wreck"):
			continue
		var ai = escort.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if (escort.has_method("is_player") and escort.is_player()) or (ai != null and ai.has_method("escorts") and ai.escorts(agent_script)):
			found.append(escort)
	return found


# Whether `ward` is the one it escorts (as taken: a ward just docked is still its own until it lets
# go, so the sale it docked for pays it).
func escorts(ward: Node) -> bool:
	return _ward != null and _ward == ward


func add_escort(escort: Node) -> void:
	if not escort in _escorts:
		_escorts.append(escort)


func remove_escort(escort: Node) -> void:
	_escorts.erase(escort)


# An armed ship with teamwork enough (or an outpost's: guarding its prospectors is what it is there
# for), of a faction that hires escorts, takes the nearest worker of its own that has no NPC escort
# yet. Returns whether it has one.
func _take_ward() -> bool:
	if (_teamwork < Constants.AI_ESCORT_MIN_TEAMWORK and not is_outpost_guard()) or is_prospector() or is_trader() or not TemplateDatabase.factions.get(agent_script.faction, {}).get("escorts", false):
		return false
	var best: Node = null
	var best_distance: float = Constants.ESCORT_PICK_RANGE
	var here: Vector3 = agent_script.global_transform.origin
	for ship in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(ship):
			continue
		var distance: float = here.distance_to(ship.global_transform.origin)
		var ward_ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ward_ai != null and ward_ai.has_method("is_trader") and ward_ai.is_trader() and distance < Constants.ESCORT_PICK_RANGE * 1.5:
			distance *= Constants.ESCORT_TRADER_PULL  # A trader's cargo pays its escort best: it looks nearer
		if distance >= best_distance or not Wages.can_escort(agent_script, ship):
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		var npc_escorts := 0
		for escort in ai.get_escorts():
			npc_escorts += 0 if escort.is_player() else 1
		var room: int = Constants.ESCORTS_PER_TRADER if ward_ai != null and ward_ai.has_method("is_trader") and ward_ai.is_trader() else Constants.ESCORTS_PER_WARD
		if npc_escorts < room:
			best = ship
			best_distance = distance
	if best == null:
		return false
	_ward = best
	best.get_node(Constants.AI_CONTROLLER_NODE_NAME).add_escort(agent_script)
	_has_patrol_destination = false
	_note("took_ward")
	return true


# --- The player's requests (Interactions): it says yes to whatever applies, for now ---

func _ward_is_player() -> bool:
	return is_instance_valid(_ward) and _ward.has_method("is_player") and _ward.is_player()


# Takes the player for its ward: hired (`wing` false: guards it, paid ESCORT_SHARE of its sales) or
# as its leader (`wing`: also joins the fights the player starts). Lets go of any ward it had.
func follow_player(player: Node, wing: bool) -> void:
	if _ward != player:
		_drop_ward(true)
	_ward = player
	_wing = wing
	_pending = {}
	_visit_station = null
	_depart_after_dock = false
	_orbiting_ward = false
	_has_patrol_destination = false
	_note("hired" if not wing else "joined_wing")
	if _current_state in [AIState.PATROL, AIState.DEPART, AIState.SALVAGE, AIState.MINE, AIState.HESITATE]:
		_change_state(AIState.PATROL)


func release_player(silent: bool = false) -> void:
	if _ward_is_player():
		_drop_ward(silent)


# Whether it keeps by the player now: "hire", "wing", or "" if neither.
func player_role() -> String:
	if not _ward_is_player():
		return ""
	return "wing" if _wing else "hire"


# The player travels in its caravan (a trader on its way or mustering): it paces the player as a
# mate, and a muster is gathered at once.
func admit_player(player: Node) -> void:
	_player_mate = player
	_caravan_timer = 0.0
	if mustering_at() != null:
		end_muster()
		_note("mustered")


func dismiss_player(silent: bool = false) -> void:
	if _player_mate != null:
		_player_mate = null
		_caravan_timer = 0.0
		if not silent:
			EventBus.emit_signal("player_interaction_ended", agent_script, "caravan")


func has_player_mate() -> bool:
	if _player_mate != null and (not (is_instance_valid(_player_mate) and _player_mate.is_inside_tree()) or _player_mate.get("is_wreck")):
		_player_mate = null
	return _player_mate != null


# A wing's common-target focus fire: joins the target the player is shooting at, or what another
# wingman is currently fighting, bypassing own-faction / fellow-partner targets.
func _join_player_fight() -> bool:
	if not (_wing and _ward_is_player()):
		return false
	var target = null
	var controller = _ward.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
	if controller != null and controller.has_method("get_focus"):
		target = controller.get_focus()
	if not _is_valid_wing_target(target):
		target = _wing_shared_target()
	if not _is_valid_wing_target(target):
		return false
	if _current_state == AIState.COMBAT and _target_agent == target:
		return false
	_start_combat(target, false)
	return true


func _is_valid_wing_target(target) -> bool:
	if not _is_live_target(target) or target == agent_script or target == _ward:
		return false
	if str(target.get("faction")) == str(agent_script.faction):
		return false
	var t_ai = target.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if t_ai != null and t_ai.has_method("player_role") and t_ai.player_role() != "":
		return false
	return true


func _wing_shared_target():
	if not is_inside_tree():
		return null
	for ship in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(ship) or ship == agent_script or ship.get("is_wreck"):
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("player_role") and ai.player_role() == "wing" and ai.get_state() == AIState.COMBAT:
			var focus = ai.get_focus()
			if _is_valid_wing_target(focus):
				return focus
	return null


func _wing_in_combat() -> bool:
	if not is_inside_tree():
		return false
	if is_instance_valid(_ward) and _ward.has_method("is_player"):
		var controller = _ward.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME)
		if controller != null and controller.has_method("get_focus") and _is_live_target(controller.get_focus()):
			return true
	for ship in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(ship) or ship == agent_script or ship.get("is_wreck"):
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("player_role") and ai.player_role() == "wing" and ai.get_state() == AIState.COMBAT:
			return true
	return false


# Lives at an outpost: a haven that favours prospectors (its prefer_role).
func is_outpost_guard() -> bool:
	return not _havens.empty() and str(Havens.spec(str(_havens.get("zone_id", ""))).get("prefer_role", "")) == "prospector"


func _drop_ward(silent: bool = false) -> void:
	var was_player: bool = _ward_is_player()
	var was_wing: bool = _wing
	if is_instance_valid(_ward):
		var ai = _ward.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("remove_escort"):
			ai.remove_escort(agent_script)
	if was_player and not silent:
		EventBus.emit_signal("player_interaction_ended", agent_script, "wing" if was_wing else "hire")
	_ward = null
	_wing = false
	_orbiting_ward = false
	_has_patrol_destination = false


# Out of the way of an enemy too strong for it that has not seen it: patrols on the far side of home.
func _keep_clear(threat) -> void:
	var away: Vector3 = agent_script.global_transform.origin - threat.global_transform.origin
	away = away.normalized() if away.length_squared() > 1.0 else Vector3.FORWARD
	var point: Vector3 = agent_script.global_transform.origin + away * Constants.AI_PATROL_RADIUS
	if not _in_play_area(point):
		point = _home_position + away * Constants.AI_PATROL_RADIUS * 0.5
	if threat != _avoided:
		_avoided = threat
		_note("avoided")
	_patrol_destination = point
	_has_patrol_destination = true
	agent_script.command_move_to(point)
	_set_quiet(true)


# Throttles its engines down by its quiet gene (a lower signature: Agent.get_signature) while it
# keeps clear of an enemy that has not seen it; full thrust again otherwise.
func _set_quiet(on: bool) -> void:
	_quiet_now = on and _quiet > 0.0
	var movement = agent_script.get("movement_system")
	if is_instance_valid(movement):
		movement.thrust_throttle = 1.0 - _quiet if _quiet_now else 1.0


# Cruising or flat out (Constants AI_CRUISE_*): relaxed on patrol and on an unhurried way home; flat
# out to fight, flee, chase, salvage or keep by a ward.
func _set_cruise() -> void:
	var nav = agent_script.navigation_system
	if not is_instance_valid(nav):
		return
	var speed: float = cruise_speed() if is_cruising() else INF
	if _current_state == AIState.DEPART and is_trader():
		for mate in get_caravan():  # A caravan keeps together at its slowest one's pace
			if is_instance_valid(mate):  # Kept for CARAVAN_CHECK s: one may be gone since
				speed = min(speed, _cruise_share * max(mate.get_top_speed(), 1.0))
	nav.cruise_speed = speed


# --- Caravans: traders of a faction bound for the same station travel together ---

# The traders of its own faction near it (CARAVAN_RANGE) on their way to the same station, rechecked
# every CARAVAN_CHECK s; [] unless it is a trader on its way.
func get_caravan() -> Array:
	if _caravan_timer > 0.0:
		for mate in _caravan.duplicate():
			if not is_instance_valid(mate):
				_caravan.erase(mate)
		return _caravan
	_caravan_timer = Constants.CARAVAN_CHECK
	_caravan = []
	if _current_state != AIState.DEPART or not is_instance_valid(_station) or not is_trader():
		return _caravan
	var here: Vector3 = agent_script.global_transform.origin
	if has_player_mate():
		if _player_mate.get("is_wreck") or _player_mate.global_transform.origin.distance_to(here) > Constants.CARAVAN_RANGE * 2.5:
			dismiss_player(false)
		elif not _player_mate.get("is_docked") and _player_mate.global_transform.origin.distance_to(here) <= Constants.CARAVAN_RANGE:
			_caravan.append(_player_mate)  # The player at its asking (Interactions): paced as a mate
	for ship in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(ship) or ship == agent_script or ship.get("is_wreck") or ship.get("is_docked") or str(ship.get("faction")) != str(agent_script.faction):
			continue
		if ship.global_transform.origin.distance_to(here) > Constants.CARAVAN_RANGE:
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("bound_for") and ai.bound_for() == _station and ai.is_trader():
			_caravan.append(ship)
	if not _caravan.empty() and not _caravan_noted:
		_caravan_noted = true
		_note("in_caravan")
	return _caravan


# The station it is on its way to (DEPART), or null.
func bound_for() -> Spatial:
	return _station if _current_state == AIState.DEPART and is_instance_valid(_station) else null


# --- Musters: a loaded trader gathers its caravan outside the station it leaves ---
# Undocking loaded, a trader holds just off the undock point (CARAVAN_MUSTER_OFFSET; under the
# station's platforms, where escorts can take it as a docked ship cannot be) for up to CARAVAN_WAIT
# times half its teamwork gene (a loner does not wait), calling its faction's traders: one docked
# there hurries out (CARAVAN_HURRY_DOCK) to join it. As soon as another trader musters by it, they
# all leave together (and travel as a caravan, get_caravan); otherwise it goes when its time is up.
func start_muster(station: Spatial) -> void:
	_muster_left = 0.0
	_muster_at = null
	if is_trader() and agent_script.get_cargo_value() > 0.0 and is_instance_valid(station) and _teamwork > 0.0:
		_muster_left = Constants.CARAVAN_WAIT * _teamwork * 0.5
		_muster_at = station
		_muster_moving = false


func end_muster() -> void:
	_muster_left = 0.0


# The station it musters at now, or null.
func mustering_at() -> Spatial:
	if _muster_left > 0.0 and _current_state == AIState.PATROL and is_instance_valid(_muster_at):
		return _muster_at
	return null


# Traders of its faction mustering at the same station near it.
func muster_mates() -> Array:
	var mates := []
	var here: Vector3 = agent_script.global_transform.origin
	for ship in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(ship) or ship == agent_script or ship.get("is_wreck") or ship.get("is_docked") or str(ship.get("faction")) != str(agent_script.faction):
			continue
		if ship.global_transform.origin.distance_to(here) > Constants.CARAVAN_RANGE:
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("mustering_at") and ai.mustering_at() == _muster_at:
			mates.append(ship)
	return mates


# A trader of its faction musters at `station`: one docked there is called out.
func is_called_out(station: Spatial) -> bool:
	for ship in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(ship) or ship == agent_script or str(ship.get("faction")) != str(agent_script.faction):
			continue
		var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("mustering_at") and ai.mustering_at() == station:
			return true
	return false


# Mustering: true while it holds by its station (the patrol waits); false once the caravan is
# gathered or its time is up.
func _hold_muster() -> bool:
	if mustering_at() == null:
		return false
	if _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		var mates: Array = muster_mates()
		if not mates.empty():
			for mate in mates:
				mate.get_node(Constants.AI_CONTROLLER_NODE_NAME).end_muster()
				mate.get_node(Constants.AI_CONTROLLER_NODE_NAME)._note("mustered")
			end_muster()
			_note("mustered")
			return false
	if not _muster_moving:
		_muster_moving = true
		var out: Vector3 = _muster_at.get_undock_position() - _muster_at.global_transform.origin
		agent_script.command_move_to(_muster_at.get_undock_position() + (out.normalized() if out.length() > 0.1 else Vector3.FORWARD) * Constants.CARAVAN_MUSTER_OFFSET)
	return true


func docked_at() -> Spatial:
	return _station if _current_state == AIState.DOCKED else null


func is_cruising() -> bool:
	if _current_state == AIState.PATROL:
		return get_ward() == null
	if _current_state == AIState.DEPART:
		return float(agent_script.hull) >= Constants.AI_CRUISE_MIN_HULL * max(float(agent_script.hull_max), 1.0)
	return false


func cruise_speed() -> float:
	return _cruise_share * max(agent_script.get_top_speed(), 1.0)


static func is_subcapital(ship) -> bool:
	if not is_instance_valid(ship):
		return false
	var wc = ship.get("weight_class")
	if wc is String and wc != "":
		return wc == Constants.SUBCAPITAL_WEIGHT_CLASS
	var tpl = ship.get("ship_template")
	if tpl == null:
		return false
	return ShipLaws.weight_class(float(tpl.mass) / Constants.LAW_SHIP_REF_MASS) == Constants.SUBCAPITAL_WEIGHT_CLASS


static func _wing_role_of(ship) -> String:
	if not is_instance_valid(ship):
		return ""
	var ai = ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai != null:
		if ai.has_method("is_trader") and ai.is_trader():
			return "trader"
		if ai.has_method("is_prospector") and ai.is_prospector():
			return "prospector"
	if ship.has_method("get_damage_per_second") and ship.get_damage_per_second() > 0.0:
		return "combat"
	return ""


# Nearest live same-faction sub-capital matching this ship's role (combat, trader, prospector),
# if this ship is not itself a sub-capital, not escorting a ward, and not following the player.
func find_subcapital_leader() -> Node:
	if not is_instance_valid(agent_script) or is_subcapital(agent_script) or is_instance_valid(_ward) or _wing or is_instance_valid(_player_mate):
		return null
	var my_role: String = _wing_role_of(agent_script)
	if my_role == "":
		return null
	var tree = get_tree()
	if tree == null:
		return null
	var best: Node = null
	var best_dist: float = INF
	var here: Vector3 = agent_script.global_transform.origin
	for ship in StepCache.group(tree, "subcapital"):
		if not is_instance_valid(ship) or ship == agent_script or ship.get("is_wreck") or ship.get("is_docked"):
			continue
		if str(ship.get("faction")) != str(agent_script.get("faction")):
			continue
		if not is_subcapital(ship) or _wing_role_of(ship) != my_role:
			continue
		var d: float = here.distance_to(ship.global_transform.origin)
		if d < best_dist:
			best_dist = d
			best = ship
	return best


var _subcap_leader: Node = null
var _subcap_leader_due: float = 0.0


# Its group's leader (same-faction role-matched sub-capital first, then Evolution ranks), unless it leads or has none.
func get_leader() -> Node:
	if _teamwork < Constants.AI_FOLLOW_MIN_TEAMWORK:
		return null
	var now: float = GameState.world_time
	if is_instance_valid(_subcap_leader) and not _subcap_leader.get("is_wreck") and not is_instance_valid(_ward) and not _wing and not is_instance_valid(_player_mate):
		if now < _subcap_leader_due:
			return _subcap_leader
	else:
		_subcap_leader = null
	if now >= _subcap_leader_due:
		_subcap_leader = find_subcapital_leader()
		_subcap_leader_due = now + 2.0
		if _subcap_leader != null:
			return _subcap_leader
	if _havens.empty() or agent_script.evo_uid == "":
		return null
	var leader = Evolution.leader_of(agent_script.faction, _havens.zone_id)
	return leader if leader != agent_script else null


# A follower joins the fight its leader is in, as it would go to help any friend under fire.
func _join_leader() -> bool:
	var leader = get_leader()
	if leader == null:
		return false
	var leader_ai = leader.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if leader_ai == null or not leader_ai.has_method("get_state") or leader_ai.get_state() != AIState.COMBAT:
		return false
	var target = leader_ai.get_focus()
	if not _is_live_target(target):
		return false
	_assist(leader, target)
	if not _pending.empty() and _pending.kind == "assist":
		_note("followed")
		return true
	return false


# The ship it is fighting, fleeing from or salvaging, if any.
func get_focus() -> Node:
	return _target_agent if is_instance_valid(_target_agent) else null


# Distance the AI tries to fight at: a cannon's optimal range if it has one with rounds (a gunner
# keeps out of laser reach, its lasers firing when they reach), otherwise the shortest optimal range
# among the weapons that work on the target (and have rounds left), so all of them reach; times its
# range gene. Covering a friend it presses in (AI_COVER_RANGE_SHARE).
func get_engagement_range() -> float:
	if _thinking and not _range_memo.empty() and _range_memo[0] == _target_agent and _range_memo[1] == _covering:
		return _range_memo[2]
	var engagement: float = _engagement_range()
	if _thinking:
		_range_memo = [_target_agent, _covering, engagement]
	return engagement


func _engagement_range() -> float:
	if not is_instance_valid(_tool_controller) or not is_instance_valid(_target_agent):
		return 0.0
	var seen: bool = _tool_controller.sees(_target_agent)
	var engagement: float = _base_engagement_range(seen)
	if engagement <= 0.0:
		return engagement
	if _covering != null:
		return engagement * Constants.AI_COVER_RANGE_SHARE
	return engagement


func _base_engagement_range(seen = null) -> float:
	if not is_instance_valid(_tool_controller) or not is_instance_valid(_target_agent):
		return 0.0
	if seen == null:
		seen = _tool_controller.sees(_target_agent)
	var cannon: int = _tool_controller.find_cannon_for(_target_agent, seen)
	if cannon >= 0:
		return min(_tool_controller.get_tool(cannon).optimal_range * _range_factor, _tool_controller.reach_on(cannon, _target_agent))
	var best: float = INF
	var lock: float = INF
	if not seen:
		return 0.0
	for index in range(_tool_controller.get_tool_count()):
		var tool_template = _tool_controller.get_tool(index)
		if tool_template.tool_type == "harpoon" or not _tool_controller.fits(tool_template, _target_agent):
			continue
		if _tool_controller.has_magazine(index) and _tool_controller.get_ammo(index) <= 0:
			continue
		best = min(best, tool_template.optimal_range)
		lock = min(lock, _tool_controller.reach_on(index, _target_agent))
	return min(best * _range_factor, lock) if best < INF else 0.0


# Thinks every Constants.AI_THINK_INTERVAL (ships staggered), on the time gone since: the commands
# and tool cycles it sets run on by themselves in between, and thinking every step was the second
# costliest part of a physics step.
func _physics_process(delta: float) -> void:
	_think_elapsed += delta
	if _think_elapsed < _think_due:
		return
	_think_due = Constants.AI_THINK_INTERVAL
	FrameProfiler.begin(get_tree(), "ai")
	_thinking = true
	_range_memo = []
	_think(_think_elapsed)
	_thinking = false
	FrameProfiler.end(get_tree(), "ai")
	_think_elapsed = 0.0


func _think(delta: float) -> void:
	_repath_timer = max(0.0, _repath_timer - delta)
	_scan_timer = max(0.0, _scan_timer - delta)
	_scanner_pulse_left = max(0.0, _scanner_pulse_left - delta)
	_scanner_cooldown = max(0.0, _scanner_cooldown - delta)
	_since_hit += delta
	_caravan_timer = max(0.0, _caravan_timer - delta)
	_muster_left = max(0.0, _muster_left - delta)
	_outran_left = max(0.0, _outran_left - delta)
	if _ward_is_player() and not _wing and _current_state != AIState.DISABLED:
		get_ward()  # Enforce drop distance across all states for hired escorts
	for id in _spared.keys():
		_spared[id] -= delta
		if _spared[id] <= 0.0:
			_spared.erase(id)
	if _current_state == AIState.PATROL and is_instance_valid(_beacon) and _route.empty() \
			and agent_script.global_transform.origin.distance_to(_beacon.global_transform.origin) <= max(_beacon.radius, Constants.BEACON_LOITER_RADIUS) + Constants.ROUTE_WAYPOINT_REACHED:
		_loiter_left -= delta
	_tick_decision(delta)
	_set_cruise()
	match _current_state:
		AIState.PATROL:
			_process_patrol()
		AIState.COMBAT:
			_process_combat()
		AIState.FLEE:
			_process_flee()
		AIState.SALVAGE:
			_salvage_time += delta
			_process_salvage()
		AIState.DEPART:
			_process_depart()
		AIState.HESITATE:
			_process_hesitate()
		AIState.DOCKED:
			_process_docked(delta)
		AIState.MINE:
			_process_mine(delta)
	_update_afterburner()


# Lights the afterburner (if fitted) to run, to charge with the lance, to catch a runner or to close
# from far out; keeps its burn gene's share of its power for its weapons, except when running.
func _update_afterburner() -> void:
	if not agent_script.has_method("has_afterburner") or not agent_script.has_afterburner():
		return
	var want := false
	if _quiet_now:
		want = false  # Stalking or running dark: the plume would give it away
	elif _current_state == AIState.FLEE:
		want = true
	elif _current_state == AIState.COMBAT and _is_live_target(_target_agent):
		var distance: float = agent_script.global_transform.origin.distance_to(_target_agent.global_transform.origin)
		want = is_charge_committed() or is_running_from_me(_target_agent) or distance > get_engagement_range() * Constants.AI_AFTERBURNER_CLOSE_FACTOR
		if agent_script.power < agent_script.power_max * _burn_reserve:
			want = false
	agent_script.set_afterburner(want)

func _change_state(new_state: int) -> void:
	if _current_state == new_state:
		return
	_current_state = new_state
	_repath_timer = 0.0
	_orbiting = false
	_salvage_repositioning = false
	_last_chunk_crust = -1.0
	_scanner_pulse_left = 0.0
	if _quiet_now:
		_set_quiet(false)
	_stalking = false
	_dark = false
	var keeps_fighting: bool = new_state == AIState.HESITATE and _resume_state == AIState.COMBAT
	if not keeps_fighting and new_state != AIState.COMBAT:
		_covering = null
	if not keeps_fighting:
		if not _charge_log.empty() and not _charge_log.has("why"):
			_charge_log["why"] = "to_" + str(AIState.keys()[new_state]).to_lower()
		_stop_in_charge()
	if is_instance_valid(_tool_controller) and not keeps_fighting:
		_tool_controller.deactivate_all("state_change")

	match _current_state:
		AIState.IDLE, AIState.DISABLED:
			_pending = {}
			_provoked = false
			_target_agent = null
			_has_patrol_destination = false
			agent_script.command_stop()
			if _current_state == AIState.DISABLED:
				_drop_ward(false)
				dismiss_player(false)
		AIState.PATROL:
			_provoked = false
			_target_agent = null
			_has_patrol_destination = false
			_route = []  # From wherever it is now
			_loiter_left = 0.0
		AIState.COMBAT:
			agent_script.command_approach(_target_agent)
		AIState.FLEE:
			_shooting_back = randf() < _return_fire_level()
			_note("fled")
			if not _shooting_back:
				_note("held_fire")
			_station = _pick_refuge(_target_agent)
			if is_instance_valid(_station):
				_set_trip(_station.get_undock_position())
			else:
				agent_script.command_flee(_target_agent)
		AIState.SALVAGE:
			_salvage_time = 0.0
			agent_script.command_approach(_target_agent)
		AIState.DEPART:
			_provoked = false
			_target_agent = null
			if not _havens.empty():
				_station = _pick_market()
			if is_instance_valid(_station) and not _havens.empty():
				_set_trip(_station.get_undock_position())
			else:
				agent_script.command_move_to(_home_point)
		AIState.DOCKED:
			_pending = {}
			_provoked = false
			_target_agent = null
			agent_script.command_stop()
			dismiss_player(false)  # Arrived: the caravan is over
			if _ward_is_player() and not _wing:
				_drop_ward(false)  # Hired escort fled to dock: contract ends
		AIState.HESITATE:
			if not keeps_fighting:
				agent_script.command_watch(_target_agent)
		AIState.MINE:
			_mine_time = 0.0
			_in_charge = false
	_announce(new_state)


# Says on the radio what it is doing now (Radio; the player reads what NPCs mean), and a ship of a
# faction with distress (FactionTemplate.distress) running from a fight calls a mayday.
func _announce(state: int) -> void:
	match state:
		AIState.COMBAT:
			if is_instance_valid(_target_agent):
				var key: String = "radio.returning_fire"
				if not _provoked:
					var faction_enemy: bool = _target_agent.get("faction") in TemplateDatabase.factions.get(agent_script.faction, {}).get("enemies", [])
					key = "radio.claiming_bounty" if (not faction_enemy and Bounty.is_worth_hunting(agent_script, _target_agent)) else "radio.engaging"
				Radio.say(agent_script, Strings.t(key, [Radio.name_of(_target_agent)]))
		AIState.FLEE:
			if _call_distress():
				return
			if is_instance_valid(_station):
				Radio.say(agent_script, Strings.t("radio.running_for", [Radio.name_of(_station)]))
			else:
				Radio.say(agent_script, Strings.t("radio.running"))
		AIState.DEPART:
			if is_instance_valid(_station) and not _havens.empty():
				Radio.say(agent_script, Strings.t("radio.taking_hold" if agent_script.get_cargo_value() > 0.0 else "radio.heading_in", [Radio.name_of(_station)]))
		AIState.SALVAGE:
			if is_instance_valid(_target_agent) and _target_agent.get("is_wreck"):
				Radio.say(agent_script, work_line(_target_agent))
		AIState.MINE:
			Radio.say(agent_script, work_line(_rock))


# The radio's line for working `target`, named as the HUD names it: "Working a rock." / "Working a
# derelict." (Asteroid.chunk_derelict) to mine; "Recovering a lance." (LooseLance) / "Stripping a
# wreck." / "Stripping ore." / "Stripping derelict alloy." (OreChunk, its derelict flag) to salvage.
static func work_line(target) -> String:
	if not is_instance_valid(target):
		return Strings.t("radio.working_rock")
	if target.is_in_group("loose_lance") or target.has_method("can_be_scooped_by"):
		return Strings.t("radio.recovering_lance")
	if target.get("chunk_derelict") != null:  # A rock
		return Strings.t("radio.working_derelict") if target.chunk_derelict else Strings.t("radio.working_rock")
	if target.get("salvage") is Dictionary and target.get("derelict") != null:  # A chunk broken off one
		return Strings.t("radio.stripping_alloy") if target.derelict else Strings.t("radio.stripping_ore")
	return Strings.t("radio.stripping_wreck")


# A mayday (BeaconNetwork.call_distress), at most every DISTRESS_COOLDOWN s; true if it called one.
func _call_distress() -> bool:
	if not TemplateDatabase.factions.get(agent_script.faction, {}).get("distress", false) or GameState.world_time < _next_distress:
		return false
	var network = BeaconNetwork.of(agent_script)
	if network == null:
		return false
	_next_distress = GameState.world_time + Constants.DISTRESS_COOLDOWN
	var at: Vector3 = agent_script.global_transform.origin
	var near = network.nearest(at)
	var place: String = (" " + Strings.t("radio.near", [near.get_display_name()])) if near != null and near.kind != "distress" else ""
	network.call_distress(agent_script.faction, at, Radio.call_sign(agent_script))
	var by: String = (" " + Strings.t("radio.by", [Radio.name_of(_target_agent)])) if _is_live_target(_target_agent) else ""
	Radio.say(agent_script, Strings.t("radio.mayday", [by, place]), true)
	return true


func _process_patrol() -> void:
	if _hold_muster():
		return
	var is_hired_escort: bool = _ward_is_player() and not _wing
	var is_wingman: bool = _ward_is_player() and _wing
	if _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		if is_hired_escort:
			get_ward()
		elif is_wingman:
			if _join_player_fight():
				return
			var target = scan_for_target()
			if _quiet_now and not is_instance_valid(_threat):
				_set_quiet(false)
			if is_instance_valid(target):
				_set_scanner_active(false)
				_consider("engage", target, desire_against(target), _engage_level())
				return
			if is_instance_valid(_threat) and _pending.empty():
				_keep_clear(_threat)
				return
			if _pending.empty() and not _wing_in_combat():
				var lance = _lance_to_collect()
				if is_instance_valid(lance):
					_target_agent = lance
					_change_state(AIState.SALVAGE)
					return
				var needs_dock: bool = agent_script.hull < agent_script.hull_max * 0.6 or agent_script.get_free_cargo() <= 0 or hold_worth_hauling()
				if needs_dock:
					var st: Spatial = _pick_refuge(null)
					if is_instance_valid(st):
						_visit_station = st
						_station = st
						_change_state(AIState.DEPART)
						return
				var wreck = scan_for_wreck()
				if is_instance_valid(wreck):
					_target_agent = wreck
					_change_state(AIState.SALVAGE)
					return
		else:
			var lance = _lance_to_collect()
			if is_instance_valid(lance):
				_target_agent = lance
				_change_state(AIState.SALVAGE)
				return
			var target = scan_for_target()
			if _quiet_now and not is_instance_valid(_threat):
				_set_quiet(false)
			if _heard_distress():
				return
			if is_instance_valid(target):
				_set_scanner_active(false)
				_consider("engage", target, desire_against(target), _engage_level())
				return
			elif _join_player_fight() or _join_leader():
				return
			elif is_instance_valid(_threat) and _pending.empty():
				_keep_clear(_threat)
				return
			elif _pending.empty() and (get_ward() != null or _take_ward()):
				if _due_home() and not _ward_is_player():
					_drop_ward()
					_change_state(AIState.DEPART)
					return
			elif _pending.empty():
				var wreck = scan_for_wreck()
				var lances_there: bool = is_instance_valid(wreck) and (wreck.recoverable_lances_for(agent_script) > 0 or _recoverable_ammo(wreck) > 0)
				if (is_trader() and has_trade_to_make()) or ((agent_script.get_free_cargo() <= 0 or hold_worth_hauling()) and not lances_there) or _due_home():
					_change_state(AIState.DEPART)
					return
				if is_instance_valid(wreck):
					_target_agent = wreck
					_change_state(AIState.SALVAGE)
					return
				if can_mine():
					var rock = scan_for_rock()
					if is_instance_valid(rock):
						_rock = rock
						_change_state(AIState.MINE)
						return

	if get_ward() != null:  # Keeps by its ward, wherever that goes
		var orbit_radius: float = Constants.AI_FOLLOW_RADIUS if _wing else Constants.ESCORT_RADIUS
		if _repath_timer <= 0.0 or not _orbiting_ward:
			_repath_timer = Constants.AI_REPATH_INTERVAL
			_orbiting_ward = true
			agent_script.command_orbit(_ward, orbit_radius)
		return
	_pulse_scanner()
	var arrival: float = Constants.ROUTE_WAYPOINT_REACHED if not _route.empty() else Constants.AI_PATROL_ARRIVAL_DISTANCE
	if not _has_patrol_destination or _reached(_patrol_destination, arrival):
		_patrol_destination = _pick_patrol_destination()
		_has_patrol_destination = true
		agent_script.command_move_to(_patrol_destination)


func _pulse_scanner() -> void:
	if not is_instance_valid(_tool_controller):
		return
	var power_share: float = agent_script.power / max(agent_script.power_max, 0.001)
	if _quiet_now or is_instance_valid(_threat) or power_share <= 0.35:
		_scanner_pulse_left = 0.0
		_set_scanner_active(false)
		return
	if _scanner_pulse_left > 0.0:
		_set_scanner_active(true)
		return
	if _scanner_cooldown <= 0.0 and power_share > 0.55:
		_scanner_pulse_left = Constants.AI_SCANNER_PULSE_DURATION
		_scanner_cooldown = Constants.AI_SCANNER_PULSE_DURATION + rand_range(Constants.AI_SCANNER_COOLDOWN_MIN, Constants.AI_SCANNER_COOLDOWN_MAX)
		_set_scanner_active(true)
		return
	_set_scanner_active(false)


func _set_scanner_active(on: bool) -> void:
	if not is_instance_valid(_tool_controller):
		return
	for i in range(_tool_controller.get_tool_count()):
		var t = _tool_controller.get_tool(i)
		if t != null and t.tool_type == "scanner":
			if on and not _tool_controller.is_active(i):
				_tool_controller.activate(i, agent_script)
			elif not on and _tool_controller.is_active(i):
				_tool_controller.deactivate(i, "ai")


func _process_combat() -> void:
	if not _is_live_target(_target_agent):
		_change_state(AIState.PATROL)
		return
	if _ward_is_player() and not _wing and is_instance_valid(_ward):
		if agent_script.global_transform.origin.distance_to(_ward.global_transform.origin) > Constants.ESCORT_LEASH_RANGE:
			_change_state(AIState.PATROL)  # Hard leash: hired escort breaks pursuit to stay close to player
			return
	if not agent_script.detects(_target_agent) and (not _provoked or _since_hit > Constants.AI_LOST_CONTACT_GRACE):
		_change_state(AIState.PATROL)  # Lost contact (one that shot it: once it has stopped for a while)
		return
	if not _in_play_area(agent_script.global_transform.origin, 1.1):
		_change_state(AIState.PATROL)  # Chased out of the play area: back to its beacons
		return
	var committed: bool = is_charge_committed()
	if not committed and _should_retreat():
		_change_state(AIState.FLEE)
		return
	# Keep weighing the fight: break off once it stops being worth it.
	if not committed and _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		var desire: float = desire_against(_target_agent)
		if desire < _disengage_level():
			_consider("disengage", _target_agent, desire, _disengage_level())
			return
		if _should_let_go(_target_agent):
			_consider("let_go", _target_agent, chase_margin(_target_agent) * _pursuit_level(), 1.0)
			return

	if _charge(_target_agent):
		_fire_at(_target_agent)
		return
	if can_charge() and is_instance_valid(_tool_controller) and _tool_controller.find_tool_for(_target_agent) < 0:
		_hold_off(_target_agent)  # Only a lance, and charging does not pay now
		return

	var distance: float = agent_script.global_transform.origin.distance_to(_target_agent.global_transform.origin)
	# Close to optimal range, then orbit at it (closing in or easing out to it); re-approach if
	# pushed out. A cannon on holds the nose on its lead meanwhile (MovementSystem.facing).
	var engagement_range: float = get_engagement_range()
	_stalk(distance > engagement_range and not _in_charge)
	if distance > engagement_range * 1.2:
		if _orbiting or _repath_timer <= 0.0:
			_orbiting = false
			_repath_timer = Constants.AI_REPATH_INTERVAL
			agent_script.command_approach(_target_agent)
	elif not _orbiting:
		_orbiting = true
		agent_script.command_orbit(_target_agent, engagement_range)

	_fire_at(_target_agent)


# Closing on a target that has not seen it: throttled down by its quiet gene, no afterburner, until
# it is within its fighting range or the target sees it (Constants AI tactics).
func _stalk(closing: bool) -> void:
	var stalk: bool = closing and not _provoked and _quiet > 0.0 and _target_agent.has_method("detects") and not _target_agent.detects(agent_script)
	if stalk == _stalking:
		return
	_stalking = stalk
	_set_quiet(stalk)
	if stalk:
		_note("stalked")


# Keeps every weapon that works on `target` and reaches it on it; ToolController stops each on its
# own when power runs out.
func _fire_at(target) -> void:
	if not is_instance_valid(_tool_controller):
		return
	if not _tool_controller.sees(target):
		return
	var distance: float = agent_script.global_transform.origin.distance_to(target.global_transform.origin)
	for index in range(_tool_controller.get_tool_count()):
		var tool_template = _tool_controller.get_tool(index)
		if not _tool_controller.fits(tool_template, target):
			continue
		var in_reach: bool = distance <= _tool_controller.reach_on(index, target)
		var enough_power: bool = agent_script.power >= tool_template.power_per_cycle
		if in_reach and enough_power and not _tool_controller.is_active(index):
			_tool_controller.activate(index, target)


func _process_flee() -> void:
	_run_dark()
	if not _havens.empty() or is_instance_valid(_station):
		_process_run_home()
		if _shooting_back and not _dark and _is_live_target(_target_agent):
			_fire_at(_target_agent)  # Running, but shooting back at whatever reaches
		return
	if not _is_live_target(_target_agent):
		_change_state(AIState.PATROL)
		return
	var distance: float = agent_script.global_transform.origin.distance_to(_target_agent.global_transform.origin)
	if distance > Constants.AI_FLEE_DISTANCE or not agent_script.detects(_target_agent):
		_change_state(AIState.PATROL)
		return
	if _repath_timer <= 0.0:
		_repath_timer = Constants.AI_REPATH_INTERVAL
		agent_script.command_flee(_target_agent)
	if _shooting_back and not _dark:
		_fire_at(_target_agent)  # Running, but shooting back at whatever reaches


# Running dark (Constants AI tactics): out of its pursuer's reach, and quiet enough there to drop off
# its sensors, it holds fire and throttles down by its quiet gene; back in reach, it runs flat out.
func _run_dark() -> void:
	var dark := false
	if _quiet > 0.0 and _is_live_target(_target_agent) and _target_agent.has_method("get_sensor_strength"):
		var distance: float = agent_script.global_transform.origin.distance_to(_target_agent.global_transform.origin)
		var their_reach: float = agent_script.lock_range_for(_target_agent, agent_script.weapon_reach_of(_target_agent))
		var hidden_beyond: float = agent_script.get_signature_coasting(1.0 - _quiet) * _target_agent.get_sensor_strength()
		dark = distance > their_reach * Constants.AI_DARK_REACH_MARGIN and distance > hidden_beyond
	if dark == _dark:
		return
	_dark = dark
	_set_quiet(dark)
	if dark:
		_note("went_dark")
		if is_instance_valid(_tool_controller):
			_tool_controller.deactivate_all("dark")


# Close in on a wreck, harpoon it (with every harpoon it has: each strips on its own cycle) and strip
# it until it is empty or the hold is full. Enemies that show up come first.
func _process_salvage() -> void:
	var wreck = _target_agent
	if not (is_instance_valid(wreck) and wreck.is_inside_tree() and wreck.get("is_wreck") and _worth_salvaging(wreck)):
		_change_state(AIState.PATROL)
		return
	if _due_home():
		_change_state(AIState.DEPART)  # Its time is up: home to retire, whatever is left here
		return
	if wreck.has_method("has_crust") and wreck.has_crust():
		var crust_val = wreck.get("crust")
		if crust_val != null:
			var crust_hp: float = float(crust_val)
			if _last_chunk_crust >= 0.0 and crust_hp < _last_chunk_crust:
				_salvage_time = 0.0
			_last_chunk_crust = crust_hp
	if _salvage_time > Constants.AI_SALVAGE_GIVE_UP:
		_given_up[wreck.get_instance_id()] = true  # Nothing off it for a while (out of reach, wedged in a rock)
		_note("gave_up")
		_change_state(AIState.PATROL)
		return
	if _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		var enemy = scan_for_target() if not _collecting_lances(wreck) else null
		if is_instance_valid(enemy) and not _busy_mining_past(enemy):
			_consider("engage", enemy, desire_against(enemy), _engage_level())
			return
	if wreck.is_in_group("loose_lance") and wreck.can_be_scooped_by(agent_script):
		return  # Scooped up at its next check
	if wreck.has_method("is_ready_to_strip") and not wreck.is_ready_to_strip():
		_work_chunk(wreck)
		return
	var index: int = _tool_controller.find_tool_for(wreck) if is_instance_valid(_tool_controller) else -1
	if index < 0:
		if not agent_script.detects(wreck):
			_change_state(AIState.PATROL)
		elif is_instance_valid(agent_script.navigation_system) and agent_script.navigation_system.get_current_command_type() == NavigationSystem.CommandType.STOPPING:
			agent_script.command_approach(wreck)
		return  # No harpoon fitted (a loose lance it scoops up as it gets there), or not seen yet: keep closing in
	var harpoon_range: float = _tool_controller.get_tool(index).optimal_range
	if not wreck.is_in_group("loose_lance") and _tool_controller.rock_in_the_way(wreck):
		for harpoon in range(_tool_controller.get_tool_count()):
			if _tool_controller.get_tool(harpoon).tool_type == "harpoon" and _tool_controller.is_active(harpoon):
				_tool_controller.deactivate(harpoon, "blocked")
		if not _salvage_repositioning or _repath_timer <= 0.0:
			_salvage_repositioning = true
			_orbiting = false
			_repath_timer = Constants.AI_REPATH_INTERVAL
			agent_script.command_orbit(wreck, min(harpoon_range * 0.6, 180.0))
		return
	if _salvage_repositioning:
		_salvage_repositioning = false
		_orbiting = false
		agent_script.command_approach(wreck)
	var distance: float = agent_script.global_transform.origin.distance_to(wreck.global_transform.origin)
	var has_active_harpoon := false
	for harpoon in range(_tool_controller.get_tool_count()):
		if _tool_controller.get_tool(harpoon).tool_type != "harpoon":
			continue
		if not _tool_controller.is_active(harpoon) and _tool_controller.can_target(_tool_controller.get_tool(harpoon), wreck):
			_tool_controller.activate(harpoon, wreck)  # Launches once in reach
		if _tool_controller.is_active(harpoon):
			has_active_harpoon = true
	if wreck.is_in_group("loose_lance") and not has_active_harpoon:
		if _orbiting:
			_orbiting = false
			agent_script.command_approach(wreck)
	elif distance <= harpoon_range * 0.8 and not _orbiting:
		_orbiting = true  # Here: in reach; stop and let the tether reel it in
		agent_script.command_stop()
	elif distance > harpoon_range * 0.85 and _orbiting:
		_orbiting = false
		agent_script.command_approach(wreck)


func _harpoon_range() -> float:
	if not is_instance_valid(_tool_controller):
		return 0.0
	for index in range(_tool_controller.get_tool_count()):
		var tool_template = _tool_controller.get_tool(index)
		if tool_template != null and tool_template.tool_type == "harpoon":
			return float(tool_template.optimal_range)
	return 0.0


# An ore chunk not ready for the harpoon: burns its crust off from within its laser's reach, then
# closes to harpoon range while the hot slag cools (Constants MINING).
func _work_chunk(chunk) -> void:
	var laser: int = _mining_laser() if is_instance_valid(_tool_controller) else -1
	if laser < 0:
		_change_state(AIState.PATROL)
		return
	var reach: float = _tool_controller.get_tool(laser).optimal_range
	var distance: float = agent_script.global_transform.origin.distance_to(chunk.global_transform.origin)
	if chunk.has_crust():
		if _tool_controller.rock_in_the_way(chunk):
			if _tool_controller.is_active(laser):
				_tool_controller.deactivate(laser, "blocked")
			if not _salvage_repositioning or _repath_timer <= 0.0:
				_salvage_repositioning = true
				_orbiting = false
				_repath_timer = Constants.AI_REPATH_INTERVAL
				agent_script.command_orbit(chunk, min(reach * 0.6, 200.0))
			return
		if _salvage_repositioning:
			_salvage_repositioning = false
			_orbiting = false
			agent_script.command_approach(chunk)
		if distance <= reach * 0.8 and not _orbiting:
			_orbiting = true
			agent_script.command_stop()
		elif distance > reach and _orbiting:
			_orbiting = false
			agent_script.command_approach(chunk)
		if not _tool_controller.is_active(laser):
			_tool_controller.activate(laser, chunk)  # Fires once in reach
	else:
		_last_chunk_crust = -1.0
		if _tool_controller.is_active(laser):
			_tool_controller.deactivate(laser, "bared")
			_salvage_time = 0.0
		var close_range: float = _harpoon_range()
		if close_range <= 0.0:
			close_range = reach
		if _salvage_repositioning:
			_salvage_repositioning = false
			_orbiting = false
			agent_script.command_approach(chunk)
		if distance <= close_range * 0.75 and not _orbiting:
			_orbiting = true
			agent_script.command_stop()
		elif distance > close_range * 0.85 and _orbiting:
			_orbiting = false
			agent_script.command_approach(chunk)


# Making up its mind about _target_agent (the decision in _pending, resolved by _tick_decision).
# Wavering over breaking off a fight: keeps fighting, and drops the thought if the fight turns back.
func _process_hesitate() -> void:
	if _pending.empty() or not _is_live_target(_target_agent):
		_pending = {}
		_resume()
		return
	if _resume_state != AIState.COMBAT:
		return  # Watching it (command_watch), holding fire
	if _is_live_target(_resume_target):
		_fire_at(_resume_target)
	if _pending.kind == "disengage" and _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		if desire_against(_target_agent) >= _disengage_level():
			_pending = {}
			_resume()  # The fight turned back: keep at it
	elif _pending.kind == "let_go" and _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		if not _should_let_go(_target_agent):
			_pending = {}
			_resume()  # It turned round, or slowed: keep at it


# Back to what it was doing before it hesitated (patrol, if that is over).
func _resume() -> void:
	var state: int = _resume_state
	var target = _resume_target
	_resume_target = null
	if state == AIState.COMBAT and not _is_live_target(target):
		state = AIState.PATROL
	if state == AIState.SALVAGE and not (is_instance_valid(target) and target.is_inside_tree() and target.get("is_wreck")):
		state = AIState.PATROL
	if state == AIState.IDLE:
		state = AIState.PATROL
	_target_agent = target
	var provoked: bool = _provoked
	_current_state = AIState.IDLE  # Re-enter, so the state's command starts again
	_change_state(state)
	if state == AIState.COMBAT:
		_provoked = provoked


# A traveller whose time in the sector is up (Traffic): out through `point` and away.
func leave_toward(point: Vector3) -> void:
	_home_point = point
	_visit_station = null
	_depart_after_dock = false
	_change_state(AIState.DEPART)


# A traveller visits `station` and docks there before departing out through `exit_point`.
func visit_station_then_leave(station: Spatial, exit_point: Vector3) -> void:
	_home_point = exit_point
	_visit_station = station
	_depart_after_dock = true
	_change_state(AIState.DEPART)


func is_leaving() -> bool:
	return _current_state == AIState.DEPART or _depart_after_dock


# Full hold: fly back to where it came from and leave the sector with the loot.
func _process_depart() -> void:
	if not _havens.empty():
		_process_run_home()
		return
	if is_instance_valid(_visit_station):
		var dock_point: Vector3 = _visit_station.get_undock_position()
		if agent_script.global_transform.origin.distance_to(dock_point) <= Constants.HAVEN_DOCK_DISTANCE:
			var st: Spatial = _visit_station
			_visit_station = null
			_dock(st, false)
			_dock_timer = Constants.HAVEN_DOCK_TIME
			return
		if _trip.empty() or _trip.back() != dock_point:
			_set_trip(dock_point)
		elif _trip.size() > 1 and agent_script.global_transform.origin.distance_to(_trip[0]) <= Constants.ROUTE_WAYPOINT_REACHED:
			_trip.pop_front()
			agent_script.command_move_to(_trip[0])
		elif _repath_timer <= 0.0:
			_repath_timer = Constants.AI_REPATH_INTERVAL * 4.0
			agent_script.command_move_to(_trip[0])
		return
	if agent_script.global_transform.origin.distance_to(_home_point) <= Constants.AI_DEPART_ARRIVAL_DISTANCE:
		_change_state(AIState.IDLE)
		agent_script.despawn()
		return
	if _repath_timer <= 0.0:
		_repath_timer = Constants.AI_REPATH_INTERVAL * 4.0
		agent_script.command_move_to(_home_point)


# --- Charging (kinetic lance) ---

func can_charge() -> bool:
	return agent_script.has_method("get_lance_nails") and agent_script.get_lance_nails() > 0 \
		and agent_script.get_top_speed() >= Constants.LANCE_CATCH_SPEED


# A target running from it that it cannot outpace by strike speed (Agent.outruns_charge).
func outruns_charge(target) -> bool:
	return agent_script.outruns_charge(target)


# Charges `target` if it can and it pays (charge_worth: weighed as it starts and again between passes);
# true while it does. Out of lances, against a runner too fast to strike (even mid-charge: running,
# it never turns to fight), or when a charge no longer pays, it stops, and the fight goes on with
# its other weapons (a lancer without any hangs back: _hold_off). A ship that outran a charge is not
# charged again for AI_CHARGE_OUTRUN_WAIT s unless it comes at the lancer (a kiter, just under
# runner speed for a moment, drew one charge after another, era 65).
func _charge(target) -> bool:
	var weigh: bool = not _in_charge or _running_up()
	var why := ""
	if not can_charge():
		why = "spent"
	elif outruns_charge(target):
		why = "outrun"
	elif not _in_charge and _waits_out(target):
		return false
	elif weigh and not charge_worth(target, Constants.AI_CHARGE_BREAK_MARGIN if _in_charge else 1.0):
		why = "not_worth"
	if why != "":
		if why == "outrun" and _in_charge:
			_outran_by = target
			_outran_left = Constants.AI_CHARGE_OUTRUN_WAIT
		if _in_charge:
			if not _charge_log.empty():
				_charge_log["why"] = why
			_stop_in_charge()
			_orbiting = false
			_repath_timer = 0.0
		return false
	if not _in_charge:
		_in_charge = true
		agent_script.set_lances_armed(true)
		agent_script.command_charge(target)
		_begin_charge_log(target)
	return true


# Whether it still holds off charging `target`, which outran its last charge (_charge): until the wait
# is up, or the target turns to come at it.
func _waits_out(target) -> bool:
	if _outran_left <= 0.0 or target != _outran_by or not (is_instance_valid(target) and target is RigidBody):
		return false
	var toward: Vector3 = agent_script.global_transform.origin - target.global_transform.origin
	return toward.length() < 0.001 or target.linear_velocity.dot(toward.normalized()) <= 0.0


# Each charge at a ship, for checking the cost it was started on (charge_outlook) against what it
# cost (Evolution.log_charge, an EVO CHARGE line): the predicted loss per pass, the hull lost, throws
# and hits, whether the target was on its ward, how it ended.
func _begin_charge_log(target) -> void:
	_charge_log = {}
	if _havens.empty() or not (target is RigidBody and target.get("is_wreck") == false):
		return
	var focus = null
	var ai = target.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai != null and ai.has_method("get_focus"):
		focus = ai.get_focus()
	_charge_log = {"pred": float(_last_outlook.get("cost", 0.0)), "strike": float(_last_outlook.get("strike", 0.0)),
		"distracted": int(_last_outlook.get("distracted", 0)), "hull": float(agent_script.hull), "hull_max": float(agent_script.hull_max),
		"throws": agent_script.get_lance_throws(), "hits": 0, "ward": is_instance_valid(_ward) and focus == _ward,
		"on_me": focus == agent_script, "target_hull": float(target.hull), "target": target}


func _end_charge_log() -> void:
	if _charge_log.empty():
		return
	var entry: Dictionary = _charge_log
	_charge_log = {}
	var target = entry.target
	var killed: bool = not is_instance_valid(target) or target.get("is_wreck") != false
	Evolution.log_charge(str(agent_script.evo_uid), {
		"pred": entry.pred, "lost": entry.hull - max(float(agent_script.hull), 0.0), "hull": entry.hull, "hull_max": entry.hull_max,
		"throws": agent_script.get_lance_throws() - int(entry.throws), "hits": int(entry.hits), "ward": entry.ward, "on_me": entry.on_me,
		"distracted": entry.distracted, "killed": killed, "died": float(agent_script.hull) <= 0.0 or _current_state == AIState.DISABLED,
		"why": str(entry.get("why", "other")),
		"dealt": entry.target_hull - (max(float(target.hull), 0.0) if is_instance_valid(target) and target.get("hull") != null else 0.0)})


# Charging (not running up) within AI_CHARGE_NO_RETURN of the target: a charge that far in is seen
# through, since breaking off would only give the target a free shot at its back; further out it
# may still break off (its retreat level), and it reconsiders while it runs up for the next.
func is_charge_committed() -> bool:
	if not _in_charge or not _is_live_target(_target_agent) or _running_up():
		return false
	return agent_script.global_transform.origin.distance_to(_target_agent.global_transform.origin) < Constants.AI_CHARGE_NO_RETURN


func _running_up() -> bool:
	var nav = agent_script.navigation_system
	return not is_instance_valid(nav) or nav._current_command.get("running_up", true)


# Whether a charge at `target` pays (Agent.charge_outlook, Constants AI_CHARGE_*): the hull it would lose
# keeps it above its retreat level, or a throw would finish the target and the loss would not finish
# it. `margin`: a charge under way goes on until the loss is BREAK_MARGIN times what it can spare
# (re-weighed every tick of the run-up, a loss near the line started and stopped it each second). A rock, a wreck or a chunk always does (nothing shoots back).
func charge_worth(target, margin: float = 1.0) -> bool:
	if not (target is RigidBody and target.get("is_wreck") == false):
		return true
	var outlook: Dictionary = agent_script.charge_outlook(target)
	_last_outlook = outlook
	var hull: float = float(agent_script.hull)
	if outlook.strike >= float(target.get("hull") if target.get("hull") != null else INF):
		return outlook.cost < hull
	return outlook.cost < (hull - _retreat_level() * float(agent_script.hull_max)) * margin


# A lancer whose charge does not pay and that has no other weapon on `target`: waits outside the
# reach of the target's guns (AI_CHARGE_HOLD_OFF), for its friends to wear it down.
func _hold_off(target) -> void:
	if _repath_timer > 0.0:
		return
	_repath_timer = Constants.AI_REPATH_INTERVAL * 2.0
	_orbiting = false
	var away: Vector3 = agent_script.global_transform.origin - target.global_transform.origin
	away = away.normalized() if away.length_squared() > 1.0 else Vector3.BACK
	var reach: float = max(agent_script.weapon_reach_of(target), Constants.LANCE_RELEASE_RANGE)
	agent_script.command_move_to(target.global_transform.origin + away * reach * Constants.AI_CHARGE_HOLD_OFF)


func _stop_in_charge() -> void:
	_end_charge_log()
	_in_charge = false
	if is_instance_valid(agent_script) and agent_script.has_method("set_lances_armed"):
		agent_script.set_lances_armed(false)


func _on_lance_recovered(_index) -> void:
	_salvage_time = 0.0
	_note("lance_recovered")


func _on_salvage_stripped(_index, _commodities) -> void:
	_salvage_time = 0.0


func _on_ammo_recovered(_index, _rounds) -> void:
	_salvage_time = 0.0
	_note("ammo_recovered")


func _on_lance_struck(target, _damage) -> void:
	_note("lance_hit")
	if not _charge_log.empty() and target == _charge_log.target:
		_charge_log.hits += 1
	if _current_state == AIState.MINE and is_instance_valid(target) and target.is_in_group("ore_chunk"):
		_note("mined")
		_target_agent = target  # Its chunk, with its lance in it: harpoon it home
		_change_state(AIState.SALVAGE)


func _on_lance_glanced(_target, reason) -> void:
	if str(reason) == "missed":
		_note("lance_missed")
	else:
		_note("glance_slow" if str(reason).begins_with("too slow") else "glance_angle")


# --- Mining (prospect gene; Constants MINING) ---

# A prospector (prospect gene) mining, working ore or a loose lance, or hauling home: it minds its
# work (Constants AI block): it takes on no enemy out of its weapons' reach, helps no friend, and runs
# home when attacked.
func is_mining_work() -> bool:
	if _prospect < 0.5:
		return false
	if _current_state in [AIState.MINE, AIState.DEPART]:
		return true
	return _current_state == AIState.SALVAGE and is_instance_valid(_target_agent) \
			and (_target_agent.is_in_group("ore_chunk") or _target_agent.is_in_group("loose_lance"))


# An enemy a prospector at work leaves be: out of reach of all its weapons.
func _busy_mining_past(enemy) -> bool:
	if not is_mining_work() or not is_instance_valid(_tool_controller):
		return false
	var reach := 0.0
	var seen: bool = _tool_controller.sees(enemy)
	for index in range(_tool_controller.get_tool_count()):
		if seen and _tool_controller.fits(_tool_controller.get_tool(index), enemy):
			reach = max(reach, _tool_controller.get_tool(index).get_max_range())
	return agent_script.global_transform.origin.distance_to(enemy.global_transform.origin) > reach


func can_mine() -> bool:
	return is_prospector() and can_charge() and agent_script.get_free_cargo() > 0


# A trader by its job override or genes and kit: explicit job_override wins; otherwise the
# trade gene, no harpoon and no lance (Genome role "trader").
func is_trader() -> bool:
	if not is_instance_valid(_tool_controller):
		return false
	if _havens.empty():
		return _job_override == "trade" and Havens.trades(str(agent_script.faction))
	if _job_override != "":
		return _job_override == "trade" and Havens.trades(str(agent_script.faction))
	if _trade < 0.5:
		return false
	return not _has_harpoon() and agent_script.get_lances().empty() and Havens.trades(str(agent_script.faction))


# A trader has somewhere to go: a hold to sell, or a station (not the one it has just left) with a
# trade that pays (Market.best_trade). Otherwise it patrols like anyone, rather than dock and undock.
func has_trade_to_make() -> bool:
	if agent_script.get_cargo_value() > 0.0:
		return true
	for station in _havens.get("stations", []):
		if is_instance_valid(station) and station != _last_dock and not Market.best_trade(str(station.get("location_id")), str(agent_script.faction)).empty():
			return true
	return false


# A miner by its job override or genes and kit, whether or not its hold has room or lances remain.
func is_prospector() -> bool:
	if _job_override != "" and _job_override != "mine":
		return false
	if not is_instance_valid(_tool_controller) or not (agent_script.has_method("get_lances") and not agent_script.get_lances().empty()):
		return false
	if _job_override == "mine":
		return _mining_laser() >= 0 and _has_harpoon()
	if _prospect < 0.5:
		return false
	return _mining_laser() >= 0 and _has_harpoon()


# Whether this ship is a worker (miner, trader, scavenger, or unarmed non-combat ship).
func is_worker() -> bool:
	if _job_override != "":
		return _job_override in WORKER_JOBS
	if is_prospector() or is_trader():
		return true
	var default_role: String = _ship_default_role()
	if default_role in WORKER_JOBS:
		return true
	if default_role in COMBAT_JOBS:
		return false
	return agent_script.get_damage_per_second() <= 0.0


func _mining_laser() -> int:
	for index in range(_tool_controller.get_tool_count()):
		if _tool_controller.get_tool(index).tool_type == "laser":
			return index
	return -1


func _has_harpoon() -> bool:
	for index in range(_tool_controller.get_tool_count()):
		if _tool_controller.get_tool(index).tool_type == "harpoon":
			return true
	return false


# The nearest detected rock in its play area with ore left, that it has not given up on.
func scan_for_rock() -> Spatial:
	var best: Spatial = null
	var best_distance: float = Constants.AI_MINE_SEARCH_RANGE
	var own_pos: Vector3 = agent_script.global_transform.origin
	var network = BeaconNetwork.of(agent_script)
	for rock in StepCache.group(get_tree(), "mineable"):
		if not is_instance_valid(rock):
			continue
		if _given_up.has(rock.get_instance_id()) or rock.get_deposit() <= 0 or not _in_play_area(rock.global_transform.origin) or not agent_script.detects(rock):
			continue
		var distance: float = own_pos.distance_to(rock.global_transform.origin) * _rock_danger(network, rock.global_transform.origin)
		if distance < best_distance:
			best = rock
			best_distance = distance
	return best


# How much further a rock seems for the danger round it, as its caution gene weighs it: the heat
# (fights lately) at the nearest beacon makes it further, its own faction's picket nearby nearer
# (Constants AI_MINE_HEAT_WEIGHT, AI_MINE_PICKET_PULL). 1.0 with no network.
func _rock_danger(network, point: Vector3) -> float:
	if network == null:
		return 1.0
	var beacon = network.nearest(point, Constants.BEACON_HEAT_RADIUS)
	if beacon == null:
		return 1.0
	var factor: float = 1.0 + _caution * Constants.AI_MINE_HEAT_WEIGHT * float(beacon.heat)
	if beacon.kind == "patrol" and beacon.faction == str(agent_script.faction):
		factor *= Constants.AI_MINE_PICKET_PULL
	return factor


# Throws a lance into the rock (command_charge holds it off the face); the strike (_on_lance_struck)
# sends it after the biggest chunk, and the rest are picked up as wrecks. Enemies that show up come
# first.
func _process_mine(delta: float) -> void:
	_mine_time += delta
	if _due_home():
		_change_state(AIState.DEPART)
		return
	if not (is_instance_valid(_rock) and _rock.get_deposit() > 0 and can_mine()) or _mine_time > Constants.AI_MINE_GIVE_UP:
		if is_instance_valid(_rock) and _mine_time > Constants.AI_MINE_GIVE_UP:
			_given_up[_rock.get_instance_id()] = true
		_rock = null
		_change_state(AIState.PATROL)
		return
	if _scan_timer <= 0.0:
		_scan_timer = Constants.AI_SCAN_INTERVAL
		var enemy = scan_for_target()
		if is_instance_valid(enemy) and not _busy_mining_past(enemy):
			_consider("engage", enemy, desire_against(enemy), _engage_level())
			return
	_charge(_rock)


# --- Runners: chase or let go ---

# Whether `body` is running from this ship: moving away from it at over AI_RUNNER_SPEED_SHARE of its
# top speed (what the player sees too: a ship turning tail).
func is_running_from_me(body) -> bool:
	var away: Vector3 = body.global_transform.origin - agent_script.global_transform.origin
	if away.length() < 0.001:
		return false
	return body.linear_velocity.dot(away.normalized()) > Constants.AI_RUNNER_SPEED_SHARE * max(body.get_top_speed(), 1.0)


# A runner's time to safety over the time this ship needs to get it in reach: over 1 it gets caught,
# under 1 it gets away; INF while in reach.
func chase_margin(body) -> float:
	var own_pos: Vector3 = agent_script.global_transform.origin
	var target_pos: Vector3 = body.global_transform.origin
	var index: int = _tool_controller.find_tool_for(body) if is_instance_valid(_tool_controller) else -1
	var reach: float = _tool_controller.get_tool(index).get_max_range() if index >= 0 else 0.0
	var gap: float = own_pos.distance_to(target_pos) - reach
	if gap <= 0.0:
		return INF
	var runner_speed: float = max(body.get_top_speed(), body.linear_velocity.length())
	var closing: float = agent_script.get_top_speed() - runner_speed
	if closing <= 0.0:
		return 0.0
	# Safe: docked at a welcoming station (a haven NPC), otherwise once it has fled AI_FLEE_DISTANCE
	var safe_distance: float = max(0.0, Constants.AI_FLEE_DISTANCE - own_pos.distance_to(target_pos))
	if not _havens.empty():
		safe_distance = INF
		for station in _havens.get("refuges", {}).get(body.get("faction"), []):
			if is_instance_valid(station):
				safe_distance = min(safe_distance, target_pos.distance_to(station.get_undock_position()))
	return (safe_distance / max(runner_speed, 1.0)) / (gap / closing)


# Breaks off from a runner it reckons it cannot catch, or one it lets go (a mercy roll, once per run)
# because it is not shooting back.
func _should_let_go(body) -> bool:
	if not (_is_live_target(body) and is_running_from_me(body)):
		_runner_judged = false
		return false
	var shooting_back: bool = _since_hit < Constants.AI_RETURN_FIRE_WINDOW
	if not _runner_judged:
		_runner_judged = true
		_letting_go = randf() < _mercy_level()
	if _letting_go and not shooting_back:
		return true
	return chase_margin(body) * _pursuit_level() < 1.0


func is_sparing(body) -> bool:
	return is_instance_valid(body) and _spared.has(body.get_instance_id())


# --- Havens: stations, docking, staying in the play area ---

# Heading for _station (fleeing or hauling): docks on arrival.
func _process_run_home() -> void:
	if not is_instance_valid(_station):
		_station = _pick_refuge(_target_agent)
	if not is_instance_valid(_station):
		_change_state(AIState.PATROL)
		return
	var dock_point: Vector3 = _station.get_undock_position()
	if agent_script.global_transform.origin.distance_to(dock_point) <= Constants.HAVEN_DOCK_DISTANCE:
		if _current_state == AIState.FLEE:
			_note("escaped")
		_dock(_station, not _havens.empty())
		return
	if _trip.empty() or _trip.back() != dock_point:
		_set_trip(dock_point)
	elif _trip.size() > 1 and agent_script.global_transform.origin.distance_to(_trip[0]) <= Constants.ROUTE_WAYPOINT_REACHED:
		_trip.pop_front()
		agent_script.command_move_to(_trip[0])
	elif _repath_timer <= 0.0:
		_repath_timer = Constants.AI_REPATH_INTERVAL * 4.0
		var network = BeaconNetwork.of(agent_script)
		if network != null and network.blocked(agent_script.global_transform.origin, _trip[0]):
			_set_trip(dock_point)  # A planet in the way of this leg (pushed off course): a new way round
		else:
			agent_script.command_move_to(_trip[0])


# Into the station: out of the world until it undocks. `service`: sells the hold and repairs (it
# arrived; a ship spawned docked has nothing to sell). An old ship retires there instead.
func _dock(station: Spatial, service: bool) -> void:
	_station = station
	_last_dock = station
	_caravan_noted = false
	agent_script.dock_at(station)
	_change_state(AIState.DOCKED)
	_dock_timer = Constants.HAVEN_DOCK_TIME + (0.0 if service else randf() * Constants.HAVEN_SPAWN_UNDOCK_SPREAD)  # Spawned docked: they leave one by one
	if service and Evolution.on_docked(agent_script, str(station.get("location_id"))):
		agent_script.despawn()  # Retired: its record is in the log
		return
	if not service and _havens.empty():
		var loc_id: String = str(station.get("location_id"))
		var sale: Dictionary = Market.hold_value(agent_script, loc_id)
		var sold_value: int = int(sale.value)
		if sold_value > 0:
			for commodity_id in sale.sold:
				agent_script.remove_cargo(commodity_id, int(agent_script.cargo.get(commodity_id, 0)))
			if agent_script.get("wallet") != null:
				agent_script.wallet += sold_value
			Wages.pay_escorts(agent_script, sold_value)
			if player_role() == "wing":
				Wages.pay_wing_member_income(agent_script, sold_value)
		if Havens.offers(loc_id, "repair") and agent_script.has_method("repair_hull"):
			agent_script.repair_hull()
	if is_trader() and (service or agent_script.get_cargo_value() <= 0.0):
		Evolution.trade_buy(agent_script, str(station.get("location_id")))  # Its next cargo, where it pays (born here: its first)


# Undocks once its dock time is up and no enemy waits outside (Constants HAVEN_UNDOCK_CLEAR_RADIUS),
# or once it has waited HAVEN_DOCK_MAX_WAIT s more for one to leave.
func _process_docked(delta: float) -> void:
	_dock_timer -= delta
	if _dock_timer > Constants.CARAVAN_HURRY_DOCK and is_trader() and is_called_out(_station):
		_dock_timer = Constants.CARAVAN_HURRY_DOCK  # A caravan gathers outside: out to join it
	if _dock_timer > 0.0:
		return
	if _dock_timer > -Constants.HAVEN_DOCK_MAX_WAIT and is_station_watched():
		return
	agent_script.undock()
	if _ward_is_player() and _wing:
		_depart_after_dock = false
		_change_state(AIState.PATROL)
		return
	if _depart_after_dock:
		_depart_after_dock = false
		_change_state(AIState.DEPART)
		return
	_change_state(AIState.PATROL)
	start_muster(_station)


# An enemy waits near its station's undock point: undocking would only send it running back in.
func is_station_watched() -> bool:
	if not is_instance_valid(_station):
		return false
	var station_pos: Vector3 = _station.get_undock_position()
	for body in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(body):
			continue
		if body != agent_script and _is_live_target(body) and agent_script.is_enemy_of(body) \
				and body.global_transform.origin.distance_to(station_pos) <= Constants.HAVEN_UNDOCK_CLEAR_RADIUS:
			return true
	return false


# Its own station to run to: near itself and away from the threat (if any).
func _pick_refuge(threat) -> Spatial:
	var candidates: Array = []
	if not _havens.empty():
		candidates = _havens.get("stations", [])
	elif is_inside_tree():
		var own_faction: String = str(agent_script.faction)
		for station in get_tree().get_nodes_in_group("faction_station"):
			if not (is_instance_valid(station) and station.has_method("get_undock_position")):
				continue
			if is_instance_valid(GlobalRefs.current_zone) and not GlobalRefs.current_zone.is_a_parent_of(station):
				continue
			var st_faction: String = str(station.get("faction"))
			if st_faction == own_faction or Havens.welcome_at(own_faction, st_faction, TemplateDatabase.factions):
				candidates.append(station)
	var best: Spatial = null
	var best_score: float = INF
	var own_pos: Vector3 = agent_script.global_transform.origin
	for station in candidates:
		if not is_instance_valid(station):
			continue
		var score: float = own_pos.distance_to(station.global_transform.origin)
		if is_instance_valid(threat):
			score -= 0.5 * threat.global_transform.origin.distance_to(station.global_transform.origin)
		if score < best_score:
			best = station
			best_score = score
	return best


# Within its sector's play area (its layout's play_radius, times `slack`) or not a haven NPC.
func _in_play_area(point: Vector3, slack: float = 1.0) -> bool:
	return _havens.empty() or point.distance_to(_havens.get("centre", point)) <= float(_havens.get("radius", INF)) * slack


# The way to `point` (BeaconNetwork.route: round hazards and hot spots as its caution goes; straight
# without a network), and off along it.
func _set_trip(point: Vector3) -> void:
	var network = BeaconNetwork.of(agent_script)
	_trip = network.route(agent_script.global_transform.origin, point, max(agent_script.get_top_speed(), 1.0), _caution, agent_script.hull_max) if network != null else [point]
	_repath_timer = Constants.AI_REPATH_INTERVAL * 4.0
	agent_script.command_move_to(_trip[0])


# Where a trader with an empty hold goes to buy: the welcoming station whose best trade (Market.best_trade:
# margin per unit) is best against the way there; not the one it has just left (nothing there to buy).
func _pick_supplier(network) -> Spatial:
	var planned: Dictionary = network.plan(agent_script.global_transform.origin, max(agent_script.get_top_speed(), 1.0), _caution, agent_script.hull_max)
	var best: Spatial = null
	var best_score := 0.0
	for station in _havens.get("stations", []):
		if not is_instance_valid(station) or station == _last_dock:
			continue
		var index: int = -1
		for i in range(network.beacons.size()):
			if network.beacons[i].haven == station:
				index = i
		var cost: float = planned.cost[index] if index >= 0 else INF
		var trade: Dictionary = Market.best_trade(str(station.get("location_id")), str(agent_script.faction))
		var score: float = float(trade.get("margin", 0.0)) / (cost + Constants.AI_MARKET_FILL_TIME)
		if score > best_score:
			best = station
			best_score = score
	return best


# Where to sell the hold: the welcoming station that pays most for it against the whole round (there
# and back, route cost: danger counts as time, and AI_MARKET_FILL_TIME to fill the hold again), so a
# far market that pays well can beat a near one; the nearest refuge if none buys any of it.
func _pick_market() -> Spatial:
	var network = BeaconNetwork.of(agent_script)
	if network != null and is_trader() and agent_script.get_cargo_value() <= 0.0 and not _due_home():
		var supplier: Spatial = _pick_supplier(network)
		if supplier != null:
			return supplier
	if network == null or agent_script.get_cargo_value() <= 0.0:
		return _pick_refuge(null)
	var planned: Dictionary = network.plan(agent_script.global_transform.origin, max(agent_script.get_top_speed(), 1.0), _caution, agent_script.hull_max)
	var best: Spatial = null
	var best_score := 0.0
	var trader: bool = is_trader()
	for station in _havens.get("stations", []):
		if not is_instance_valid(station) or (trader and station == _last_dock):
			continue  # A trader sells elsewhere than where it bought
		var index: int = -1
		for i in range(network.beacons.size()):
			if network.beacons[i].haven == station:
				index = i
		var cost: float = planned.cost[index] if index >= 0 else INF
		var score: float = float(Market.hold_value(agent_script, str(station.get("location_id"))).value) / (2.0 * cost + Constants.AI_MARKET_FILL_TIME)
		if score > best_score:
			best = station
			best_score = score
	return best if best != null else _pick_refuge(null)


# --- Behaviour genes, as desperation bends them (Constants AI block: desperation) ---

func desperation() -> float:
	return agent_script.get_desperation() if agent_script.has_method("get_desperation") else 0.0


func _nerve() -> float:
	return 1.0 - Constants.AI_DESPERATION_NERVE * desperation()


func _engage_level() -> float:
	return _engage_desire * _nerve()


func _disengage_level() -> float:
	return _disengage_desire * _nerve()


func _mercy_level() -> float:
	return _mercy * (1.0 - desperation())


func _pursuit_level() -> float:
	return _pursuit * (1.0 + desperation())


func _return_fire_level() -> float:
	return lerp(_return_fire, 1.0, desperation())


func _retreat_level() -> float:
	return _retreat_hull * (1.0 - desperation())


# Hull under its retreat gene: run home whatever the odds.
func _should_retreat() -> bool:
	var level: float = _retreat_level()  # Once: desperation walks the ship's parts for its value
	return level > 0.0 and agent_script.get_hull_fraction() < level


# Counts a run-and-chase event in a haven NPC's life (Evolution.note).
func _note(event: String) -> void:
	if not _havens.empty():
		Evolution.note(str(agent_script.evo_uid), event)


# An old haven NPC goes home to retire (Evolution, Constants NPC_MAX_LIFETIME).
# Its hold is worth taking home before it is lost with it: a prospector's once it is its haul gene's
# share full (a miner weighs a full hold, worth a long haul to the best market, against a short
# trip and less to lose); anyone else's once it is worth that share of its ship.
func hold_worth_hauling() -> bool:
	var capacity: float = max(1.0, float(agent_script.cargo_capacity))
	return haul_due(is_prospector(), (capacity - agent_script.get_free_cargo()) / capacity,
		agent_script.get_cargo_value(), agent_script.get_value(), _haul)


static func haul_due(prospector: bool, fill: float, cargo_value: float, ship_value: float, share: float) -> bool:
	if cargo_value <= 0.0:
		return false
	return fill >= share if prospector else cargo_value >= share * ship_value


func _due_home() -> bool:
	return not _havens.empty() and Evolution.is_old(agent_script.evo_uid)


# The nearest detected wreck with something left on it for this ship that nobody else has
# harpooned. A lancer short of lances goes for wrecks with lances that fit its seat first (they look
# AI_LANCE_SALVAGE_PRIORITY times nearer), and recovers them even with a full hold.
func scan_for_wreck() -> RigidBody:
	var best: RigidBody = null
	var best_distance: float = Constants.AI_MINER_SALVAGE_RANGE if can_mine() else Constants.AI_SALVAGE_SEARCH_RANGE  # A miner with room: only what lies by its work
	var own_pos: Vector3 = agent_script.global_transform.origin
	for body in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(body):
			continue
		if _given_up.has(body.get_instance_id()) or not (body.get("is_wreck") and _worth_salvaging(body) and agent_script.detects(body) and _in_play_area(body.global_transform.origin)):
			continue
		var distance: float = own_pos.distance_to(body.global_transform.origin)
		if body.recoverable_lances_for(agent_script) > 0 or _recoverable_ammo(body) > 0:
			distance /= Constants.AI_LANCE_SALVAGE_PRIORITY  # Lances or rounds for its own weapons: worth a detour
		if distance < best_distance and not _is_claimed(body):
			best = body
			best_distance = distance
	return best


# Out of lances (it has launchers, all empty): the nearest loose lance it can take back, which it
# goes for before any fight; null if none or it still has lances.
func _lance_to_collect():
	if not agent_script.has_method("get_lances") or agent_script.get_lances().empty() or agent_script.get_lance_nails() > 0:
		return null
	var best = null
	var best_distance: float = Constants.AI_SALVAGE_SEARCH_RANGE
	var own_pos: Vector3 = agent_script.global_transform.origin
	for body in StepCache.group(get_tree(), "loose_lance"):
		if not is_instance_valid(body):
			continue
		if _given_up.has(body.get_instance_id()) or body.recoverable_lances_for(agent_script) <= 0 or not agent_script.detects(body) or not _in_play_area(body.global_transform.origin) or _is_claimed(body):
			continue
		var distance: float = own_pos.distance_to(body.global_transform.origin)
		if distance < best_distance:
			best = body
			best_distance = distance
	return best


# Going for a loose lance with none left: it does not pick fights on the way (it still answers fire).
func _collecting_lances(wreck) -> bool:
	return wreck.is_in_group("loose_lance") and agent_script.has_method("get_lance_nails") and agent_script.get_lance_nails() <= 0


# Lances for its own seat, rounds for its own magazines, or salvage with room in the hold.
func _worth_salvaging(wreck) -> bool:
	if not _has_harpoon():
		return wreck.is_in_group("loose_lance") and wreck.recoverable_lances_for(agent_script) > 0
	if wreck.has_method("has_crust") and wreck.has_crust() and not (is_instance_valid(_tool_controller) and _mining_laser() >= 0):
		return false  # A crusted chunk needs a laser first
	return wreck.recoverable_lances_for(agent_script) > 0 or _recoverable_ammo(wreck) > 0 or (wreck.get_salvage_units() > 0 and agent_script.get_free_cargo() > 0)


func _recoverable_ammo(wreck) -> int:
	var wreck_tools = wreck.get_node_or_null("ToolController")
	if wreck_tools == null or not wreck_tools.has_method("recoverable_ammo_for") or not is_instance_valid(_tool_controller):
		return 0
	return wreck_tools.recoverable_ammo_for(_tool_controller)


func _is_claimed(wreck) -> bool:
	for body in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(body):
			continue
		var tools = body.get_node_or_null("ToolController") if body != agent_script else null
		if tools == null:
			continue
		for index in range(tools.get_tool_count()):
			if tools.get_target(index) == wreck:
				return true
	return false


# The detected enemy most worth attacking, if any is worth it at all.
func scan_for_target() -> RigidBody:
	var best: RigidBody = null
	var best_desire: float = _engage_level()
	_threat = null
	var worst_desire: float = _engage_level() * _caution
	for body in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(body) or body == agent_script or not _is_live_target(body) or not agent_script.is_enemy_of(body):
			continue
		if body.get("is_platform"):
			continue  # A station's guns: no one sets out to fight them (fired on, it answers: _react_to_attack)
		if is_sparing(body):
			continue
		if not _in_play_area(body.global_transform.origin):
			continue
		if not agent_script.detects(body):
			continue
		var desire: float = desire_against(body)
		if desire >= best_desire:
			best = body
			best_desire = desire
		elif desire < worst_desire and not body.detects(agent_script):
			_threat = body  # Too strong, and has not seen it yet
			worst_desire = desire
	return best


func _desire_factors(target) -> float:
	var factor: float = read_of(target) * (Constants.AI_ENEMY_DESIRE_FACTOR if agent_script.is_enemy_of(target) else 1.0)
	if target.has_method("detects") and not target.detects(agent_script):
		factor *= Constants.AI_UNSEEN_DESIRE_FACTOR  # It strikes first
	return factor


# 1v1 desire against `target` alone (ignoring nearby allies).
func duel_desire_against(target) -> float:
	var own_dps: float = agent_script.get_damage_per_second()
	if own_dps <= 0.0:
		return 0.0
	return compute_desire(agent_script.hull, own_dps, target.hull, target.get_damage_per_second(), target.get_salvage_value()) * _desire_factors(target)


# Side-vs-side desire against `target` (including nearby allies).
func team_desire_against(target) -> float:
	if agent_script.get_damage_per_second() <= 0.0:
		return 0.0
	var ours: Dictionary = CombatAssessment.side_of(agent_script)
	var theirs: Dictionary = CombatAssessment.side_of(target)
	return compute_desire(ours.hull, ours.dps, theirs.hull, theirs.dps, target.get_salvage_value()) * _desire_factors(target)


# How much this ship wants to fight `target` (see Constants AI block and CombatAssessment): its side
# (its friends near it) against the target's.
func desire_against(target) -> float:
	return team_desire_against(target)


# Both independent difficulty evaluations for `target` (1v1 and with possible allies).
func assess_target(target) -> Dictionary:
	var result: Dictionary = CombatAssessment.assess(agent_script, target)
	result["duel_desire"] = duel_desire_against(target)
	result["team_desire"] = team_desire_against(target)
	return result


# How it reads `target` (PilotLevel.misread_factor by its judgement): 1 if right, held for
# PILOT_MISREAD_TIME s, then read again. A pilot without a level always reads right.
func read_of(target) -> float:
	if judgement >= 1.0 or not is_instance_valid(target):
		return 1.0
	var key: int = target.get_instance_id()
	var read = _reads.get(key)
	if read == null or GameState.world_time >= read[1]:
		if _reads.size() > 64:
			_reads.clear()  # Ships long gone
		read = [PilotLevel.misread_factor(judgement), GameState.world_time + Constants.PILOT_MISREAD_TIME]
		_reads[key] = read
	return read[0]


static func compute_desire(own_hull: float, own_dps: float, target_hull: float, target_dps: float, gain: float) -> float:
	return CombatAssessment.compute_desire(own_hull, own_dps, target_hull, target_dps, gain)


func _is_live_target(body) -> bool:
	return is_instance_valid(body) and body.is_inside_tree() and not body.get("is_wreck") and not body.get("is_docked")


# A point near home (near its leader, if its group has one: Evolution.leader_of; a haven NPC: the
# next waypoint to its beacon, or a point round the beacon while it stays there), not inside a rock
# (a few tries; the autopilot steers round the rest).
func _pick_patrol_destination() -> Vector3:
	var centre: Vector3 = _home_position
	var radius: float = Constants.AI_PATROL_RADIUS
	var leader = get_leader()
	if leader != null:
		centre = leader.global_transform.origin
		radius = Constants.SUBCAPITAL_WING_RADIUS if is_subcapital(leader) else Constants.AI_FOLLOW_RADIUS
	elif roams():
		if _route.empty() and not (is_instance_valid(_beacon) and _loiter_left > 0.0):
			_choose_beacon()
		if not _route.empty():
			return _route.pop_front()
		if is_instance_valid(_beacon):
			centre = _beacon.global_transform.origin
			radius = Constants.BEACON_LOITER_RADIUS
	elif _havens.get("territorial", false):
		radius = float(TemplateDatabase.factions.get(agent_script.faction, {}).get("territory", radius))  # A hive guard: its hive's whole territory
	elif not _route.empty():  # On its way to its patrol (a traveller to its work)
		return _route.pop_front()
	elif agent_script.global_transform.origin.distance_to(centre) > Constants.AI_PATROL_RADIUS * 3.0 and BeaconNetwork.of(agent_script) != null:
		_route = BeaconNetwork.of(agent_script).route(agent_script.global_transform.origin, centre, max(agent_script.get_top_speed(), 1.0), _caution, agent_script.hull_max)
		if not _route.empty():  # Far from it: there by the beacons, round hazards and hot spots, as everyone goes
			return _route.pop_front()
	var point: Vector3 = centre
	var obstacles: Array = NavigationSystem.get_obstacles(get_tree())
	for _try in range(8):
		var direction = Vector3(rand_range(-1, 1), rand_range(-1, 1), rand_range(-1, 1)).normalized()
		point = centre + direction * randf() * radius
		var inside := false
		for obstacle in obstacles:
			if point.distance_to(obstacle[0]) < obstacle[1] * Constants.NAV_AVOID_CLEARANCE + Constants.AI_PATROL_ARRIVAL_DISTANCE:
				inside = true
				break
		if not inside:
			return point
	for obstacle in obstacles:
		var keep_out: float = obstacle[1] * Constants.NAV_AVOID_CLEARANCE + Constants.AI_PATROL_ARRIVAL_DISTANCE
		var off: Vector3 = point - obstacle[0]
		if off.length() < keep_out:
			var away: Vector3 = off.normalized() if off.length_squared() > 0.01 else Vector3.UP
			point = obstacle[0] + away * keep_out
	return point


# Within `arrival` m of `point`, or, when `point` lies inside an obstacle's keep-out (a beacon at a
# station: the avoidance never lets it closer), at that keep-out's edge: a waypoint there counts as
# reached, or the ship would circle the station for ever.
var _reached_point: Vector3 = Vector3.ZERO
var _reached_keep_out: float = 0.0
var _reached_obstacle: Vector3 = Vector3.ZERO


func _reached(point: Vector3, arrival: float) -> bool:
	var position: Vector3 = agent_script.global_transform.origin
	if position.distance_to(point) <= arrival:
		return true
	if _reached_point != point:
		_reached_point = point
		_reached_keep_out = 0.0
		var own_radius: float = agent_script.get_apparent_radius() if agent_script.has_method("get_apparent_radius") else 10.0
		for obstacle in NavigationSystem.get_obstacles(get_tree()):
			var keep_out: float = (obstacle[1] + own_radius) * Constants.NAV_AVOID_CLEARANCE
			if point.distance_to(obstacle[0]) < keep_out:
				_reached_keep_out = keep_out
				_reached_obstacle = obstacle[0]
				break
	return _reached_keep_out > 0.0 and position.distance_to(_reached_obstacle) <= _reached_keep_out + arrival


# Goes about the sector by its beacons: haven NPCs in a sector with a network. Territorial
# workers (prospectors, scavengers) and non-guard patrols roam; hive-guard fighters stay near home.
func roams() -> bool:
	if BeaconNetwork.of(agent_script) == null:
		return false
	if _havens.empty():
		return _roam_beacons
	if not _havens.get("territorial", false):
		return true
	if is_prospector() or get_job() == "scavenge":
		return true
	return not _hive_guard


# What it is out for (BeaconNetwork.choose): roster job_override if set, else mining if it can;
# scavenging if unarmed or default_role is scavenge; hunting if outlaw or default_role is hunt;
# default_role if trade/escort, else patrol.
func get_job() -> String:
	if _job_override != "":
		if _job_override == "mine" and not can_mine():
			return "scavenge" if _has_harpoon() else "patrol"
		return _job_override
	if can_mine():
		return "mine"
	var default_role := _ship_default_role()
	if is_trader() or default_role == "trade":
		return "trade"
	if default_role == "scavenge" or (agent_script.get_damage_per_second() <= 0.0 and not can_charge()):
		return "scavenge"
	if default_role == "hunt" or TemplateDatabase.factions.get(agent_script.faction, {}).get("outlaw", false):
		return "hunt"
	if default_role == "escort":
		return "escort"
	return "patrol"


func _ship_default_role() -> String:
	var st = agent_script.get("ship_template")
	if is_instance_valid(st) and st.get("default_role") != null:
		return str(st.default_role)
	var tid: String = _ship_template_id()
	if tid != "":
		var tmpl = TemplateDatabase.get_template(tid)
		if tmpl != null and tmpl.get("default_role") != null:
			return str(tmpl.default_role)
	return ""


func _ship_template_id() -> String:
	var raw = agent_script.get("ship_template_id")
	var tid: String = str(raw) if raw != null else ""
	if tid == "" and is_instance_valid(agent_script.get("ship_template")):
		tid = str(agent_script.ship_template.template_id)
	return tid


# The next beacon to go to (BeaconNetwork.choose by its job; a miner with nothing worth mining
# patrols), the way there, and how long to stay.
func _choose_beacon() -> void:
	var network = BeaconNetwork.of(agent_script)
	var ship := {"from": agent_script.global_transform.origin, "speed": max(agent_script.get_top_speed(), 1.0), "caution": _caution,
		"hull_max": agent_script.hull_max, "faction": agent_script.faction, "keen": Constants.AI_ENGAGE_DESIRE / max(_engage_level(), 0.01), "job": get_job()}
	var choice: Dictionary = network.choose(ship)
	if choice.empty() and ship.job == "mine":
		ship.job = "patrol"
		choice = network.choose(ship)
	_loiter_left = rand_range(Constants.BEACON_LOITER_TIME[0], Constants.BEACON_LOITER_TIME[1])
	if choice.empty():
		_beacon = null
		_route = []
		return
	if choice.beacon != _beacon:
		_say_going(choice.beacon, ship.job)
	_beacon = choice.beacon
	_route = choice.path


# On the radio, where it is off to and why (Radio).
func _say_going(beacon: Node, job: String) -> void:
	var place: String = beacon.get_display_name()
	if beacon.kind == "distress":
		Radio.say(agent_script, Strings.t("radio.responding" if beacon.faction == agent_script.faction else "radio.heard", [place]), true)
		return
	match job:
		"mine":
			Radio.say(agent_script, Strings.t("radio.off_to_mine", [place]))
		"hunt":
			Radio.say(agent_script, Strings.t("radio.hunting", [place]))
		"scavenge":
			Radio.say(agent_script, Strings.t("radio.scavenging", [place]))
		"trade":
			Radio.say(agent_script, Strings.t("radio.heading_in", [place]))
		_:
			Radio.say(agent_script, Strings.t("radio.patrolling", [place]))


# A mayday called since it last chose (BeaconNetwork distress_serial): a patrolling ship that roams
# chooses again at once, and goes if the mayday wins. True if it is now on its way to one.
func _heard_distress() -> bool:
	if not roams():
		return false
	var network = BeaconNetwork.of(agent_script)
	if network == null or network.distress_serial == _distress_seen:
		return false
	_distress_seen = network.distress_serial
	var job: String = get_job()
	if not (job in ["patrol", "scavenge"]) or (is_instance_valid(_beacon) and _beacon.kind == "distress"):
		return false
	if job == "scavenge" and scan_for_wreck() != null:
		return false
	_choose_beacon()
	if not (is_instance_valid(_beacon) and _beacon.kind == "distress"):
		return false
	_has_patrol_destination = false
	return true


func get_beacon() -> Node:
	return _beacon if is_instance_valid(_beacon) else null


func _on_agent_disabled(agent_body) -> void:
	if agent_body == agent_script:
		_change_state(AIState.DISABLED)


func _on_agent_despawning(agent_body) -> void:
	if agent_body == agent_script:
		_drop_ward(false)
		dismiss_player(false)


# Shot at by anyone: turn on the attacker and close in however far away it fired from, if the
# fight is worth it; otherwise flee from it.
func _on_agent_damaged(agent_body, _amount, source) -> void:
	if agent_body != agent_script:
		_assist(agent_body, source)
		return
	_react_to_attack(source)


# A friend (its faction, within AI_ASSIST_RADIUS) shot at while this ship is not fighting: it weighs
# going to help (a decision, as any other: veterans make it sooner), and goes if its side, the friend
# included, wants that fight; the sturdier of the two wants it more and covers the friend (cover_factor). The attacker becomes its enemy too.
func _assist(friend, source) -> void:
	if agent_script.get_damage_per_second() <= 0.0:
		return
	if not _is_live_target(source) or source == agent_script or not _is_live_target(friend):
		return
	if friend == _ward and _ward_is_player() and str(source.get("faction")) != str(agent_script.faction):
		if friend.global_transform.origin.distance_to(agent_script.global_transform.origin) <= Constants.AI_ASSIST_RADIUS or _wing:
			_guard(source)
		return
	if _ward_is_player():
		var friend_ai = friend.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if friend_ai != null and friend_ai.has_method("player_role") and friend_ai.player_role() != "" and str(source.get("faction")) != str(agent_script.faction):
			if friend.global_transform.origin.distance_to(agent_script.global_transform.origin) <= Constants.AI_ASSIST_RADIUS or _wing:
				_guard(source)
			return
	if friend.get("faction") != agent_script.faction or agent_script.faction == "" or source.get("faction") == agent_script.faction:
		return
	if friend == _ward:
		if friend.global_transform.origin.distance_to(agent_script.global_transform.origin) <= Constants.AI_ASSIST_RADIUS:
			_guard(source)
		return
	if bool(TemplateDatabase.factions.get(agent_script.faction, {}).get("loose_affiliation", false)):
		return
	if not _current_state in [AIState.PATROL, AIState.SALVAGE, AIState.HESITATE]:
		return
	if _current_state == AIState.HESITATE and _resume_state == AIState.COMBAT:
		return
	if friend.global_transform.origin.distance_to(agent_script.global_transform.origin) > Constants.AI_ASSIST_RADIUS:
		return
	if not _in_play_area(source.global_transform.origin):
		return
	if not _pending.empty() and _pending.kind == "assist" and _pending.target == source:
		return
	if _teamwork <= 0.0:
		return  # A loner: helps no one
	if is_mining_work():
		return  # A prospector at work leaves fights to others
	var guard: float = Constants.AI_ESCORT_GUARD_FACTOR if friend == _ward else 1.0  # Its ward: what it is paid for
	_consider("assist", source, desire_against(source) * _teamwork * cover_factor(friend) * guard, _engage_level(), friend)


# Its ward shot at: an escort turns on the attacker, mid-fight or not (what it is paid for). It still
# makes up its mind, but sooner (ESCORT_GUARD_DELAY_FACTOR), and it goes unless it is beaten
# (_should_retreat) or the attacker is outside the play area; while it decides it keeps firing at
# whatever it was fighting (_process_hesitate). Already on that attacker, or running: nothing.
func _guard(source) -> void:
	if agent_script.get_damage_per_second() <= 0.0:
		return
	if _current_state in [AIState.DISABLED, AIState.FLEE, AIState.DOCKED] or not _in_play_area(source.global_transform.origin):
		return
	if (_current_state == AIState.COMBAT and _target_agent == source) or (not _pending.empty() and _pending.target == source):
		return
	if _current_state == AIState.HESITATE and _resume_state == AIState.COMBAT and _resume_target == source:
		return
	if _current_state == AIState.HESITATE and _pending.empty():
		return
	_consider("guard", source, desire_against(source), _disengage_level(), _ward)
	if not _pending.empty() and _pending.kind == "guard":
		_pending.timer *= Constants.ESCORT_GUARD_DELAY_FACTOR


# How much more a ship wants to take on the attacker of `friend` for being the sturdier of the two
# (hull plating): its hull share over the friend's, from AI_COVER_HULL_RATIO, at most AI_COVER_MAX; 1 if not.
func cover_factor(friend) -> float:
	var theirs: float = float(friend.get("hull_max")) if friend.get("hull_max") else 0.0
	var ours: float = float(agent_script.get("hull_max")) if agent_script.get("hull_max") else 0.0
	if theirs <= 0.0 or ours < theirs * Constants.AI_COVER_HULL_RATIO:
		return 1.0
	return min(ours / theirs, Constants.AI_COVER_MAX)


# Charged at with a lance (seen coming, see LanceController.is_charging): as good as shot at. It holds
# the grudge now (Agent does too, after it), so the charger counts as an enemy in what it decides.
func _on_agent_charged(agent_body, charger) -> void:
	if agent_body != agent_script or not _is_live_target(charger):
		return
	agent_script._hold_grudge(charger)
	_note("charged")
	_react_to_attack(charger)


func _react_to_attack(source) -> void:
	if not _is_live_target(source) or source == agent_script:
		return
	if source == _ward and _ward_is_player() and agent_script.is_enemy_of(source):
		_drop_ward(false)
	if source == _player_mate and agent_script.is_enemy_of(source):
		dismiss_player(false)
	if _current_state in [AIState.DISABLED, AIState.FLEE, AIState.DOCKED]:
		return
	var fighting = _target_agent if _current_state == AIState.COMBAT else null
	if _current_state == AIState.HESITATE and _resume_state == AIState.COMBAT:
		fighting = _resume_target
	if fighting != null and fighting == source:
		_provoked = true
		_since_hit = 0.0
		return
	if is_mining_work() or agent_script.get_damage_per_second() <= 0.0:
		_target_agent = source
		if is_mining_work():
			_note("fled_work")
		_change_state(AIState.FLEE)  # A prospector at work or an unarmed ship runs, it does not fight
		return
	# Shot at: once it has made up its mind, fight back if the rule says so, otherwise run.
	_consider("respond", source, desire_against(source), _disengage_level())


# --- Decisions take time (see Constants AI block) ---

# Starts making a decision, and hesitates while it does. A decision already under way stands, except
# that being shot (a "respond") takes over: about the same ship it keeps the time already spent
# thinking, about another it starts over.
func _consider(kind: String, target, desire: float, threshold: float, friend = null) -> void:
	var delay: float = decision_delay(desire, threshold)
	if not _pending.empty():
		if DECISION_PRIORITY.get(kind, 0) <= DECISION_PRIORITY.get(_pending.kind, 0):
			return
		if _pending.target == target:
			_pending.kind = kind
			_pending.timer = min(_pending.timer, delay)
			_pending.friend = friend
			return
	_pending = {"kind": kind, "target": target, "timer": delay, "friend": friend}
	if _current_state != AIState.HESITATE:
		_resume_state = _current_state
		_resume_target = _target_agent
		_target_agent = target
		_change_state(AIState.HESITATE)
	else:
		_target_agent = target
		if _resume_state != AIState.COMBAT:
			agent_script.command_watch(target)  # Already hesitating: now about another ship


# Seconds this NPC takes to decide: slower for novices and for close calls, never exactly the same.
func decision_delay(desire: float, threshold: float) -> float:
	var base: float = lerp(Constants.AI_DECISION_DELAY_SLOW, Constants.AI_DECISION_DELAY_FAST, skill)
	var ambiguity: float = 1.0 - clamp(abs(desire - threshold) / max(threshold, 0.001), 0.0, 1.0)
	var jitter: float = rand_range(1.0 - Constants.AI_DECISION_RANDOMNESS, 1.0 + Constants.AI_DECISION_RANDOMNESS)
	return base * (1.0 + Constants.AI_DECISION_AMBIGUITY_WEIGHT * ambiguity) * jitter


func has_pending_decision() -> bool:
	return not _pending.empty()


func _tick_decision(delta: float) -> void:
	if _pending.empty():
		return
	_pending.timer -= delta
	if _pending.timer > 0.0:
		return
	var decision: Dictionary = _pending
	_pending = {}
	var target = decision.target
	if _current_state != AIState.HESITATE:
		return
	if not _is_live_target(target):
		_resume()
		return
	# Re-check: act only if the rule still says so now; otherwise carry on as before.
	var desire: float = desire_against(target)
	match decision.kind:
		"engage":
			if agent_script.detects(target) and desire >= _engage_level():
				_start_combat(target, false)
			else:
				_resume()
		"disengage":
			if desire < _disengage_level():
				_target_agent = target
				_resume_target = null
				_change_state(AIState.FLEE)
			else:
				_resume()
		"let_go":
			if _should_let_go(target):
				_spared[target.get_instance_id()] = Constants.AI_SPARE_TIME
				_note("let_go")
				Radio.say(agent_script, Strings.t("radio.letting_go", [Radio.name_of(target)]))
				var spared_uid = target.get("evo_uid")
				if spared_uid is String and spared_uid != "":
					Evolution.note(spared_uid, "spared")
				_resume_target = null
				_change_state(AIState.PATROL)
			else:
				_resume()
		"assist":
			var friend = decision.get("friend")
			var boost: float = _teamwork * cover_factor(friend) if _is_live_target(friend) else _teamwork
			if desire * boost >= _engage_level() and not _should_retreat():
				agent_script._hold_grudge(target)
				_note("assisted")
				_start_combat(target, true)
				if _is_live_target(friend) and cover_factor(friend) > 1.0:
					_covering = friend
					_note("covered")
			else:
				_resume()
		"guard":
			if not _should_retreat():
				agent_script._hold_grudge(target)
				_note("guarded_ward")
				_start_combat(target, true)
			else:
				_resume()
		"respond":
			_resume_target = null
			if desire >= _disengage_level() and not _should_retreat():
				_start_combat(target, true)
			else:
				_target_agent = target
				_change_state(AIState.FLEE)


func _start_combat(target, provoked: bool) -> void:
	_target_agent = target
	_provoked = provoked
	_since_hit = 0.0 if provoked else INF
	_runner_judged = false
	_spared.erase(target.get_instance_id())
	_covering = null
	_current_state = AIState.IDLE  # Re-enter combat so the approach starts toward the target
	_change_state(AIState.COMBAT)


static func _station_key(station) -> String:
	if not is_instance_valid(station):
		return ""
	var loc = station.get("location_id")
	if loc != null and str(loc) != "":
		return str(loc)
	return str(station.name)


static func _snap_id_of(node, id_of: Dictionary) -> String:
	return str(id_of.get(node.get_instance_id(), "")) if is_instance_valid(node) else ""


# Captures this AI's active state, targets, destinations, and escort/caravan/wing links.
func capture_snapshot_state(id_of: Dictionary) -> Dictionary:
	return {
		"state": _current_state,
		"target_id": _snap_id_of(_target_agent, id_of),
		"ward_id": _snap_id_of(_ward, id_of),
		"wing": _wing,
		"player_mate": has_player_mate(),
		"subcap_leader_id": _snap_id_of(_subcap_leader, id_of),
		"covering_id": _snap_id_of(_covering, id_of),
		"station": _station_key(_station),
		"visit_station": _station_key(_visit_station),
		"last_dock": _station_key(_last_dock),
		"muster_at": _station_key(_muster_at),
		"muster_left": _muster_left,
		"muster_moving": _muster_moving,
		"depart_after_dock": _depart_after_dock,
		"dock_timer": _dock_timer,
		"beacon": str(_beacon.name) if is_instance_valid(_beacon) else "",
		"loiter_left": _loiter_left,
		"patrol_dest": [_patrol_destination.x, _patrol_destination.y, _patrol_destination.z] if _has_patrol_destination else [],
		"provoked": _provoked,
		"dark": _dark,
		"stalking": _stalking,
		"quiet_now": _quiet_now,
		"home_point": [_home_point.x, _home_point.y, _home_point.z],
	}


# Restores this AI's active state, targets, destinations, and escort/caravan/wing links.
func restore_snapshot_state(data: Dictionary, by_id: Dictionary, stations: Dictionary, beacons: Dictionary) -> void:
	if not (data is Dictionary) or data.empty():
		return
	var ward = by_id.get(str(data.get("ward_id", "")))
	if is_instance_valid(ward):
		_ward = ward
		_wing = bool(data.get("wing", false))
		_orbiting_ward = false
		if not _ward_is_player():
			var w_ai = ward.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			if w_ai != null and w_ai.has_method("add_escort"):
				w_ai.add_escort(agent_script)
	if bool(data.get("player_mate", false)):
		_player_mate = by_id.get("player")
	var sub_leader = by_id.get(str(data.get("subcap_leader_id", "")))
	if is_instance_valid(sub_leader):
		_subcap_leader = sub_leader
	var covering = by_id.get(str(data.get("covering_id", "")))
	if is_instance_valid(covering):
		_covering = covering
	_station = stations.get(str(data.get("station", "")), null)
	_visit_station = stations.get(str(data.get("visit_station", "")), null)
	_last_dock = stations.get(str(data.get("last_dock", "")), null)
	_muster_at = stations.get(str(data.get("muster_at", "")), null)
	_muster_left = float(data.get("muster_left", 0.0))
	_muster_moving = bool(data.get("muster_moving", false))
	_depart_after_dock = bool(data.get("depart_after_dock", false))
	_dock_timer = float(data.get("dock_timer", 0.0))
	_beacon = beacons.get(str(data.get("beacon", "")), null)
	_loiter_left = float(data.get("loiter_left", 0.0))
	_provoked = bool(data.get("provoked", false))
	_dark = bool(data.get("dark", false))
	_stalking = bool(data.get("stalking", false))
	_quiet_now = bool(data.get("quiet_now", false))
	var hp = data.get("home_point", [])
	if hp is Array and hp.size() == 3:
		_home_point = Vector3(float(hp[0]), float(hp[1]), float(hp[2]))
	var pd = data.get("patrol_dest", [])
	var has_pd: bool = pd is Array and pd.size() == 3
	var pd_vec: Vector3 = Vector3(float(pd[0]), float(pd[1]), float(pd[2])) if has_pd else Vector3.ZERO
	var target = by_id.get(str(data.get("target_id", "")))
	var saved_state: int = int(data.get("state", AIState.PATROL))
	if saved_state == AIState.DOCKED and agent_script.is_docked:
		_current_state = AIState.DOCKED
	else:
		if saved_state in [AIState.COMBAT, AIState.FLEE, AIState.SALVAGE] and not is_instance_valid(target):
			saved_state = AIState.PATROL
		_current_state = AIState.IDLE
		_change_state(saved_state)
		if is_instance_valid(target):
			_target_agent = target
		if has_pd:
			_patrol_destination = pd_vec
			_has_patrol_destination = true
	_think_due = 0.0

