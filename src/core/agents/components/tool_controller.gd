# ToolController: switches an agent's tools on against a target and runs their cycles.
# Tools come from the ship preset (ShipTemplate.equipped_tools -> UtilityToolTemplate presets).
# No aiming: results depend on range and on the target's angular velocity.
# Child of AgentBody; used identically by the player and the AI.
#
# Tool types:
#   laser   - targets live ships; each cycle deals damage scaled by hit quality. Whatever is in the
#             line of fire (a rock, another ship) takes the shot instead: rocks flash, ships are damaged.
#           - point defence: a laser free to fire shoots instead at a missile coming at its own ship
#             within its optimal range (hit quality as for a ship: a fast crossing missile is hard
#             to track, a head-on one easy), switched on or not.
#   missile - targets live ships; each cycle launches a guided Missile (Projectile) from the rack's
#             magazine, unless the ones already on their way would finish the target. One use each.
#   cannon  - targets live ships; fixed forward, so it fires only when the nose points where the
#             target will be by the time a Shell gets there. While one is on, the ship holds its
#             nose there whatever course it flies (cannon_facing, MovementSystem.facing). Rounds
#             from a magazine.
#   Magazines (missiles, cannon rounds) refill at a base, or from a wreck's (harpoon salvage). An
#             extended magazine or rack (module) adds rounds to every cannon or rack fitted.
#   harpoon - targets wrecks; one launch attaches a tether that reels in to a safe towing distance,
#             then strips salvage into the hold one unit per strip_interval. Off (or the hook tears
#             free) = the hook lets go and the cable winches in; it cannot fire again until it is in.

extends Node
const Interp = preload("res://src/core/utils/interp.gd")

const LaserHitEffect = preload("res://src/core/agents/effects/laser_hit_effect.gd")
const LaserHitScene = preload("res://scenes/prefabs/effects/laser_hit.tscn")
const LaserBeam = preload("res://src/core/agents/effects/laser_beam.gd")
const Tether = preload("res://src/core/agents/components/tether.gd")
const MissileScript = preload("res://src/core/agents/components/missile.gd")
const ShellScript = preload("res://src/core/agents/components/shell.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")
const Partnership = preload("res://src/core/systems/partnership.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const WorldRendering = preload("res://src/scenes/game_world/world_rendering.gd")
const AMMO_TYPES = ["missile", "cannon"]
const WEAPON_TYPES = ["laser", "missile", "cannon"]
const SELF_TOOLS = ["scanner"]

signal tool_activated(tool_index, target)
signal tool_deactivated(tool_index, reason)
signal tool_cycled(tool_index, target, hit_quality, damage)
signal salvage_stripped(tool_index, commodities)
signal hold_full(tool_index)  # A harpoon has its wreck in, but the hold has no room: once per tow
signal lance_recovered(tool_index)
signal ammo_recovered(tool_index, rounds)
signal ammo_changed(tool_index, ammo)
signal projectile_fired(tool_index, projectile)
signal missile_intercepted(tool_index, missile, destroyed)
signal tool_blocked(tool_index, target, blocker)  # Something in the line of fire took the shot

# Tethered bodies stop this far apart: the sum of both apparent radii times this factor.

var _agent_body: RigidBody = null
var _tools: Array = []  # UtilityToolTemplate per mount, in ship order
var _targets: Dictionary = {}  # tool_index -> target body while switched on
var _cycle_timers: Dictionary = {}  # tool_index -> seconds until the next cycle may start
var _tethers: Dictionary = {}  # tool_index -> Tether node while a harpoon is attached
var _hold_full_told: Dictionary = {}  # Harpoon index -> true once hold_full went out this tow
var _retracting: Dictionary = {}  # tool_index -> Tether node winching its cable in
var _last_cycle_ms: int = -1000000  # When a tool last cycled (drives the firing signature)
var _ammo: Dictionary = {}  # tool_index -> rounds left, for tools with a magazine
var _capacity: Dictionary = {}  # tool_index -> rounds its magazine holds, bays included
var _in_flight: Array = []  # Missiles launched and still flying
var _held: Dictionary = {}  # tool_index -> s before it looks again at a rock or friend that held its fire
var _stripped: Dictionary = {}  # Harpoon index -> salvage units it has stripped since it was launched
var _scanner_active_count: int = 0  # Active scanner tools (O(1) is_scanner_active())
var _pd_timer: float = 0.0  # Cooldown for Point Defense autocannon modules

const _CLAIMED := {"frame": -1, "map": {}}


# Per-physics-step map of target instance_id -> holder instance_id (-1 if claimed by 2+ ships).
static func claimed_targets(tree: SceneTree) -> Dictionary:
	var cache_on: bool = StepCache.active()
	if cache_on:
		var frame: int = Engine.get_physics_frames()
		if _CLAIMED.frame == frame:
			return _CLAIMED.map
	var found := {}
	for body in StepCache.group(tree, "agent_body"):
		if not is_instance_valid(body):
			continue
		var tools = body._tools_node() if body.has_method("_tools_node") else body.get_node_or_null("ToolController")
		if tools == null or not tools.has_method("get_target"):
			continue
		var holder_id: int = body.get_instance_id()
		var t_dict = tools.get("_targets")
		if t_dict is Dictionary:
			if t_dict.empty():
				continue
			for idx in t_dict:
				var target = t_dict[idx]
				if is_instance_valid(target):
					var tid: int = target.get_instance_id()
					if not found.has(tid):
						found[tid] = holder_id
					elif found[tid] != holder_id:
						found[tid] = -1
		else:
			for index in range(tools.get_tool_count()):
				var target = tools.get_target(index)
				if is_instance_valid(target):
					var tid: int = target.get_instance_id()
					if not found.has(tid):
						found[tid] = holder_id
					elif found[tid] != holder_id:
						found[tid] = -1
	if cache_on:
		_CLAIMED.frame = Engine.get_physics_frames()
		_CLAIMED.map = found
	return found


func _ready() -> void:
	_agent_body = get_parent()
	if not _agent_body is RigidBody:
		printerr("ToolController: Parent must be RigidBody")
		return
	if _agent_body.has_method("_on_tool_ammo_changed"):
		connect("ammo_changed", _agent_body, "_on_tool_ammo_changed")
	# The agent body resolves its ShipTemplate in initialize(), after _ready.
	call_deferred("_load_tools_if_unset")


func _load_tools_if_unset() -> void:
	if _tools.empty():
		load_tools_from_ship()


func set_tools(tools: Array, ammo: Array = []) -> void:
	deactivate_all("refit")
	_scanner_active_count = 0
	_tools = tools.duplicate()
	_cycle_timers.clear()
	_fill_magazines(ammo)


func load_tools_from_ship(prev_fit: Dictionary = {}, ammo_hint: Dictionary = {}) -> void:
	var prev_ammo: Dictionary = _ammo.duplicate()
	var prev_tools: Array = _tools.duplicate()
	deactivate_all("refit")
	_scanner_active_count = 0
	_tools.clear()
	_cycle_timers.clear()
	var ship = _agent_body.get("ship_template")
	if not is_instance_valid(ship):
		return
	var cur_fit = _agent_body.get("fit")
	var cur_slots: Array = cur_fit.get("tools", []) if cur_fit is Dictionary else []
	var tool_ids: Array = _agent_body.get_fitted_tool_ids() if _agent_body.has_method("get_fitted_tool_ids") else ship.equipped_tools
	for tool_id in tool_ids:
		var tool_template = TemplateDatabase.get_template(tool_id)
		if tool_template is UtilityToolTemplate:
			_tools.append(tool_template)
		else:
			printerr("ToolController: Ship '", ship.template_id, "' fits unknown tool '", tool_id, "'")
	var ammo_init: Array = _saved_player_ammo()
	var added_tool: bool = str(ammo_hint.get("added_kind", "")) == "tools"
	var added_slot: int = int(ammo_hint.get("slot", -1))
	var added_ammo: int = int(ammo_hint.get("ammo", -1))
	var prev_fit_slots: Array = prev_fit.get("tools", []) if not prev_fit.empty() else []
	if not prev_fit_slots.empty() and not cur_slots.empty():
		var prev_slot_ammo := {}
		var old_dense_i: int = 0
		for s in range(prev_fit_slots.size()):
			if str(prev_fit_slots[s]) != "":
				if prev_ammo.has(old_dense_i):
					prev_slot_ammo[s] = [str(prev_fit_slots[s]), int(prev_ammo[old_dense_i])]
				old_dense_i += 1
		ammo_init = []
		var new_dense_i: int = 0
		for s in range(cur_slots.size()):
			var tid: String = str(cur_slots[s])
			if tid == "":
				continue
			var chosen: int = -1
			if added_tool and s == added_slot and added_ammo >= 0:
				chosen = added_ammo
			elif prev_slot_ammo.has(s) and str(prev_slot_ammo[s][0]) == tid:
				chosen = int(prev_slot_ammo[s][1])
			elif _has_rounds(_tools[new_dense_i]) and not prev_tools.empty():
				chosen = 0
			ammo_init.append(chosen)
			new_dense_i += 1
	elif not prev_tools.empty():
		for index in range(_tools.size()):
			var tid: String = str(_tools[index].template_id)
			var preserved: int = -1
			for old_i in range(prev_tools.size()):
				if str(prev_tools[old_i].template_id) == tid and prev_ammo.has(old_i):
					preserved = int(prev_ammo[old_i])
					prev_ammo.erase(old_i)
					break
			if preserved >= 0:
				while ammo_init.size() <= index:
					ammo_init.append(-1)
				ammo_init[index] = preserved
			elif _has_rounds(_tools[index]):
				while ammo_init.size() <= index:
					ammo_init.append(-1)
				ammo_init[index] = 0
	_fill_magazines(ammo_init)
	if _agent_body.has_method("is_player") and _agent_body.is_player():
		_sync_player_tool_ammo()


# Full magazines, except where `ammo` (rounds per tool, -1 full) says otherwise.
func _fill_magazines(ammo: Array) -> void:
	_ammo.clear()
	_size_magazines()
	for index in _capacity:
		var left: int = int(ammo[index]) if index < ammo.size() and int(ammo[index]) >= 0 else int(_capacity[index])
		_ammo[index] = int(clamp(left, 0, int(_capacity[index])))


# Each magazine's size: the tool's own rounds.
func _size_magazines() -> void:
	_capacity.clear()
	for index in range(_tools.size()):
		var tool_template = _tools[index]
		if _has_rounds(tool_template):
			_capacity[index] = int(tool_template.ammo)


func _fire_control_bonus() -> float:
	var stats = _agent_body.get("fit_stats") if is_instance_valid(_agent_body) else null
	return float(stats.get("fire_control", 0.0)) if stats is Dictionary else 0.0


func _winch_bonus() -> float:
	var stats = _agent_body.get("fit_stats") if is_instance_valid(_agent_body) else null
	return float(stats.get("winch_bonus", 0.0)) if stats is Dictionary else 0.0


# Missile racks and cannons have magazines; no other tool reads `ammo` (UtilityToolTemplate.SHOWN_WHEN).
static func _has_rounds(tool_template) -> bool:
	return tool_template.tool_type in ["missile", "cannon"] and int(tool_template.ammo) > 0


func get_capacity(index: int) -> int:
	return int(_capacity.get(index, 0))


# The player's magazines as last left (GameState.player_tool_ammo: [[tool id, rounds] per slot]),
# for the tools that are still the same.
func _saved_player_ammo() -> Array:
	if not (_agent_body.has_method("is_player") and _agent_body.is_player()):
		return []
	var saved: Array = GameState.player_tool_ammo
	var ammo: Array = []
	for index in range(_tools.size()):
		var entry = saved[index] if index < saved.size() else null
		ammo.append(int(entry[1]) if entry is Array and entry.size() == 2 and str(entry[0]) == str(_tools[index].template_id) else -1)
	return ammo


func get_ammo(index: int) -> int:
	return int(_ammo.get(index, -1))


func has_magazine(index: int) -> bool:
	return _ammo.has(index)


# Refills magazines (all of them, or at most `rounds` in all); returns {tool_index: rounds added}.
func restock_ammo(rounds: int = -1) -> Dictionary:
	var added := {}
	for index in _ammo.keys():
		var room: int = get_capacity(index) - int(_ammo[index])
		var take: int = room if rounds < 0 else int(min(room, rounds))
		if take <= 0:
			continue
		_set_ammo(index, int(_ammo[index]) + take)
		added[index] = take
		if rounds >= 0:
			rounds -= take
	return added


func _sync_player_tool_ammo() -> void:
	var saved: Array = []
	for i in range(_tools.size()):
		saved.append([str(_tools[i].template_id), int(_ammo.get(i, -1))])
	GameState.player_tool_ammo = saved


func _set_ammo(index: int, rounds: int) -> void:
	_ammo[index] = rounds
	if _agent_body.has_method("is_player") and _agent_body.is_player():
		_sync_player_tool_ammo()
	emit_signal("ammo_changed", index, rounds)


# kg of rounds fired (the ship is that much lighter).
func spent_ammo_mass() -> float:
	var total := 0.0
	for index in _ammo:
		total += float(_tools[index].round_mass) * (get_capacity(index) - int(_ammo[index]))
	return total


# Rounds in this (wreck's) magazines that `salvager`'s ToolController can take: of the same kind
# and, within AMMO_RECOVER_MASS_TOLERANCE, the same round mass.
func recoverable_ammo_for(salvager_tools) -> int:
	var total := 0
	for pair in _ammo_pairs(salvager_tools):
		total += int(min(int(_ammo[pair[1]]), salvager_tools.get_capacity(pair[0]) - int(salvager_tools._ammo[pair[0]])))
	return total


# Moves one batch (a missile; a share of a magazine of cannon rounds) into `salvager_tools`;
# returns {"index": its tool, "rounds": moved}, or {} if nothing fits.
func recover_ammo_into(salvager_tools) -> Dictionary:
	for pair in _ammo_pairs(salvager_tools):
		var own_tool = salvager_tools._tools[pair[0]]
		var batch: int = 1 if own_tool.tool_type == "missile" else int(max(1, ceil(salvager_tools.get_capacity(pair[0]) * Constants.AMMO_RECOVER_SHARE)))
		var rounds: int = int(min(batch, min(int(_ammo[pair[1]]), salvager_tools.get_capacity(pair[0]) - int(salvager_tools._ammo[pair[0]]))))
		if rounds <= 0:
			continue
		_set_ammo(pair[1], int(_ammo[pair[1]]) - rounds)
		salvager_tools._set_ammo(pair[0], int(salvager_tools._ammo[pair[0]]) + rounds)
		return {"index": pair[0], "rounds": rounds}
	return {}


func _ammo_pairs(salvager_tools) -> Array:
	var pairs: Array = []
	if salvager_tools == null or salvager_tools == self:
		return pairs
	for own_index in salvager_tools._ammo:
		var own_tool = salvager_tools._tools[own_index]
		if int(salvager_tools._ammo[own_index]) >= salvager_tools.get_capacity(own_index):
			continue
		for index in _ammo:
			var tool_template = _tools[index]
			if int(_ammo[index]) > 0 and tool_template.tool_type == own_tool.tool_type \
					and abs(float(tool_template.round_mass) - float(own_tool.round_mass)) <= Constants.AMMO_RECOVER_MASS_TOLERANCE * float(own_tool.round_mass):
				pairs.append([own_index, index])
	return pairs


# --- Public API ---

func get_tool_count() -> int:
	return _tools.size()


func get_tool(index: int) -> Resource:
	return _tools[index] if index >= 0 and index < _tools.size() else null


# First fitted tool that can act on `target`, or -1.
func find_tool_for(target) -> int:
	if not sees(target):
		return -1
	for index in range(_tools.size()):
		if fits(_tools[index], target):
			return index
	return -1


# Laser: live ships, rocks and crusted ore chunks. Harpoon: wrecks, and ore chunks once bared and cooled.
# sees() and fits(): a loop over the tools for one target asks sees() once (Agent.detects is the
# costly part, and the same for every tool), then fits() per tool.
func can_target(tool_template, target) -> bool:
	if tool_template.tool_type in SELF_TOOLS:
		return true
	return sees(target) and fits(tool_template, target)


func is_scanner_active() -> bool:
	return _scanner_active_count > 0


# Something its tools could act on (in space, not itself) that the ship's sensors see: tools act
# only on what they see.
func sees(target) -> bool:
	if not (is_instance_valid(target) and target != _agent_body and target is Spatial):
		return false
	return not _agent_body.has_method("detects") or _agent_body.detects(target)


# Whether the tool works on `target` (one sees() passed).
func fits(tool_template, target) -> bool:
	var is_ship: bool = target.has_method("apply_damage")
	match tool_template.tool_type:
		"laser":
			return (is_ship and not target.get("is_wreck")) or (target.has_method("has_crust") and target.has_crust())
		"missile", "cannon":
			return is_ship and not target.get("is_wreck")
		"harpoon":
			return is_ship and target.get("is_wreck") == true and not (target.has_method("is_ready_to_strip") and not target.is_ready_to_strip())
	return false


# How far the tool at `index` reaches `target`, including Fire Control / Salvage Winch bonuses.
func reach_on(index: int, target) -> float:
	var tool_template = _tools[index]
	var reach: float = tool_template.get_max_range()
	if tool_template.tool_type in ["laser", "cannon"]:
		reach *= (1.0 + _fire_control_bonus())
	elif tool_template.tool_type == "harpoon":
		reach *= (1.0 + _winch_bonus())
	if is_instance_valid(target) and target.has_method("lock_range_for"):
		return target.lock_range_for(_agent_body, reach)
	return reach


func is_active(index: int) -> bool:
	return _targets.has(index)


func get_target(index: int) -> Node:
	return _targets.get(index)


func get_tether(index: int) -> Node:
	return _tethers.get(index)


# The harpoon's cable is still winching in: it cannot fire yet.
func is_retracting(index: int) -> bool:
	if _retracting.has(index) and is_instance_valid(_retracting[index]):
		return true
	_retracting.erase(index)
	return false


func get_retracting_tether(index: int) -> Node:
	return _retracting.get(index) if is_retracting(index) else null


# 0 at the start of a cycle, 1 when the next cycle is due (a harpoon's cycle: one strip).
func get_cycle_progress(index: int) -> float:
	var tool_template = get_tool(index)
	if tool_template == null or not is_active(index):
		return 0.0
	var cycle: float = tool_template.strip_interval if tool_template.tool_type == "harpoon" else tool_template.cycle_time
	if cycle <= 0.0:
		return 0.0
	return clamp(1.0 - _cycle_timers.get(index, 0.0) / cycle, 0.0, 1.0)


func activate(index: int, target: Node) -> Dictionary:
	var tool_template = get_tool(index)
	if tool_template == null:
		return {"success": false, "reason": "no_tool"}
	if not tool_template.tool_type in WEAPON_TYPES + ["harpoon"] + SELF_TOOLS:
		return {"success": false, "reason": "not_implemented"}
	if _agent_body.get("is_wreck"):
		return {"success": false, "reason": "wrecked"}
	if is_retracting(index):
		return {"success": false, "reason": "retracting"}
	if tool_template.tool_type in SELF_TOOLS:
		target = _agent_body
	elif not can_target(tool_template, target):
		return {"success": false, "reason": "invalid_target"}
	if is_active(index):
		deactivate(index, "retarget")
	_targets[index] = target
	if tool_template.tool_type == "scanner":
		_scanner_active_count += 1
	if not _cycle_timers.has(index):
		_cycle_timers[index] = 0.0
	emit_signal("tool_activated", index, target)
	return {"success": true}


# Salvage units the harpoon at `index` stripped into the hold since it was last launched.
func get_stripped(index: int) -> int:
	return int(_stripped.get(index, 0))


func deactivate(index: int, reason: String = "manual") -> void:
	if not _targets.has(index):
		return
	_targets.erase(index)
	if index < _tools.size() and _tools[index].tool_type == "scanner":
		_scanner_active_count = int(max(0, _scanner_active_count - 1))
	_hold_full_told.erase(index)
	if _tethers.has(index):
		var tether = _tethers[index]
		_tethers.erase(index)
		if is_instance_valid(tether):
			tether.start_retract()
			_retracting[index] = tether
	emit_signal("tool_deactivated", index, reason)


func deactivate_all(reason: String = "manual") -> void:
	for index in _targets.keys():
		deactivate(index, reason)


# Angular velocity of `to` as seen from `from`: transversal relative speed over distance.
static func compute_angular_velocity(from_pos: Vector3, from_vel: Vector3, to_pos: Vector3, to_vel: Vector3) -> float:
	var offset: Vector3 = to_pos - from_pos
	var distance: float = offset.length()
	if distance <= 0.001:
		return 0.0
	var direction: Vector3 = offset / distance
	var relative_vel: Vector3 = to_vel - from_vel
	var transversal: Vector3 = relative_vel - direction * relative_vel.dot(direction)
	return transversal.length() / distance


# Closest distance a tether reels two bodies to.
static func get_tether_min_length(holder: Node, towed: Node) -> float:
	return (_apparent_radius(holder) + _apparent_radius(towed)) * Constants.TETHER_CLEARANCE


static func _apparent_radius(body: Node) -> float:
	return float(body.get_apparent_radius()) if body.has_method("get_apparent_radius") else 10.0


# 1 right after a tool cycle, fading to 0 over SIG_TOOL_DECAY.
func get_firing_activity() -> float:
	return clamp(1.0 - (OS.get_ticks_msec() - _last_cycle_ms) / (Constants.SIG_TOOL_DECAY * 1000.0), 0.0, 1.0)


# Damage per second from the fitted weapons (what an observer sees): lasers at full hit quality;
# missiles left, their damage spread over AI_MISSILE_FIGHT_TIME (at most a launch a cycle) times
# the share expected to hit; cannons with rounds left at their cycle, times the share that hit.
func get_damage_per_second() -> float:
	var total := 0.0
	for index in range(_tools.size()):
		var tool_template = _tools[index]
		if tool_template.cycle_time <= 0.0:
			continue
		var rate: float = tool_template.damage / tool_template.cycle_time
		match tool_template.tool_type:
			"laser":
				total += rate
			"missile":
				total += min(rate, tool_template.damage * max(0, get_ammo(index)) / Constants.AI_MISSILE_FIGHT_TIME) * Constants.AI_MISSILE_HIT_SHARE
			"cannon":
				if get_ammo(index) > 0:
					total += rate * Constants.AI_CANNON_HIT_SHARE
	return total


# The range to fight `target` at with the weapons on it now (the player's APPROACH holds there, as
# NPCs keep to theirs, ShipControllerAI.get_engagement_range): an active cannon's optimal range,
# else the shortest optimal range among the active weapons on it, so all of them reach; never past
# where they lock through its jamming. 0 with no weapon on it.
func fighting_range(target) -> float:
	var best: float = INF
	for index in _targets:
		if _targets[index] != target or _tools[index].tool_type == "harpoon":
			continue
		if has_magazine(index) and get_ammo(index) <= 0:
			continue
		var at: float = min(_tools[index].optimal_range, reach_on(index, target))
		if _tools[index].tool_type == "cannon":
			return at
		best = min(best, at)
	return best if best < INF else 0.0


# The fitted cannon with rounds left that works on `target`, or -1.
# `seen`: sees(target), when the caller has it already.
func find_cannon_for(target, seen = null) -> int:
	for index in range(_tools.size()):
		if _tools[index].tool_type == "cannon" and get_ammo(index) > 0:
			if seen == null:
				seen = sees(target)
			if seen and fits(_tools[index], target):
				return index
	return -1


# Where the nose must point for the first active cannon with rounds to hit its target (its lead
# direction), or ZERO with none on. MovementSystem.facing: it holds the nose there whatever the course.
func cannon_facing() -> Vector3:
	for index in _targets:
		if _tools[index].tool_type == "cannon" and get_ammo(index) > 0 and is_instance_valid(_targets[index]):
			return cannon_aim_direction(index, _targets[index])
	return Vector3.ZERO


# Where the cannon at `index` must point for a round to meet `target`: its lead direction (rounds
# leave at the ship's velocity plus the muzzle speed along the nose).
func cannon_aim_direction(index: int, target: Spatial) -> Vector3:
	var tool_template = get_tool(index)
	var from: Vector3 = _agent_body.global_transform.origin
	var target_velocity = target.get("linear_velocity")
	return MissileScript.intercept_direction(from, _agent_body.linear_velocity, target.global_transform.origin,
		target_velocity if target_velocity is Vector3 else Vector3.ZERO, max(float(tool_template.projectile_speed) if tool_template != null else 1.0, 1.0))


# --- Cycling ---

# Timed as the profiler's "tools" section (FrameProfiler; free when none runs).
func _physics_process(delta: float) -> void:
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "tools")
	_cycle(delta)
	FrameProfiler.end(tree, "tools")


func _cycle(delta: float) -> void:
	for index in _cycle_timers.keys():
		_cycle_timers[index] = max(0.0, _cycle_timers[index] - delta)
	if _pd_timer > 0.0:
		_pd_timer = max(0.0, _pd_timer - delta)
	for index in _held.keys():
		_held[index] -= delta
		if _held[index] <= 0.0:
			_held.erase(index)
	if _agent_body.get("is_wreck"):
		if not _targets.empty():
			deactivate_all("wrecked")
		return
	_point_defence()
	if _targets.empty():
		return
	var seen := {}  # Target id -> sees(target): asked once per target, not per tool on it
	for index in _targets.keys():
		var target = _targets[index]
		if _tools[index].tool_type in SELF_TOOLS:
			match _tools[index].tool_type:
				"scanner":
					_process_scanner(index)
			continue
		var usable := false  # can_target(tool, target)
		if is_instance_valid(target):
			var id: int = target.get_instance_id()
			if not seen.has(id):
				seen[id] = sees(target)
			usable = seen[id] and fits(_tools[index], target)
		if not usable:
			deactivate(index, "target_lost")
			continue
		match _tools[index].tool_type:
			"laser":
				_process_laser(index, target)
			"missile":
				_process_missile(index, target)
			"cannon":
				_process_cannon(index, target)
			"harpoon":
				_process_harpoon(index, target)


# Each laser free to fire (cycle done) or PD autocannon module (with ammo) shoots the nearest
# missile coming at this ship within range, using angular-velocity hit quality and shared firing signature.
func _point_defence() -> void:
	if not is_inside_tree():
		return
	var free_laser := false  # Only a laser done with its cycle looks for missiles
	for index in range(_tools.size()):
		if _tools[index].tool_type == "laser" and _cycle_timers.get(index, 0.0) <= 0.0:
			free_laser = true
			break
	var fit_stats = _agent_body.get("fit_stats")
	var pd_damage: float = float(fit_stats.get("pd_damage", 0.0)) if fit_stats is Dictionary else 0.0
	var pd_ammo_left: int = int(_agent_body.get("pd_ammo")) if _agent_body.get("pd_ammo") != null else 0
	var pd_on: bool = _agent_body.get("pd_enabled") != false
	var pd_ready: bool = pd_on and pd_damage > 0.0 and _pd_timer <= 0.0 and pd_ammo_left > 0
	if not free_laser and not pd_ready:
		return
	var missiles: Array = StepCache.group(get_tree(), MissileScript.GROUP)
	if missiles.empty():
		return
	var from_pos: Vector3 = _agent_body.global_transform.origin
	var fc: float = 1.0 + _fire_control_bonus()
	if free_laser:
		for index in range(_tools.size()):
			var tool_template = _tools[index]
			if tool_template.tool_type != "laser" or _cycle_timers.get(index, 0.0) > 0.0:
				continue
			var best = null
			var best_distance: float = tool_template.optimal_range * fc * Constants.POINT_DEFENCE_RANGE_SHARE
			for missile in missiles:
				if not is_instance_valid(missile) or missile.done or missile.target != _agent_body:
					continue
				var distance: float = from_pos.distance_to(missile.global_transform.origin)
				if distance < best_distance:
					best = missile
					best_distance = distance
			if best == null or not _agent_body.try_spend_power(tool_template.power_per_cycle):
				continue
			var angular: float = compute_angular_velocity(from_pos, _agent_body.linear_velocity, best.global_transform.origin, best.velocity)
			var damage: float = tool_template.damage * tool_template.get_hit_quality(best_distance / fc, angular / fc)
			_cycle_timers[index] = tool_template.cycle_time
			_last_cycle_ms = OS.get_ticks_msec()
			_spawn_beam(best, best.global_transform.origin, damage)
			var destroyed: bool = best.take_hit(damage)
			emit_signal("missile_intercepted", index, best, destroyed)
			if destroyed and _agent_body.has_method("is_player") and _agent_body.is_player():
				EventBus.emit_signal("attack_action_feedback", true, Strings.t("msg.missile_down"))
	if pd_ready:
		var pd_range: float = Constants.PD_TURRET_RANGE * fc
		var best = null
		var best_distance: float = pd_range
		for missile in missiles:
			if not is_instance_valid(missile) or missile.done or missile.target != _agent_body:
				continue
			var distance: float = from_pos.distance_to(missile.global_transform.origin)
			if distance < best_distance:
				best = missile
				best_distance = distance
		if best != null and _agent_body.try_spend_power(Constants.PD_TURRET_POWER):
			var angular: float = compute_angular_velocity(from_pos, _agent_body.linear_velocity, best.global_transform.origin, best.velocity)
			var range_share: float = clamp(1.0 - max(0.0, best_distance - pd_range * 0.5) / max(pd_range * 0.5, 1.0) * 0.5, 0.25, 1.0)
			var track_factor: float = 1.0 / (1.0 + pow(angular / max(Constants.PD_TURRET_TRACKING * fc, 0.001), 2.0))
			var damage: float = pd_damage * range_share * track_factor
			if _agent_body.has_method("consume_pd_ammo"):
				_agent_body.consume_pd_ammo(1)
			_pd_timer = Constants.PD_TURRET_CYCLE
			_last_cycle_ms = OS.get_ticks_msec()
			_spawn_pd_tracer(best)
			var destroyed: bool = best.take_hit(damage)
			emit_signal("missile_intercepted", -1, best, destroyed)
			if destroyed and _agent_body.has_method("is_player") and _agent_body.is_player():
				EventBus.emit_signal("attack_action_feedback", true, Strings.t("msg.missile_down"))


func _process_missile(index: int, target: Node) -> void:
	if _cycle_timers.get(index, 0.0) > 0.0 or _held.has(index):
		return
	if get_ammo(index) <= 0:
		deactivate(index, "empty")
		return
	var tool_template = _tools[index]
	var from_pos: Vector3 = _agent_body.global_transform.origin
	if from_pos.distance_to(target.global_transform.origin) > reach_on(index, target):
		return  # Out of reach, or jammed: no lock yet
	if inbound_damage(target) >= float(target.get("hull")):
		return  # Enough on its way already
	if rock_in_the_way(target):
		_hold(index)  # It would only fly into the rock
		return
	if friend_in_the_way(target, tool_template.tool_type):
		_hold(index)  # Holds fire: a friend is in the line
		return
	if not _agent_body.try_spend_power(tool_template.power_per_cycle):
		return  # Waits for power
	var direction: Vector3 = (target.global_transform.origin - from_pos).normalized()
	var missile = MissileScript.new()
	missile.setup({"projectile_speed": tool_template.projectile_speed, "projectile_accel": tool_template.projectile_accel,
		"turn_rate": tool_template.turn_rate, "round_mass": tool_template.round_mass, "max_range": tool_template.get_max_range()})
	var start: Vector3 = from_pos + direction * (_apparent_radius(_agent_body) + 2.0)
	missile.launch(_agent_body, target, start, _agent_body.linear_velocity + direction * Constants.MISSILE_LAUNCH_SPEED, tool_template.damage, tool_template.flight_time)
	_in_flight.append(missile)
	_after_shot(index, tool_template, missile)
	if target.has_method("is_player") and target.is_player():
		EventBus.emit_signal("announcement", Strings.t("msg.missile_inbound"), "danger")


# Damage of this ship's missiles still on their way to `target`.
func inbound_damage(target) -> float:
	var total := 0.0
	for missile in _in_flight.duplicate():
		if not is_instance_valid(missile) or missile.done:
			_in_flight.erase(missile)
		elif missile.target == target:
			total += missile.damage
	return total


# Why the cannon at `index` would not fire at `target` now, aim and reach only: "far" (beyond its
# reach), "turning" (the nose not where a round would meet it), or "" (it would). The HUD's cannon
# button reads it too (MainHUD.cannon_word), so the player sees the rule the cannon fires by.
func cannon_aim(index: int, target: Node) -> String:
	var distance: float = _agent_body.global_transform.origin.distance_to(target.global_transform.origin)
	if distance > reach_on(index, target):
		return "far"
	var nose: Vector3 = -_agent_body.global_transform.basis.z.normalized()
	var aim: Vector3 = cannon_aim_direction(index, target)
	var miss: float = distance * sin(min(nose.angle_to(aim), PI * 0.5))
	if nose.dot(aim) <= 0.0 or miss > _apparent_radius(target) * Constants.CANNON_AIM_SHARE * (1.0 + _fire_control_bonus()):
		return "turning"
	return ""


# Whether the tool at `index` holds its fire for a rock or a friend in the line (rechecked shortly).
func is_holding(index: int) -> bool:
	return _held.has(index)


func _process_cannon(index: int, target: Node) -> void:
	if _cycle_timers.get(index, 0.0) > 0.0 or _held.has(index):
		return
	if get_ammo(index) <= 0:
		deactivate(index, "empty")
		return
	var tool_template = _tools[index]
	if cannon_aim(index, target) != "":
		return  # Out of reach, or not pointing where it will be
	if rock_in_the_way(target):
		_hold(index)  # The round would only hit the rock
		return
	if friend_in_the_way(target, tool_template.tool_type):
		_hold(index)  # Holds fire: a friend is in the line
		return
	if not _agent_body.try_spend_power(tool_template.power_per_cycle):
		return  # Waits for power
	var from_pos: Vector3 = _agent_body.global_transform.origin
	var nose: Vector3 = -_agent_body.global_transform.basis.z.normalized()
	var shell = ShellScript.new()
	shell.size = pow(float(tool_template.round_mass) / Constants.LAW_CANNON_REF_ROUND, 1.0 / 3.0)
	shell.launch(_agent_body, target, from_pos + nose * (_apparent_radius(_agent_body) + 1.0), _agent_body.linear_velocity + nose * tool_template.projectile_speed, tool_template.damage, tool_template.flight_time)
	_after_shot(index, tool_template, shell)


# Fire held by a rock or a friend in the line: it looks again after SHOT_HOLD_RECHECK, not every
# physics step (a raycast and a pass over every ship each). Only in the game world (StepCache.active):
# a test sees each look.
func _hold(index: int) -> void:
	if StepCache.active():
		_held[index] = Constants.SHOT_HOLD_RECHECK


func _after_shot(index: int, tool_template, projectile) -> void:
	_cycle_timers[index] = tool_template.cycle_time
	_last_cycle_ms = OS.get_ticks_msec()
	if not (_agent_body.has_method("is_player") and _agent_body.is_player() and GameState.cheat("infinite_ammo")):
		_set_ammo(index, get_ammo(index) - 1)
	emit_signal("projectile_fired", index, projectile)
	emit_signal("tool_cycled", index, projectile.target, 1.0, 0.0)


func _process_laser(index: int, target: Node) -> void:
	if _cycle_timers.get(index, 0.0) > 0.0 or _held.has(index):
		return
	var tool_template = _tools[index]
	var from_pos: Vector3 = _agent_body.global_transform.origin
	var to_pos: Vector3 = target.global_transform.origin
	var distance: float = from_pos.distance_to(to_pos)
	if distance > reach_on(index, target):
		return  # Stays switched on; cycles resume once back in range (or near enough to lock through jamming).
	if friend_in_the_way(target, tool_template.tool_type):
		_hold(index)  # Holds fire (and power) while a friend is in the line
		return
	if not _agent_body.try_spend_power(tool_template.power_per_cycle):
		return  # Stays switched on: fires again once the capacitor has the charge

	var fc: float = 1.0 + _fire_control_bonus()
	var target_velocity = target.get("linear_velocity")  # Rocks are static
	var angular: float = compute_angular_velocity(
		from_pos, _agent_body.linear_velocity, to_pos, target_velocity if target_velocity is Vector3 else Vector3.ZERO
	)
	var quality: float = tool_template.get_hit_quality(distance / fc, angular / fc)
	var damage: float = tool_template.damage * quality
	_cycle_timers[index] = tool_template.cycle_time
	_last_cycle_ms = OS.get_ticks_msec()
	var blocker = find_blocker(target)
	if blocker != null:
		_hit_body(blocker, from_pos, damage)
		emit_signal("tool_blocked", index, target, blocker)
		return
	_hit_body(target, from_pos, damage)
	emit_signal("tool_cycled", index, target, quality, damage)


# The first body between this ship and the target's aim point, or null for a clear line. Hit
# surfaces never block (Constants.SHOT_BLOCK_MASK): the shooter's own sits round the ray's start.
func find_blocker(target: Spatial):
	if not _agent_body.is_inside_tree():
		return null
	var aim: Vector3 = target.get_random_aim_point() if target.has_method("get_random_aim_point") else target.global_transform.origin
	var hit: Dictionary = _agent_body.get_world().direct_space_state.intersect_ray(
		_agent_body.global_transform.origin, aim, [_agent_body], Constants.SHOT_BLOCK_MASK
	)
	if hit.empty() or hit.collider == target:
		return null
	return hit.collider


# A rock between this ship and `target`: missiles and cannons hold fire behind one (a laser's shot
# lands on it).
func rock_in_the_way(target: Spatial) -> bool:
	var blocker = find_blocker(target)
	return blocker != null and blocker is Node and blocker.is_in_group("asteroid")


# A live ship of this ship's faction near the line to `target` and nearer than it (Constants
# SHOT_FRIEND_*): lasers, missiles and cannons hold fire, the player's as anyone's.
func friend_in_the_way(target: Spatial, tool_type: String = "") -> bool:
	var faction = _agent_body.get("faction")
	if faction == null or str(faction) == "" or not _agent_body.is_inside_tree():
		return false
	var from: Vector3 = _agent_body.global_transform.origin
	var line: Vector3 = target.global_transform.origin - from
	var length: float = line.length()
	if length < 1.0:
		return false
	var direction: Vector3 = line / length
	var target_radius: float = target.get_apparent_radius() if target.has_method("get_apparent_radius") else 0.0
	var max_along: float = max(1.0, length - target_radius)
	var is_laser: bool = tool_type == "laser"
	for body in StepCache.group(_agent_body.get_tree(), "agent_body"):
		if not is_instance_valid(body) or body == _agent_body or body == target or body.get("is_wreck") != false or body.get("is_docked"):
			continue
		if not Partnership.are_same_side(_agent_body, body):
			continue
		var along: float = (body.global_transform.origin - from).dot(direction)
		if along <= 0.0 or along >= max_along:
			continue
		var size: float = body.get_apparent_radius() if body.has_method("get_apparent_radius") else 10.0
		var margin: float = size + (Constants.SHOT_FRIEND_LASER_CLEARANCE if is_laser else (Constants.SHOT_FRIEND_CLEARANCE + along * Constants.SHOT_FRIEND_CONE))
		if (from + direction * along).distance_to(body.global_transform.origin) < margin:
			return true
	return false


# Damages (if it can be damaged) and flashes whatever the shot lands on; a faint beam shows the
# shot either way (a miss too: it ends on the near side of what it was fired at).
func _hit_body(body: Spatial, from_pos: Vector3, damage: float) -> void:
	var hit_point: Vector3
	if damage > 0.0:
		hit_point = body.register_hit(from_pos, damage) if body.has_method("register_hit") else _find_hit_point(body)
		_spawn_hit_effect(body, hit_point, damage)
	else:
		hit_point = _find_hit_point(body)
	_spawn_beam(body, hit_point, damage)
	if body.has_method("apply_damage"):
		body.apply_damage(damage, _agent_body)


func _process_harpoon(index: int, target: Node) -> void:
	var tool_template = _tools[index]
	if not _tethers.has(index):
		_launch_harpoon(index, target, tool_template)
		return
	var tether = _tethers[index]
	if not is_instance_valid(tether):
		_tethers.erase(index)
		deactivate(index, "snapped")
		return
	if tether.retracting:
		deactivate(index, "snapped" if tether.snapped else "missed")  # Already winching in
		return
	if tether.launching:
		return  # Hook still in flight
	if not tether.is_reeled_in() or _cycle_timers.get(index, 0.0) > 0.0:
		return
	_cycle_timers[index] = tool_template.strip_interval / (1.0 + _winch_bonus())
	var wreck_tools = target.get_node_or_null("ToolController")
	if wreck_tools != null and not wreck_tools.has_method("recover_ammo_into"):
		wreck_tools = null
	if target.has_method("recover_lance_into") and target.recover_lance_into(_agent_body):
		emit_signal("lance_recovered", index)  # Lances that fit its own seat come out first, into the quiver
	elif wreck_tools != null and wreck_tools.recoverable_ammo_for(self) > 0:
		var rounds: Dictionary = wreck_tools.recover_ammo_into(self)  # Then missiles and rounds that fit its magazines
		emit_signal("ammo_recovered", rounds.index, rounds.rounds)
	elif _agent_body.get_free_cargo() <= 0:
		if not _hold_full_told.has(index):
			_hold_full_told[index] = true
			emit_signal("hold_full", index)
		return  # Hold full: keep towing.
	else:
		var taken: Dictionary = target.take_salvage(1)
		for commodity_id in taken:
			_stripped[index] = int(_stripped.get(index, 0)) + _agent_body.add_cargo(commodity_id, taken[commodity_id])
		if not taken.empty():
			emit_signal("salvage_stripped", index, taken)
	if (not target.has_method("get_salvage_units") or target.get_salvage_units() <= 0) and not (target.has_method("recoverable_lances_for") and target.recoverable_lances_for(_agent_body) > 0) \
			and not (wreck_tools != null and wreck_tools.recoverable_ammo_for(self) > 0):
		deactivate(index, "stripped")
		if is_instance_valid(target) and target.get("is_wreck") and (not target.has_method("is_player") or not target.is_player()) \
				and (not target.has_method("get_salvage_units") or target.get_salvage_units() <= 0) and target.has_method("despawn"):
			target.call_deferred("despawn")


func _launch_harpoon(index: int, target: Node, tool_template) -> void:
	if _cycle_timers.get(index, 0.0) > 0.0:
		return
	var winch: float = 1.0 + _winch_bonus()
	var max_range: float = tool_template.get_max_range() * winch
	var distance: float = _agent_body.global_transform.origin.distance_to(target.global_transform.origin)
	if distance > max_range:
		return  # Stays armed; launches once in reach.
	if not _agent_body.try_spend_power(tool_template.power_per_cycle):
		deactivate(index, "no_power")
		return
	var tether = Tether.new()
	tether.setup(
		_agent_body, target, distance, get_tether_min_length(_agent_body, target), tool_template.reel_speed * winch,
		tool_template.launch_speed, max_range * Constants.TETHER_LAUNCH_REACH_FACTOR
	)
	add_child(tether)
	_tethers[index] = tether
	_stripped[index] = 0
	_cycle_timers[index] = tool_template.strip_interval / winch
	emit_signal("tool_cycled", index, target, 1.0, 0.0)


func _process_scanner(index: int) -> void:
	if _cycle_timers.get(index, 0.0) > 0.0:
		return
	var tool_template = _tools[index]
	if not _agent_body.try_spend_power(tool_template.power_per_cycle):
		deactivate(index, "no_power")
		return
	_cycle_timers[index] = tool_template.cycle_time
	if _agent_body.is_inside_tree():
		var network = load("res://src/scenes/game_world/sector_layout/beacon_network.gd").of(_agent_body)
		if network != null and network.has_method("mark_discovery"):
			var sensors: float = _agent_body.get_sensor_strength() if _agent_body.has_method("get_sensor_strength") else Constants.LAW_BASE_SENSOR_STRENGTH
			var origin: Vector3 = _agent_body.global_transform.origin
			var by_player: bool = _agent_body.has_method("is_player") and _agent_body.is_player()
			for wreck in StepCache.group(get_tree(), "wreck"):
				if not is_instance_valid(wreck) or wreck.is_in_group("loose_lance") or wreck.is_in_group("ore_chunk") or not wreck.has_method("get_signature"):
					continue
				var salvage = wreck.get("salvage")
				if not (salvage is Dictionary) or salvage.empty():
					continue
				if origin.distance_to(wreck.global_transform.origin) <= wreck.get_signature() * sensors:
					network.mark_discovery(wreck.global_transform.origin, "Wreck Signal", by_player)
	emit_signal("tool_cycled", index, _agent_body, 1.0, 0.0)
	EventBus.emit_signal("scanner_pinged", _agent_body)


# Lasers are invisible in vacuum: the hit shows as a flash and vaporized hull material (and a faint
# beam, _spawn_beam(), as a gameplay cue).
func _spawn_hit_effect(target: Spatial, hit_point: Vector3, damage: float) -> void:
	if LaserHitEffect.intensity_for_damage(damage) <= 0.0 or not target.is_inside_tree() or WorldRendering.is_headless_sim(get_tree()):
		return
	var effect = LaserHitScene.instance()
	effect.damage = damage
	effect.outward = (_agent_body.global_transform.origin - hit_point).normalized()
	target.add_child(effect)
	effect.global_transform = Transform(Basis(), hit_point)  # Unscaled even on scaled bodies (asteroids)
	Interp.placed(effect)


func _spawn_pd_tracer(target: Spatial) -> void:
	if not is_instance_valid(target) or not target.is_inside_tree() or not _agent_body.is_inside_tree() or WorldRendering.is_headless_sim(get_tree()):
		return
	var from_pos: Vector3 = _agent_body.global_transform.origin
	var delta_pos: Vector3 = target.global_transform.origin - from_pos
	var dist: float = max(1.0, delta_pos.length())
	var dir: Vector3 = delta_pos / dist
	var speed: float = 1800.0
	var shell = ShellScript.new()
	shell.size = 0.45
	shell.visual_only = true
	shell.launch(_agent_body, target, from_pos + dir * (_apparent_radius(_agent_body) + 1.0), dir * speed, 0.0, clamp(dist / speed, 0.05, 0.4))


func _spawn_beam(body: Spatial, hit_point: Vector3, damage: float) -> void:
	if not body.is_inside_tree() or not _agent_body.is_inside_tree() or WorldRendering.is_headless_sim(get_tree()):
		return
	var heat: float = clamp(LaserHitEffect.intensity_for_damage(damage) / Constants.HIT_FX_HOT_INTENSITY, 0.0, 1.0)
	var beam = LaserBeam.new()
	beam.setup(_agent_body, body, hit_point, Constants.HIT_FX_COOL_COLOR.linear_interpolate(Constants.HIT_FX_HOT_COLOR, heat))
	_agent_body.add_child(beam)


# Fallback hit point for targets without register_hit: the side of their bounds facing this ship.
func _find_hit_point(target: Spatial) -> Vector3:
	if target.has_method("get_hull_point_facing"):
		return target.get_hull_point_facing(_agent_body.global_transform.origin)
	return target.global_transform.origin
