# BeaconNetwork: a sector's beacons as the AI's map (Constants SECTOR LAYOUT ... block). It keeps
# their numbers (heat from fire near them, traffic from ships passing, each faction's last visit
# and presence, a field's ore), plans routes over them and chooses where an NPC goes next.
#
# Routes: every beacon is linked to every other (no distance cut-off). A link costs its flying time
# plus, by the ship's caution, its ends' heat and the hull a hazard would take on the way, so a
# clear straight line always wins: fearless ships go straight and careful ones go round a star or
# a fight. A link straight through a planet or moon (register_solid) is no link at all: routes go
# round by the beacons beside it (the landmarks over every body). One plan (Dijkstra from the ship) gives the cost to every beacon, and the path to the
# one chosen.
# Choices, by job: "patrol" (armed faction ships), "hunt" (raiders), "scavenge" (unarmed), "mine"
# (prospectors); see Constants CHOICE_*. Each beacon's interest over its route cost: the best one.
# Distress: a mayday (call_distress) is a beacon for a while; its faction's patrols are drawn to it,
# its enemies too, as to a raid. Patrolling ships choose again when one is called (distress_serial).
# Simple rules, so the patterns are the AI's own: patrols drawn to trouble, raiders to busy
# beacons patrols have left, miners to rich fields that are not hot, careful haulers round danger.

extends Node
const Interp = preload("res://src/core/utils/interp.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")

const Wages = preload("res://src/core/systems/wages.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const Standing = preload("res://src/core/systems/standing.gd")
const Relation = preload("res://src/core/systems/relation.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const BeaconScript = preload("res://src/scenes/game_world/sector_layout/beacon.gd")

var time: float = 0.0  # s this network has run
var beacons: Array = []
var hazards: Array = []
var solids: Array = []  # [centre, radius] of the planets and moons a straight leg must not cross
var play_center: Vector3 = Vector3.ZERO
var play_radius: float = INF
var _since_update: float = 0.0
var _since_values: float = INF
var _at: Dictionary = {}  # Ship instance id -> the beacon it was last counted at
var _links_table: Array = []  # Flat n*n cache of [length, hazard exposure, blocked]
var _links_dirty: bool = true
var _beacon_origins: PoolVector3Array = PoolVector3Array()
var _links_count: int = 0
var distress_serial: int = 0  # Counts maydays called: a patrol that has not seen the latest chooses again
var _last_discovery_time: float = -INF  # Sector time of the last new NPC discovery beacon
var bounty_sightings: Dictionary = {}  # ship instance_id -> {"ship": WeakRef, "by_faction": {faction_id: {"place": String, "beacon": Node, "pos": Vector3, "time": float}}}


func _ready() -> void:
	add_to_group("beacon_network")
	EventBus.connect("agent_damaged", self, "_on_agent_damaged")
	EventBus.connect("agent_disabled", self, "_on_agent_disabled")


func register(beacon: Node) -> void:
	beacons.append(beacon)
	_links_dirty = true


func register_hazard(hazard: Node) -> void:
	hazards.append(hazard)
	_links_dirty = true


func register_solid(centre: Vector3, radius: float) -> void:
	solids.append([centre, radius])
	_links_dirty = true


# Whether the straight leg from `from` to `to` passes through a solid. An end already close to one
# (a ship pinned against a planet) may leave or reach it along any leg that comes no deeper in.
func blocked(from: Vector3, to: Vector3) -> bool:
	var leg: Vector3 = to - from
	var length_squared: float = leg.length_squared()
	for solid in solids:
		var keep: float = solid[1] * Constants.ROUTE_SOLID_MARGIN
		var along: float = clamp((solid[0] - from).dot(leg) / length_squared, 0.0, 1.0) if length_squared > 0.0 else 0.0
		var closest: float = (from + leg * along).distance_to(solid[0])
		var from_distance: float = from.distance_to(solid[0])
		var to_distance: float = to.distance_to(solid[0])
		if from_distance < keep or to_distance < keep:
			if closest < min(from_distance, to_distance) - 1.0:
				return true
		elif closest < keep:
			return true
	return false


# The network of the sector `node` is in, or null.
static func of(node: Node):
	if not is_instance_valid(node) or not node.is_inside_tree():
		return null
	var found: Array = StepCache.group(node.get_tree(), "beacon_network")
	return found[0] if not found.empty() else null


# --- Numbers ---

func _physics_process(delta: float) -> void:
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "beacons")
	time += delta
	_since_update += delta
	_since_values += delta
	if _since_update >= Constants.BEACON_UPDATE_INTERVAL:
		_update(_since_update)
		_since_update = 0.0
	if _since_values >= Constants.BEACON_FIELD_VALUE_INTERVAL:
		_since_values = 0.0
		_count_fields()
	FrameProfiler.end(tree, "beacons")


func _update(dt: float) -> void:
	for beacon in beacons.duplicate():
		if beacon.expires <= time:
			_remove(beacon)
	var heat_keep: float = pow(0.5, dt / Constants.BEACON_HEAT_HALF_LIFE)
	var traffic_keep: float = pow(0.5, dt / Constants.BEACON_TRAFFIC_HALF_LIFE)
	for beacon in beacons:
		beacon.heat *= heat_keep
		beacon.traffic *= traffic_keep
		beacon.presence = {}
	var active_ids := {}
	for body in StepCache.group(get_tree(), "agent_body"):
		if not is_instance_valid(body):
			continue
		if body.get("is_wreck") != false or body.get("is_docked") or not body.has_method("apply_damage"):
			continue
		var id: int = body.get_instance_id()
		active_ids[id] = true
		var is_player: bool = body.has_method("is_player") and body.is_player()
		var faction: String = str(body.get("faction"))
		var escort_faction: String = Wages.on_escort(body, dt)  # Escorting a worker is duty, paid as patrol time is
		Evolution.on_position(body)  # Trespassing (the records)
		var pos: Vector3 = body.global_transform.origin
		var beacon = nearest(pos, Constants.BEACON_TRAFFIC_RADIUS, true)
		var prev = _at.get(id)
		if beacon == null and is_instance_valid(prev) and prev in beacons and pos.distance_to(prev.global_transform.origin) <= Constants.BEACON_TRAFFIC_EXIT_RADIUS:
			beacon = prev  # Hysteresis: stay at picket until past BEACON_TRAFFIC_EXIT_RADIUS
		var patrol_credited_faction: String = escort_faction
		if beacon == null:
			if is_player and is_instance_valid(prev) and prev.kind == "patrol" and prev.get_meta("patrol_announced", false):
				prev.set_meta("patrol_announced", false)
				EventBus.emit_signal("announcement", Strings.t("msg.left_patrol", [prev.get_display_name()]), "info")
			_at.erase(id)
		else:
			beacon.presence[faction] = int(beacon.presence.get(faction, 0)) + 1
			beacon.last_visit[faction] = time
			var arrived: bool = prev != beacon
			if arrived:
				_at[id] = beacon
				beacon.traffic += 1.0
				if is_player:
					beacon.set_meta("patrol_announced", false)
			var can_announce_patrol: bool = arrived or (is_player and beacon.kind == "patrol" and not beacon.get_meta("patrol_announced", false))
			if beacon.kind != "patrol" or beacon.faction != escort_faction:
				var before_time: float = float((body.get_meta("patrol_time") if body.has_meta("patrol_time") else {}).get(beacon.faction, 0.0))
				Wages.on_patrol(body, beacon, dt, can_announce_patrol)
				var after_time: float = float((body.get_meta("patrol_time") if body.has_meta("patrol_time") else {}).get(beacon.faction, 0.0))
				if is_player and after_time > before_time:
					beacon.set_meta("patrol_announced", true)
					patrol_credited_faction = beacon.faction
		if is_player and not GameState.player_patrol_factions.empty():
			for station in StepCache.group(get_tree(), "dockable_station"):
				if not is_instance_valid(station) or not station.is_inside_tree():
					continue
				var st_faction: String = str(station.get("faction")) if station.get("faction") != null else ""
				if st_faction in GameState.player_patrol_factions and st_faction != patrol_credited_faction:
					if pos.distance_to(station.global_transform.origin) <= Constants.BEACON_TRAFFIC_RADIUS:
						Wages.on_station_patrol(body, station, dt)
						patrol_credited_faction = st_faction
	for old_id in _at.keys():
		if not active_ids.has(old_id):
			_at.erase(old_id)
	update_bounty_sightings()


func _count_fields() -> void:
	var rocks: Array = StepCache.group(get_tree(), "mineable")
	for beacon in beacons:
		if beacon.kind != "field":
			continue
		var total := 0
		for rock in rocks:
			if not is_instance_valid(rock):
				continue
			if rock.global_transform.origin.distance_to(beacon.global_transform.origin) <= beacon.radius + Constants.BEACON_LOITER_RADIUS:
				total += rock.get_deposit()
		beacon.value = total


# Hull lost to someone's fire: heat at the nearest beacon (a share of the victim's hull).
func _on_agent_damaged(body, amount, source) -> void:
	if not is_instance_valid(source) or source == body or not is_instance_valid(body) or not body.is_inside_tree():
		return
	var beacon = nearest(body.global_transform.origin, Constants.BEACON_HEAT_RADIUS)
	if beacon != null:
		beacon.heat += min(float(amount), float(body.hull_max)) / max(float(body.hull_max), 1.0)


func _on_agent_disabled(body) -> void:
	clear_bounty_sightings(body)
	if not is_instance_valid(body) or not body.is_inside_tree() or body.is_in_group("ore_chunk"):
		return
	var beacon = nearest(body.global_transform.origin, Constants.BEACON_HEAT_RADIUS)
	if beacon != null:
		beacon.heat += Constants.BEACON_HEAT_PER_KILL


# The beacon nearest `point` within `within` m (a field: within its radius, if that is more), or null.
func nearest(point: Vector3, within: float = INF, by_radius: bool = false):
	var best = null
	var best_distance: float = INF
	for beacon in beacons:
		var distance: float = point.distance_to(beacon.global_transform.origin)
		var reach: float = max(within, beacon.radius) if by_radius else within
		if distance <= reach and distance < best_distance:
			best = beacon
			best_distance = distance
	return best


# --- Bounty sightings (faction-scoped intel) ---

func _nearest_place(pos: Vector3) -> Dictionary:
	var best_name: String = ""
	var best_beacon: Node = null
	var best_dist_sq: float = INF
	var tree: SceneTree = get_tree() if is_inside_tree() else null
	if tree != null:
		for station in StepCache.group(tree, "dockable_station"):
			if not is_instance_valid(station) or not station.is_inside_tree():
				continue
			var d_sq: float = pos.distance_squared_to(station.global_transform.origin)
			if d_sq < best_dist_sq:
				var st_name: String = str(station.get("station_name")) if station.get("station_name") != null else ""
				if st_name == "":
					st_name = str(station.name)
				best_dist_sq = d_sq
				best_name = st_name
				best_beacon = _nearest_permanent_beacon(station.global_transform.origin)
	for beacon in beacons:
		if not is_instance_valid(beacon):
			continue
		if not (beacon.kind in ["patrol", "field", "landmark", "entry", "haven"]):
			continue
		var d_sq: float = pos.distance_squared_to(beacon.global_transform.origin)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best_name = beacon.get_display_name() if beacon.has_method("get_display_name") else str(beacon.name)
			best_beacon = beacon
	if tree != null:
		for jp in StepCache.group(tree, "jump_point"):
			if not is_instance_valid(jp) or not jp.is_inside_tree():
				continue
			var d_sq: float = pos.distance_squared_to(jp.global_transform.origin)
			if d_sq < best_dist_sq:
				var jp_name: String = ""
				for prop in ["jump_name", "display_name"]:
					var val = jp.get(prop)
					if val != null and str(val) != "":
						jp_name = str(val)
						break
				if jp_name == "":
					jp_name = str(jp.name)
				best_dist_sq = d_sq
				best_name = jp_name
				best_beacon = _nearest_permanent_beacon(jp.global_transform.origin)
	if best_name == "":
		best_name = Strings.t("bounty.deep_space")
	return {"place": best_name, "beacon": best_beacon}


func _nearest_permanent_beacon(pos: Vector3) -> Node:
	var best: Node = null
	var best_dist_sq: float = INF
	for beacon in beacons:
		if not is_instance_valid(beacon):
			continue
		if not (beacon.kind in ["patrol", "field", "landmark", "entry", "haven"]):
			continue
		var d_sq: float = pos.distance_squared_to(beacon.global_transform.origin)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best = beacon
	return best


func report_bounty_sighting(ship: Node, faction: String, at: Vector3 = Vector3.ZERO, use_custom_pos: bool = false) -> void:
	if not is_instance_valid(ship) or ship.get("is_wreck") != false or ship.get("is_docked"):
		return
	if faction == "" or not Standing.has_standing(faction):
		return
	var pos: Vector3 = at if use_custom_pos else ship.global_transform.origin
	var near: Dictionary = _nearest_place(pos)
	var id: int = ship.get_instance_id()
	if not bounty_sightings.has(id):
		bounty_sightings[id] = {"ship": weakref(ship), "by_faction": {}}
	bounty_sightings[id].ship = weakref(ship)
	bounty_sightings[id].by_faction[faction] = {
		"place": str(near.place),
		"beacon": near.beacon,
		"pos": pos,
		"time": GameState.world_time,
	}


func clear_bounty_sightings(ship: Node) -> void:
	if is_instance_valid(ship):
		bounty_sightings.erase(ship.get_instance_id())


func freshest_bounty_sighting(ship: Node, factions: Array) -> Dictionary:
	if not is_instance_valid(ship):
		return {}
	var id: int = ship.get_instance_id()
	if not bounty_sightings.has(id):
		return {}
	var by_faction: Dictionary = bounty_sightings[id].by_faction
	var best_faction: String = ""
	var best_rec: Dictionary = {}
	var best_time: float = -INF
	var now: float = GameState.world_time
	for f in factions:
		var fid: String = str(f)
		if not by_faction.has(fid):
			continue
		var rec: Dictionary = by_faction[fid]
		var age: float = max(0.0, now - float(rec.time))
		if age > Constants.BOUNTY_INTEL_TTL:
			continue
		if float(rec.time) > best_time:
			best_time = float(rec.time)
			best_faction = fid
			best_rec = rec
	if best_faction == "":
		return {}
	return {
		"faction": best_faction,
		"place": str(best_rec.place),
		"beacon": best_rec.beacon,
		"pos": best_rec.pos,
		"time": best_time,
		"age": max(0.0, now - best_time),
	}


func update_bounty_sightings(tree: SceneTree = null) -> void:
	var t: SceneTree = tree if tree != null else (get_tree() if is_inside_tree() else null)
	if t == null:
		return
	var now: float = GameState.world_time
	for id in bounty_sightings.keys():
		var entry: Dictionary = bounty_sightings[id]
		var ref: WeakRef = entry.ship
		var s = ref.get_ref() if ref != null else null
		if not is_instance_valid(s) or s.get("is_wreck") != false or s.get("is_docked"):
			bounty_sightings.erase(id)
			continue
		var by_faction: Dictionary = entry.by_faction
		for f in by_faction.keys():
			if now - float(by_faction[f].time) > Constants.BOUNTY_INTEL_TTL:
				by_faction.erase(f)
		if by_faction.empty():
			bounty_sightings.erase(id)
	var bodies: Array = []
	for body in StepCache.group(t, "agent_body"):
		if is_instance_valid(body) and body.get("is_wreck") == false and not body.get("is_docked"):
			bodies.append(body)
	var wanted_list: Array = []
	var fkeys: Array = TemplateDatabase.factions.keys()
	for s in bodies:
		if Bounty.is_platform(s):
			continue
		var posted: Dictionary = Bounty.postings(s)
		var sf = s.get("faction")
		var interested: Array = []
		for f in fkeys:
			if not Standing.has_standing(f):
				continue
			if float(posted.get(f, 0.0)) > 0.0 or (sf in TemplateDatabase.factions[f].get("enemies", [])):
				interested.append(str(f))
		if not interested.empty():
			wanted_list.append({"ship": s, "factions": interested})
	if wanted_list.empty():
		return
	for station in StepCache.group(t, "dockable_station"):
		if not is_instance_valid(station) or not station.is_inside_tree():
			continue
		var st_faction: String = str(station.get("faction")) if station.get("faction") != null else ""
		if st_faction == "":
			st_faction = Havens.faction_of(str(station.get("location_id")))
		if st_faction == "" or not Standing.has_standing(st_faction):
			continue
		var st_pos: Vector3 = station.global_transform.origin
		for w in wanted_list:
			if not (st_faction in w.factions):
				continue
			var ws: Node = w.ship
			if not ws.has_method("get_signature"):
				continue
			var reach: float = ws.get_signature() * Constants.BOUNTY_STATION_SENSOR_STRENGTH
			if st_pos.distance_squared_to(ws.global_transform.origin) <= reach * reach:
				report_bounty_sighting(ws, st_faction)
	for obs in bodies:
		var rep_factions: Array = []
		if obs.has_method("is_player") and obs.is_player():
			for f in fkeys:
				if Standing.has_standing(f) and (Standing.of(f) >= Constants.STANDING_FRIENDLY or (f in GameState.player_patrol_factions)):
					rep_factions.append(str(f))
		else:
			var of = obs.get("faction")
			if of is String and Standing.has_standing(of):
				rep_factions.append(of)
		if rep_factions.empty():
			continue
		for w in wanted_list:
			var ws: Node = w.ship
			if ws == obs or Bounty.same_side(obs, ws):
				continue
			var overlap: Array = []
			for f in rep_factions:
				if f in w.factions:
					overlap.append(f)
			if overlap.empty():
				continue
			if obs.has_method("detects") and obs.detects(ws):
				for f in overlap:
					report_bounty_sighting(ws, f)


func _bounty_lead_bonus(beacon: Node, ship: Dictionary) -> float:
	var faction: String = str(ship.get("faction", ""))
	if faction == "" or TemplateDatabase.factions.get(faction, {}).get("no_standing", false):
		return 0.0
	var now: float = GameState.world_time
	var keen: float = float(ship.get("keen", 1.0))
	var best: float = 0.0
	for entry in bounty_sightings.values():
		var ref: WeakRef = entry.ship
		var target = ref.get_ref() if ref != null else null
		if not is_instance_valid(target) or target.get("is_wreck") != false or target.get("is_docked"):
			continue
		if str(target.get("faction")) == faction:
			continue
		var posted: Dictionary = Bounty.postings(target)
		var tf = target.get("faction")
		var by_faction: Dictionary = entry.by_faction
		for f in by_faction:
			var rec: Dictionary = by_faction[f]
			if rec.beacon != beacon:
				continue
			var age: float = now - float(rec.time)
			if age > Constants.BOUNTY_INTEL_TTL:
				continue
			if not Bounty.faction_pays_faction(str(f), faction):
				continue
			var has_price: bool = float(posted.get(f, 0.0)) > 0.0 or (tf in TemplateDatabase.factions.get(f, {}).get("enemies", []))
			if not has_price:
				continue
			var fresh: float = clamp(1.0 - max(0.0, age) / Constants.BOUNTY_INTEL_TTL, 0.0, 1.0)
			best = max(best, Constants.CHOICE_BOUNTY_LEAD * fresh * keen)
	return best


# --- Distress ---

# A mayday from a ship of `faction` at `at` (Constants DISTRESS_*): a distress beacon there, or the
# one already near it renewed. Returns it.
func call_distress(faction: String, at: Vector3, caller_name: String) -> Node:
	distress_serial += 1
	for beacon in beacons:
		if beacon.kind == "distress" and beacon.faction == faction and beacon.global_transform.origin.distance_to(at) <= Constants.DISTRESS_MERGE:
			beacon.expires = time + Constants.DISTRESS_TIME
			return beacon
	var beacon = BeaconScript.new()
	beacon.name = "Beacon_Distress_%d" % distress_serial
	beacon.kind = "distress"
	beacon.faction = faction
	beacon.beacon_name = "Mayday " + caller_name
	beacon.player_visible = true  # Heard on the common frequency
	beacon.expires = time + Constants.DISTRESS_TIME
	var holder: Node = get_parent() if get_parent() is Spatial else self
	holder.add_child(beacon)
	beacon.global_transform.origin = at
	Interp.placed(beacon)
	register(beacon)
	EventBus.emit_signal("debris_spawned", beacon)  # Its bracket: the HUD brackets a zone's targets only as it loads
	return beacon


# Temporary POI beacon dropped by an Active Scanner when it detects a cold wreck.
func mark_discovery(at: Vector3, label: String = "Wreck Signal", by_player: bool = false) -> Node:
	distress_serial += 1
	var discovery_count := 0
	var oldest_discovery: Node = null
	for beacon in beacons:
		if beacon.kind != "discovery":
			continue
		if beacon.global_transform.origin.distance_to(at) <= Constants.DISCOVERY_BEACON_MERGE:
			beacon.expires = time + Constants.DISCOVERY_BEACON_TIME
			return beacon
		discovery_count += 1
		if oldest_discovery == null or beacon.expires < oldest_discovery.expires:
			oldest_discovery = beacon
	if not by_player and time - _last_discovery_time < Constants.DISCOVERY_BEACON_COOLDOWN:
		return null
	if discovery_count >= Constants.DISCOVERY_BEACON_MAX:
		if not by_player or oldest_discovery == null:
			return null
		_remove(oldest_discovery)
	_last_discovery_time = time
	var beacon = BeaconScript.new()
	beacon.name = "Beacon_Discovery_%d" % distress_serial
	beacon.kind = "discovery"
	beacon.beacon_name = label
	beacon.player_visible = true
	beacon.expires = time + Constants.DISCOVERY_BEACON_TIME
	var holder: Node = get_parent() if get_parent() is Spatial else self
	holder.add_child(beacon)
	beacon.global_transform.origin = at
	Interp.placed(beacon)
	register(beacon)
	EventBus.emit_signal("debris_spawned", beacon)
	return beacon


func _remove(beacon: Node) -> void:
	beacons.erase(beacon)
	_links_dirty = true
	for id in _at.keys():
		if _at[id] == beacon:
			_at.erase(id)
	beacon.queue_free()


# --- Routes ---

# Hull a straight flight from `from` to `to` would lose to hazards, times the speed.
func exposure(from: Vector3, to: Vector3) -> float:
	var total := 0.0
	for hazard in hazards:
		if is_instance_valid(hazard):
			total += hazard.exposure(from, to)
	return total


func _ensure_links() -> void:
	var n: int = beacons.size()
	if not _links_dirty and n == _links_count:
		return
	_links_dirty = false
	_links_count = n
	_beacon_origins = PoolVector3Array()
	_beacon_origins.resize(n)
	for i in range(n):
		_beacon_origins[i] = beacons[i].global_transform.origin
	_links_table = []
	_links_table.resize(n * n)


func _link(i: int, j: int) -> Array:
	var idx: int = i * _links_count + j if i <= j else j * _links_count + i
	var cached = _links_table[idx]
	if cached == null:
		var a: Vector3 = _beacon_origins[i]
		var b: Vector3 = _beacon_origins[j]
		cached = [a.distance_to(b), exposure(a, b), blocked(a, b)]
		_links_table[idx] = cached
	return cached


# Cost (s) of a link `length` m long with `hazard` exposure, between ends of heat `heat`.
static func link_cost(length: float, hazard: float, heat: float, speed: float, caution: float, hull_max: float) -> float:
	var care: float = max(0.0, caution) / Constants.AI_AVOID_SHARE
	var damage_share: float = hazard / max(speed, 1.0) / max(hull_max, 1.0)
	if damage_share >= Constants.ROUTE_HAZARD_LETHAL_SHARE:
		return INF
	var hazard_care: float = max(1.0, care)
	return length / max(speed, 1.0) + care * Constants.ROUTE_HEAT_COST * heat + hazard_care * Constants.ROUTE_DAMAGE_COST * damage_share


# Dijkstra from `from` over the beacons: {"cost": [s to each beacon], "prev": [index before it, -1:
# from the start]}. The start links to every beacon.
func plan(from: Vector3, speed: float, caution: float, hull_max: float) -> Dictionary:
	_ensure_links()
	var n: int = beacons.size()
	var cost: Array = []
	var prev: Array = []
	var done: Array = []
	for i in range(n):
		var at: Vector3 = _beacon_origins[i]
		cost.append(INF if blocked(from, at) else link_cost(from.distance_to(at), exposure(from, at), beacons[i].heat * 0.5, speed, caution, hull_max))
		prev.append(-1)
		done.append(false)
	for _step in range(n):
		var u: int = -1
		for i in range(n):
			if not done[i] and cost[i] < INF and (u < 0 or cost[i] < cost[u]):
				u = i
		if u < 0:
			break
		done[u] = true
		for v in range(n):
			if done[v]:
				continue
			var link: Array = _link(u, v)
			if link[2]:
				continue
			var through: float = cost[u] + link_cost(link[0], link[1], (beacons[u].heat + beacons[v].heat) * 0.5, speed, caution, hull_max)
			if through < cost[v]:
				cost[v] = through
				prev[v] = u
	return {"cost": cost, "prev": prev}


# The beacons' positions on the planned way to beacon `index`, in order (it last).
func path(planned: Dictionary, index: int) -> Array:
	var points: Array = []
	var at: int = index
	while at >= 0:
		points.push_front(beacons[at].global_transform.origin)
		at = planned.prev[at]
	return points


# Waypoints from `from` to `to`: through the beacons when that is cheaper than going straight
# (round a hazard, a hot beacon, a planet in the way), straight otherwise; `to` last. The way in
# leaves from whichever beacon makes the whole route cheapest.
func route(from: Vector3, to: Vector3, speed: float, caution: float, hull_max: float) -> Array:
	var straight: float = INF if blocked(from, to) else link_cost(from.distance_to(to), exposure(from, to), 0.0, speed, caution, hull_max)
	if beacons.empty():
		return [to]
	var planned: Dictionary = plan(from, speed, caution, hull_max)
	var best: int = -1
	var best_cost: float = straight
	for index in range(beacons.size()):
		if planned.cost[index] >= best_cost:
			continue
		var at: Vector3 = beacons[index].global_transform.origin
		if blocked(at, to):
			continue
		var via: float = planned.cost[index] + link_cost(at.distance_to(to), exposure(at, to), 0.0, speed, caution, hull_max)
		if via < best_cost:
			best = index
			best_cost = via
	if best < 0:
		return [to]
	var points: Array = path(planned, best)
	points.append(to)
	return points


# --- Choices ---

# Where a ship goes next: {"beacon", "cost" (s)}, or {} if nowhere is worth it. `ship`: {"from",
# "speed", "caution", "hull_max", "faction", "keen" (how keen on fights, 1 by default), "job"}.
func choose(ship: Dictionary) -> Dictionary:
	var planned: Dictionary = plan(ship.from, ship.speed, ship.caution, ship.hull_max)
	var best := {}
	var best_score := 0.0
	for i in range(beacons.size()):
		if planned.cost[i] == INF or beacons[i].global_transform.origin.distance_to(play_center) > play_radius:
			continue
		var score: float = interest(beacons[i], ship) / (planned.cost[i] + Constants.ROUTE_TIME_FLOOR)
		if score > best_score:
			best_score = score
			best = {"beacon": beacons[i], "cost": planned.cost[i], "path": path(planned, i)}
	return best


# How much a beacon draws a ship on its job (Constants CHOICE_*).
func interest(beacon: Node, ship: Dictionary) -> float:
	var faction: String = ship.faction
	var stale: float = 1.0 + (time - float(beacon.last_visit.get(faction, 0.0))) / Constants.CHOICE_STALE_TIME
	if beacon.kind == "discovery":
		if ship.job == "scavenge":
			var fresh: float = clamp((beacon.expires - time) / Constants.DISCOVERY_BEACON_TIME, 0.0, 1.0)
			return Constants.CHOICE_DISCOVERY * fresh
		return 0.0
	if beacon.kind == "distress":  # Fresh trouble, fading as it ages: patrols and scavengers
		var fresh: float = clamp((beacon.expires - time) / Constants.DISTRESS_TIME, 0.0, 1.0) * float(ship.get("keen", 1.0)) * (1.0 + beacon.heat)
		if ship.job == "scavenge":
			return Constants.CHOICE_SCAVENGE_DISTRESS * fresh
		if ship.job != "patrol":
			return 0.0
		if beacon.faction == faction:
			return Constants.CHOICE_DISTRESS * fresh
		return Constants.CHOICE_RAID * fresh if _at_war(faction, beacon.faction) else 0.0
	match ship.job:
		"mine":
			if beacon.kind != "field":
				return 0.0
			return beacon.value / Constants.CHOICE_FIELD_VALUE * exp(-max(0.0, ship.caution) / Constants.AI_AVOID_SHARE * beacon.heat)
		"scavenge":
			return beacon.heat + 0.1 * beacon.traffic
		"hunt":
			var lead: float = _bounty_lead_bonus(beacon, ship)
			if beacon.kind == "haven" and beacon.faction == faction:
				return lead
			var guards: int = int(beacon.presence.get(beacon.faction, 0)) if beacon.faction != "" and beacon.faction != faction else 0
			return (beacon.traffic + Constants.CHOICE_HUNT_FLOOR) / (1.0 + guards) * stale + lead
		_:  # Patrol
			var base := 0.0
			match beacon.kind:
				"patrol":
					if beacon.faction == faction:
						base = Constants.CHOICE_OWN_PATROL
					elif _at_war(faction, beacon.faction):
						base = Constants.CHOICE_RAID * float(ship.get("keen", 1.0))
				"field":
					base = Constants.CHOICE_FIELD
				"landmark":
					base = Constants.CHOICE_LANDMARK
			return base * stale * (1.0 + beacon.heat) + _bounty_lead_bonus(beacon, ship)


static func _at_war(faction: String, other: String) -> bool:
	return other in TemplateDatabase.factions.get(faction, {}).get("enemies", []) or faction in TemplateDatabase.factions.get(other, {}).get("enemies", [])
