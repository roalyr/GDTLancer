# Offscreen: ships far from the player are resolved cheaply instead of flown (Constants OFFSCREEN_*).
# Past OFFSCREEN_RADIUS a ship leaves the physics (a static body: no integration, no navigation) and
# its AI, tools and lance stop, and its model and effects are not drawn; it keeps its place in the
# world, so it is still a marker that sensors pick up (Agent.detects, by its signature, as any ship)
# and brackets show. Back within
# OFFSCREEN_FULL_RADIUS it flies again, at the velocity it was given. Wrecks and ore chunks are only
# frozen. Docked ships are out of the physics anyway (Agent.dock_at) and keep their AI, so they undock
# on time, and are abstracted again once out.
# Every OFFSCREEN_TICK s each abstracted ship does one of, by the AI's own judgement where it has one:
#   trade  - a trader (ShipControllerAI.is_trader) with a trade to make and no reason to run: to the
#            station its AI would fly to (_pick_market: where its hold sells best, or where it buys
#            when empty) and docks there (sells, buys its next cargo);
#   home   - its hold full, its time up (Evolution) or its hull below its retreat level (genes):
#            to its station and docks there (sells, repairs, retires: as when flown), or a
#            traveller leaving the sector flies out to its jump point and goes;
#   fight  - the nearest enemy it detects: closes to OFFSCREEN_ENGAGE_RANGE, then deals its damage
#            per second times OFFSCREEN_HIT_SHARE through apply_damage (kills, wrecks, bounties and
#            standing as in a flown fight);
#   mine   - a prospector (ShipControllerAI.can_mine) near a rock gains OFFSCREEN_ORE_PER_SECOND;
#   patrol - to the beacon it chose (a haven NPC: BeaconNetwork; another when it has stayed
#            long enough), otherwise back toward the middle of its patrol.
# It moves at OFFSCREEN_SPEED_SHARE of its top speed. These rules are first guesses, to be fitted to
# what flown fights and runs do (the evolution logs). A life resolved off-screen in part is not
# scored by Evolution (mark_offscreen): the rules must not shape the presets.
# A child of AgentSystem; off in the evolution sim (everything is flown there).

extends Node
const Interp = preload("res://src/core/utils/interp.gd")

const NavigationSystem = preload("res://src/core/agents/components/navigation_system.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")

const MARKET_CACHE_TTL = 15.0  # s between full Dijkstra market re-evaluations for an offscreen trader

var enabled: bool = true
var _entries: Dictionary = {}  # Instance id -> {"body": WeakRef, "velocity": Vector3, "tick_left": s to its next resolution}
var _check_left: float = 0.0


func _ready() -> void:
	EventBus.connect("zone_unloading", self, "_on_zone_unloading")


# Timed as the profiler's "offscreen" section (FrameProfiler; free when none runs).
func _physics_process(delta: float) -> void:
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "offscreen")
	_tick(delta)
	FrameProfiler.end(tree, "offscreen")


func _tick(delta: float) -> void:
	if not enabled:
		return
	_check_left -= delta
	if _check_left <= 0.0:
		_check_left = Constants.OFFSCREEN_CHECK_INTERVAL
		check()
	_resolve_due(delta)


func is_offscreen(body: Node) -> bool:
	return is_instance_valid(body) and _entries.has(body.get_instance_id())


# Ships resolved off-screen now (wrecks and chunks, only frozen, not counted).
func count() -> int:
	var ships := 0
	for entry in _entries.values():
		var body = entry.body.get_ref()
		if is_instance_valid(body) and not body.get("is_wreck") and not body.get("is_docked"):
			ships += 1
	return ships


# Abstracts the far ships and restores the near ones.
func check() -> void:
	var player = GlobalRefs.player_agent_body
	if not (is_instance_valid(player) and player.is_inside_tree()):
		return
	var here: Vector3 = player.global_transform.origin
	for body in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(body) or body == player or not (body is RigidBody) or not body.is_inside_tree():
			continue
		var distance: float = here.distance_to(body.global_transform.origin)
		if _entries.has(body.get_instance_id()):
			if distance < Constants.OFFSCREEN_FULL_RADIUS:
				restore(body)
		elif distance > Constants.OFFSCREEN_RADIUS and _can_abstract(body):
			abstract(body)


func _can_abstract(body: Node) -> bool:
	if body.get("is_docked"):
		return false  # Out of the physics already; its AI undocks it on time
	var player = GlobalRefs.player_agent_body
	var controller = player.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME) if is_instance_valid(player) else null
	if controller != null and controller.get("escort_ward") == body:
		return false
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai != null and ai.has_method("player_role") and (ai.player_role() != "" or (ai.has_method("has_player_mate") and ai.has_player_mate())):
		return false  # Keep player interaction partners flown
	var tools = body.get_node_or_null("ToolController")
	return not (is_instance_valid(tools) and not tools.get("_tethers").empty())  # Towing: let the tow finish flown


func abstract(body: RigidBody) -> void:
	_entries[body.get_instance_id()] = {
		"body": weakref(body),
		"velocity": body.linear_velocity,
		"tick_left": randf() * Constants.OFFSCREEN_TICK,
		"collision_layer": body.collision_layer,
		"collision_mask": body.collision_mask,
	}
	body.mode = RigidBody.MODE_STATIC
	body.collision_layer = 0
	body.collision_mask = 0
	body.visible = false  # Not drawn either: zoomed in on, it would show frozen where it was
	if body.has_method("set_afterburner"):
		body.set_afterburner(false)
	if body.has_method("_set_hit_surface_enabled"):
		body._set_hit_surface_enabled(false)
	_set_flown(body, false)
	var uid: String = str(body.get("evo_uid")) if body.get("evo_uid") != null else ""
	if uid != "":
		Evolution.mark_offscreen(uid)


func restore(body: RigidBody) -> void:
	var entry: Dictionary = _entries.get(body.get_instance_id(), {})
	_entries.erase(body.get_instance_id())
	if not body.get("is_docked"):
		body.mode = RigidBody.MODE_RIGID
		body.sleeping = false
		body.collision_layer = int(entry.get("collision_layer", body.collision_layer))
		body.collision_mask = int(entry.get("collision_mask", body.collision_mask))
		body.linear_velocity = entry.get("velocity", Vector3.ZERO)
		if body.has_method("_should_enable_hit_surface") and body.has_method("_set_hit_surface_enabled"):
			body._set_hit_surface_enabled(body._should_enable_hit_surface())
		elif body.has_method("_set_hit_surface_enabled"):
			body._set_hit_surface_enabled(false)
	body.visible = not body.get("is_docked")  # Docked while off-screen: stays hidden (Agent.dock_at)
	_set_flown(body, true)


func _set_flown(body: Node, on: bool) -> void:
	var active: bool = on and not body.get("is_docked") and not body.get("is_wreck")
	body.set_physics_process(active)
	for name in [Constants.AI_CONTROLLER_NODE_NAME, Constants.PLATFORM_CONTROLLER_NODE_NAME, "NavigationSystem", "ToolController"]:
		var node = body.get_node_or_null(name)
		if node != null:
			var node_on: bool = active or (on and name in [Constants.AI_CONTROLLER_NODE_NAME, "NavigationSystem"] and body.get("is_docked"))
			node.set_physics_process(node_on)
			if name == "ToolController" and not active and node.has_method("deactivate_all"):
				node.deactivate_all("offscreen")
	for lance in (body.get_lances() if body.has_method("get_lances") else []):
		lance.set_physics_process(active)


# --- Resolution ---

# Every off-screen ship's resolution step of `dt` s, now.
func resolve(dt: float) -> void:
	for id in _entries.keys():
		_resolve_entry(id, dt)


# The ships whose OFFSCREEN_TICK is up, each resolved by it: each ship's tick runs from its own
# random phase (abstract), so the ships are worked out a few a step rather than all in one step a
# second (with twenty off-screen, that step ran ~27 ms on a desktop: a hitch every second on phones).
func _resolve_due(delta: float) -> void:
	for id in _entries.keys():
		var entry = _entries.get(id)
		if entry == null:
			continue  # Gone while another was resolved (docked, destroyed)
		entry.tick_left -= delta
		if entry.tick_left <= 0.0:
			entry.tick_left += Constants.OFFSCREEN_TICK
			_resolve_entry(id, Constants.OFFSCREEN_TICK)


func _resolve_entry(id: int, dt: float) -> void:
	var entry = _entries.get(id)
	if entry == null:
		return
	var body = entry.body.get_ref()
	if not is_instance_valid(body) or not body.is_inside_tree():
		_entries.erase(id)
		return
	if body.get("is_wreck") or body.get("is_docked"):
		entry.velocity = Vector3.ZERO
		return
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai == null:
		if body.get("is_platform"):
			_resolve_platform(body, dt)
		return
	_resolve_ship(body, ai, entry, dt)


func _resolve_platform(body: RigidBody, dt: float) -> void:
	var enemy = _nearest_enemy(body)
	if enemy != null and body.global_transform.origin.distance_to(enemy.global_transform.origin) <= Constants.OFFSCREEN_ENGAGE_RANGE:
		enemy.apply_damage(body.get_damage_per_second() * Constants.OFFSCREEN_HIT_SHARE * dt, body)


func _resolve_ship(body: RigidBody, ai: Node, entry: Dictionary, dt: float) -> void:
	var enemy = _nearest_enemy(body)
	var running: bool = enemy != null and ai._should_retreat()
	if not running and not ai.is_leaving() and not ai._due_home() and ai.has_method("is_trader") and ai.is_trader():
		if StepCache.in_world():
			entry["market_left"] = float(entry.get("market_left", 0.0)) - dt
			var cargo_free: int = body.get_free_cargo()
			if entry.get("market_left", 0.0) > 0.0 and entry.get("market_cargo_free", -1) == cargo_free:
				var cached_market = entry.get("market")
				if is_instance_valid(cached_market):
					_dock_at(body, ai, entry, dt, cached_market)
					return
				if entry.get("market_none", false):
					pass
				else:
					entry["market_left"] = 0.0
			if entry.get("market_left", 0.0) <= 0.0 or entry.get("market_cargo_free", -1) != cargo_free:
				if ai.has_trade_to_make():
					var picked = ai._pick_market()
					entry["market"] = picked
					entry["market_none"] = false
					entry["market_left"] = MARKET_CACHE_TTL
					entry["market_cargo_free"] = cargo_free
					_dock_at(body, ai, entry, dt, picked)
					return
				entry["market"] = null
				entry["market_none"] = true
				entry["market_left"] = MARKET_CACHE_TTL
				entry["market_cargo_free"] = cargo_free
		elif ai.has_trade_to_make():
			_dock_at(body, ai, entry, dt, ai._pick_market())
			return
	var going_home: bool = ai.is_leaving() or body.get_free_cargo() <= 0 or ai.hold_worth_hauling() or ai._due_home() or running
	if going_home:
		_go_home(body, ai, entry, dt, enemy)
		return
	if enemy != null and ai.can_mine() and body.global_transform.origin.distance_to(enemy.global_transform.origin) > Constants.OFFSCREEN_ENGAGE_RANGE:
		enemy = null  # A prospector minds its mining (ShipControllerAI.is_mining_work)
	if enemy != null:
		var distance: float = body.global_transform.origin.distance_to(enemy.global_transform.origin)
		if distance > Constants.OFFSCREEN_ENGAGE_RANGE:
			_move(body, entry, enemy.global_transform.origin, dt, Constants.OFFSCREEN_ENGAGE_RANGE * 0.8)
		else:
			entry.velocity = Vector3.ZERO
			enemy.apply_damage(body.get_damage_per_second() * Constants.OFFSCREEN_HIT_SHARE * dt, body)
		return
	if ai.can_mine():
		var rock: Spatial = _nearest_rock(body)
		if rock != null:
			var reach: float = rock.get_apparent_radius() + Constants.OFFSCREEN_MINE_RANGE
			if body.global_transform.origin.distance_to(rock.global_transform.origin) > reach:
				_move(body, entry, rock.global_transform.origin, dt, reach * 0.8)
			else:
				entry.velocity = Vector3.ZERO
				entry["ore"] = float(entry.get("ore", 0.0)) + Constants.OFFSCREEN_ORE_PER_SECOND * dt
				var units: int = int(min(floor(entry.ore), body.get_free_cargo()))
				if units > 0:
					var taken: int = rock.take_deposit(units) if rock.has_method("take_deposit") else units
					if taken > 0:
						body.add_cargo(rock.deposit_id if rock.get("deposit_id") != null else Constants.MINING_DEPOSIT, taken)
						entry.ore -= taken
					else:
						entry.ore = 0.0
			return
	var beacon = ai.get_beacon() if ai.has_method("get_beacon") else null
	if beacon != null:  # A haven NPC: to the beacon it chose, then on to the next
		if body.global_transform.origin.distance_to(beacon.global_transform.origin) <= Constants.BEACON_LOITER_RADIUS:
			ai._loiter_left -= dt
			if ai._loiter_left <= 0.0:
				ai._route = []
				ai._choose_beacon()
		_move(body, entry, beacon.global_transform.origin, dt, Constants.BEACON_LOITER_RADIUS)
		return
	if ai.has_method("roams") and ai.roams():
		ai._choose_beacon()
	_move(body, entry, ai._home_position, dt, Constants.OFFSCREEN_PATROL_RADIUS)


# To its station and docked there (a haven NPC), or out through its jump point (a traveller).
func _go_home(body: RigidBody, ai: Node, entry: Dictionary, dt: float, threat) -> void:
	if not ai._havens.empty():
		_dock_at(body, ai, entry, dt, ai._pick_refuge(threat))
		return
	if body.global_transform.origin.distance_to(ai._home_point) <= Constants.AI_DEPART_ARRIVAL_DISTANCE:
		_entries.erase(body.get_instance_id())
		body.despawn()  # Out of the sector (Traffic takes it from here)
		return
	_move(body, entry, ai._home_point, dt, 0.0)


# To `station` and docked there (sells, repairs or retires, as when flown); none: back toward the
# middle of its patrol.
func _dock_at(body: RigidBody, ai: Node, entry: Dictionary, dt: float, station) -> void:
	if not is_instance_valid(station):
		_move(body, entry, ai._home_position, dt, 0.0)
		return
	var dock_point: Vector3 = station.get_undock_position()
	if body.global_transform.origin.distance_to(dock_point) <= Constants.HAVEN_DOCK_DISTANCE:
		ai._dock(station, true)
		entry.erase("market")
		entry.erase("market_left")
		entry.erase("market_none")
		if is_instance_valid(body) and body.is_inside_tree() and body.get("is_docked"):
			restore(body)  # Docked ships keep their AI (it undocks them)
		return
	_move(body, entry, dock_point, dt, 0.0)


# Toward `point` at OFFSCREEN_SPEED_SHARE of top speed (at most its cruise when cruising), stopping `short` m from it; faces its way.
# It steers round obstacles as a flown ship does (NavigationSystem.compute_avoidance) and never ends
# a step inside one; an obstacle round the point itself (a station round its dock point) is let be.
func _move(body: RigidBody, entry: Dictionary, point: Vector3, dt: float, short: float) -> void:
	var here: Vector3 = body.global_transform.origin
	var offset: Vector3 = point - here
	var distance: float = offset.length() - short
	if distance <= 1.0:
		entry.velocity = Vector3.ZERO
		return
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	var top: float = body.get_top_speed() * Constants.OFFSCREEN_SPEED_SHARE
	if ai != null and ai.has_method("is_cruising") and ai.is_cruising():
		top = min(top, ai.cruise_speed())  # In no hurry, as flown (ShipControllerAI.is_cruising)
	var speed: float = min(top, distance / max(dt, 0.001))
	var own_radius: float = body.get_apparent_radius() if body.has_method("get_apparent_radius") else 10.0
	var obstacle_tree: Array = NavigationSystem.get_obstacle_index(get_tree()).tree
	var heading: Vector3 = offset.normalized()
	var push: Vector3 = NavigationSystem.avoidance_for_point(here, heading * max(speed, Constants.NAV_AVOID_MIN_SPEED), own_radius, obstacle_tree, point, body)
	heading = (heading + push * Constants.OFFSCREEN_AVOID_GAIN).normalized()
	var active_hazards: Array = []
	for hazard in StepCache.group(get_tree(), "hazard"):
		if is_instance_valid(hazard) and hazard is Spatial and hazard.get("radius") != null and float(hazard.radius) > 0.0:
			if point.distance_to(hazard.global_transform.origin) > float(hazard.radius) + own_radius:
				active_hazards.append(hazard)
	if not active_hazards.empty():
		var hazard_threats: Array = []
		NavigationSystem._hazard_threats(here, heading, max(distance, speed * Constants.NAV_AVOID_LOOKAHEAD_TIME), own_radius, active_hazards, hazard_threats)
		if not hazard_threats.empty():
			var steered: Vector3 = NavigationSystem.steer_round(here, heading * max(speed, Constants.NAV_AVOID_MIN_SPEED), hazard_threats, entry.get("velocity", Vector3.ZERO))
			if steered.length_squared() > 0.0001:
				heading = steered.normalized()
	var origin: Vector3 = _outside_hazards(_outside_obstacles_tree(here + heading * speed * dt, own_radius, obstacle_tree, point, body), own_radius, active_hazards)
	var velocity: Vector3 = (origin - here) / max(dt, 0.001)
	if velocity.length_squared() < 0.0001:
		entry.velocity = Vector3.ZERO
		return
	var facing: Vector3 = velocity.normalized()
	var up: Vector3 = Vector3.UP if abs(facing.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	body.global_transform = Transform(Basis(), origin).looking_at(origin + facing, up)
	Interp.placed(body)
	entry.velocity = velocity


# `at`, moved out onto the surface of any obstacle in `items` (cluster tree) it is inside.
static func _outside_obstacles_tree(at: Vector3, own_radius: float, items: Array, dest_point: Vector3, exclude) -> Vector3:
	for item in items:
		if item.size() > 3:
			var keep_cluster: float = item[1] + item[2] + own_radius
			if (at - item[0]).length_squared() < keep_cluster * keep_cluster:
				at = _outside_obstacles_tree(at, own_radius, item[3], dest_point, exclude)
			continue
		if item[2] == exclude:
			continue
		var keep: float = item[1] + own_radius
		if dest_point.distance_squared_to(item[0]) <= keep * keep:
			continue
		var from_centre: Vector3 = at - item[0]
		if from_centre.length() < keep:
			at = item[0] + (from_centre.normalized() if from_centre.length_squared() > 0.01 else Vector3.UP) * keep
	return at


# `at`, moved out onto the surface of any obstacle it is inside (by the ship's own radius too).
static func _outside_obstacles(at: Vector3, own_radius: float, obstacles: Array) -> Vector3:
	for obstacle in obstacles:
		var from_centre: Vector3 = at - obstacle[0]
		var keep: float = obstacle[1] + own_radius
		if from_centre.length() < keep:
			at = obstacle[0] + (from_centre.normalized() if from_centre.length_squared() > 0.01 else Vector3.UP) * keep
	return at


# `at`, moved outside every hazard's keep-out sphere (radius + own_radius + HAZARD_AVOID_MARGIN).
# Uses iterative relaxation so overlapping hazards of differing radii all resolve cleanly.
static func _outside_hazards(at: Vector3, own_radius: float, hazards: Array) -> Vector3:
	for _pass in range(8):
		var push := Vector3.ZERO
		var count := 0
		for hazard in hazards:
			var centre: Vector3 = hazard.global_transform.origin
			var keep: float = float(hazard.radius) + own_radius + Constants.HAZARD_AVOID_MARGIN
			var from_centre: Vector3 = at - centre
			var dist: float = from_centre.length()
			if dist < keep:
				var outward: Vector3 = from_centre.normalized() if dist > 0.01 else Vector3.UP
				push += outward * (keep - dist)
				count += 1
		if count == 0:
			break
		at += push if count == 1 else (push / float(count))
	return at


func _nearest_enemy(body: RigidBody) -> Node:
	var best: Node = null
	var best_dist_sq: float = INF
	var here: Vector3 = body.global_transform.origin
	for other in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(other) or other == body or other.get("is_wreck") != false or other.get("is_docked") or other.get("is_platform") or not other.has_method("apply_damage"):
			continue
		var dist_sq: float = here.distance_squared_to(other.global_transform.origin)
		if dist_sq < best_dist_sq and body.is_enemy_of(other) and body.detects(other):
			best = other
			best_dist_sq = dist_sq
	return best


func _nearest_rock(body: RigidBody) -> Spatial:
	var best: Spatial = null
	var best_distance: float = Constants.AI_MINE_SEARCH_RANGE
	var here: Vector3 = body.global_transform.origin
	for rock in StepCache.group(get_tree(), "mineable"):
		if not is_instance_valid(rock):
			continue
		var distance: float = here.distance_to(rock.global_transform.origin) - rock.get_apparent_radius()
		if distance >= best_distance:
			continue
		if rock.has_method("get_deposit") and rock.get_deposit() <= 0:
			continue
		best = rock
		best_distance = distance
	return best


func _on_zone_unloading(_zone) -> void:
	_entries.clear()
