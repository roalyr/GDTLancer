# Traffic: persistent NPCs that travel the sector graph (Constants TRAFFIC_*; who: each faction's
# FactionTemplate.traffic), the population of the world besides the evolving NPCs. Each traveller is a record in GameState.travelers:
#   {"id", "faction", "role", "genome", "sector", "status" ("dwell" or "transit"), "until" (world
#    time), "from" (the sector it came from), "next" (the one it leaves for), "fuel" (units), "bank"
#    (WP), "cargo" {commodity: units}, "hull" (share, 1 = whole), "level" (its pilot's: pilot_level)}
# Off-screen it keeps a timetable: it stays in a sector until "until", then jumps to "next", burning a
# jump's fuel (ceil(mass / FUEL_MASS_PER_UNIT), as everyone), and arrives TRAFFIC_TRANSIT_TIME later.
# Without fuel for a jump it stays put. At any hub (is_hub: Elace or traffic_weight >= TRAFFIC_HUB_WEIGHT) it sells its cargo (home station prices) into its bank, buys
# fuel and is repaired. In the player's sector it is a ship (its genome, built as an evolving NPC's is):
# it comes in at the entry (apart from the others, one every TRAFFIC_ARRIVAL_GAP), flies by the
# beacons to its work point (the sector's hotspot: _work_point), mines, raids or patrols there, and
# when its time is up, or its hold full, it flies out toward "next" and jumps. A traveller that dies is
# gone; another takes its place at a hub TRAFFIC_REPLACE_TIME later, from the best design of its kind.
# Only in connected sectors with traffic_weight > 0 (is_traffic_sector) is it ever a ship: the player jumps, NPCs do not; in other
# sectors (such as Arena) the havens are the population, and a traveller's visits there stay on its timetable.
# A child of AgentSystem, ticked by its population timer.

extends Node

const Genome = preload("res://src/core/evolution/genome.gd")
const Market = preload("res://src/core/systems/market.gd")
const BeaconNetwork = preload("res://src/scenes/game_world/sector_layout/beacon_network.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const ShipDesignScript = preload("res://schema/ship_design.gd")
const PartCatalogScript = preload("res://src/core/systems/part_catalog.gd")

var _bodies: Dictionary = {}  # Traveller id -> its ship in the current sector
var _unloading: bool = false  # The sector is going: its ships leave with it, not through a jump point
var _suppress_unload_sync: bool = false  # True before load/new_game cleans up the old zone
var _next_arrival: float = -INF  # World time from which the next traveller may come in (TRAFFIC_ARRIVAL_GAP)


func _ready() -> void:
	EventBus.connect("zone_unloading", self, "_on_zone_unloading")
	EventBus.connect("zone_loaded", self, "_on_zone_loaded")
	EventBus.connect("new_game_requested", self, "_reset_arrival_timer")
	EventBus.connect("game_state_loaded", self, "_reset_arrival_timer")
	EventBus.connect("agent_disabled", self, "_on_agent_disabled")
	EventBus.connect("agent_despawning", self, "_on_agent_despawning")


func _reset_arrival_timer(_arg = null) -> void:
	_next_arrival = -INF


# --- Roster ---

# Fills the roster (roster()) with new travellers in Elace: on a new game, and as
# replacements fall due (a lost traveller's place stays empty until then).
func fill_roster() -> void:
	var pending: Array = []
	for at in GameState.traffic_replacements:
		if float(at) > GameState.world_time:
			pending.append(at)
	GameState.traffic_replacements = pending
	var room: int = _roster_size() - GameState.travelers.size() - pending.size()
	for entry in roster():
		var have := 0
		for record in GameState.travelers:
			if record.faction == entry.faction and record.role == entry.role:
				have += 1
		while have < int(entry.count) and room > 0:
			GameState.travelers.append(_new_traveler(entry.faction, entry.role))
			have += 1
			room -= 1


# Who travels: {faction, role (a family, "" any), count} from each faction's `traffic`, by faction
# and family.
static func roster() -> Array:
	var out: Array = []
	var factions: Array = TemplateDatabase.factions.keys()
	factions.sort()
	for faction in factions:
		var traffic: Dictionary = TemplateDatabase.factions[faction].get("traffic", {})
		var roles: Array = traffic.keys()
		roles.sort()
		for role in roles:
			if int(traffic[role]) > 0:
				out.append({"faction": faction, "role": str(role), "count": int(traffic[role])})
	return out


static func _roster_size() -> int:
	var total := 0
	for entry in roster():
		total += int(entry.count)
	return total


func _new_traveler(faction: String, role: String) -> Dictionary:
	var genome: Dictionary = best_genome(faction, role)
	var record := {
		"id": "T%d" % GameState.traffic_next_id, "faction": faction, "role": role, "genome": genome,
		"sector": Constants.INITIAL_SECTOR_ID, "status": "dwell", "from": "", "next": "",
		"arriving": true,
		"until": GameState.world_time + rand_range(Constants.TRAFFIC_DWELL_TIME[0], Constants.TRAFFIC_DWELL_TIME[1]),
		"fuel": 0, "bank": Constants.TRAFFIC_START_BANK, "cargo": {}, "hull": 1.0,
	}
	GameState.traffic_next_id += 1
	record.level = pilot_level(record)
	_restock(record)
	record.next = _pick_next(record)
	return record


# A traveller's pilot level, as a haven's (FactionRoster.pick): by its faction's pilot_shares, at
# least what its hull's weight class takes (PilotLevel.least_for_weight).
static func pilot_level(record: Dictionary) -> int:
	var spec: Dictionary = TemplateDatabase.factions.get(record.faction, {})
	var least: int = PilotLevel.least_for_weight(Evolution.niche_weight(Genome.niche(record.genome)))
	return int(clamp(max(FactionRoster._pick_index(FactionRoster.pilot_shares(spec)), least), 0, Constants.PILOT_LEVELS.size() - 1))


# The fittest design of its kind in Evolution's pools (role: a niche's role, "" for any), or its
# faction's first seed design.
# A frozen world (Evolution.frozen): one of the faction's archetypes of that family (any, if it has
# none), as its havens fly.
static func best_genome(faction: String, role: String) -> Dictionary:
	if Evolution.frozen:
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		var kind: Array = FactionRoster.flown(spec, role)
		if kind.empty():
			kind = FactionRoster.flown(spec)
		if not kind.empty():
			var chosen_arch: String = kind[randi() % kind.size()]
			var genome_id: String = Evolution.archetype_genome(faction, chosen_arch)
			if genome_id != "":
				var g: Dictionary = Evolution.genomes[genome_id].genome.duplicate(true)
				var matching: Array = []
				for entry in FactionRoster.entries(spec):
					if entry.archetype == chosen_arch:
						matching.append(entry)
				if not matching.empty():
					var picked: Dictionary = matching[randi() % matching.size()]
					for rem_id in picked.get("remove_parts", []):
						for group in ["tools", "modules"]:
							var idx: int = ShipDesignScript._index_of(g.get(group, []), str(rem_id))
							if idx >= 0:
								g[group][idx] = {}
								break
					for add_id in picked.get("add_parts", []):
						var part: Dictionary = ShipDesignScript.part_of(str(add_id))
						if not part.empty():
							var group: String = "tools" if PartCatalogScript.SPECIAL_TOOLS.has(part.kind) or part.kind in PartCatalogScript.TOOL_KINDS else "modules"
							if not g.has(group):
								g[group] = []
							Evolution._place_genome_part(g[group], part)
				return g
	var best: Dictionary = {}
	var best_fitness: float = -INF
	var marker: String = "|%s|" % role
	for niche in Evolution.pools.get(faction, {}).get("cells", {}):
		var genome_id: String = Evolution.pools[faction].cells[niche]
		if not Evolution.genomes.has(genome_id) or (role != "" and niche.find(marker) < 0):
			continue
		var fitness: float = Evolution.ranked_fitness(genome_id)
		if fitness > best_fitness:
			best_fitness = fitness
			best = Evolution.genomes[genome_id].genome
	if best.empty():
		var seeds: Array = Constants.EVO_SEEDS.get(faction, Constants.EVO_FACTION_SEEDS)
		return Genome.seed_genome(seeds[0])
	return best.duplicate(true)


# --- Timetable ---

func tick() -> void:
	if GameState.current_sector_id == "":
		return
	fill_roster()
	var now: float = GameState.world_time
	for record in GameState.travelers.duplicate():
		var body = _bodies.get(record.id)
		if is_instance_valid(body):
			_sync(record, body)
			if now >= float(record.until):
				_send_off(record, body)
			continue
		if record.status == "transit" and now >= float(record.until):
			_arrive(record)
		elif record.status == "dwell" and now >= float(record.until) and (record.sector != GameState.current_sector_id or not is_traffic_sector(record.sector)):
			_depart(record)
		if record.status == "dwell" and record.sector == GameState.current_sector_id and is_traffic_sector(GameState.current_sector_id) \
				and not _unloading and is_instance_valid(GlobalRefs.agent_container) \
				and now >= _next_arrival:
			_next_arrival = now + Constants.TRAFFIC_ARRIVAL_GAP  # One at a time, as from a jump
			_spawn(record)


static func is_traffic_sector(sector_id: String) -> bool:
	var loc = TemplateDatabase.locations.get(sector_id)
	if loc == null:
		return false
	var weight = loc.get("traffic_weight")
	return (weight == null or float(weight) > 0.0) and not neighbours_of(sector_id).empty()


static func is_hub(sector_id: String) -> bool:
	if sector_id == Constants.INITIAL_SECTOR_ID:
		return true
	var loc = TemplateDatabase.locations.get(sector_id)
	if loc == null:
		return false
	var weight = loc.get("traffic_weight")
	return weight != null and float(weight) >= Constants.TRAFFIC_HUB_WEIGHT


static func sector_weight(sector_id: String, role: String) -> float:
	var loc = TemplateDatabase.locations.get(sector_id)
	if loc == null:
		return 0.0
	var base: float = float(loc.get("traffic_weight")) if loc.get("traffic_weight") != null else 1.0
	if base <= 0.0:
		return 0.0
	var mineral: float = max(float(loc.get("mineral_density")) if loc.get("mineral_density") != null else 1.0, 0.1)
	var danger: float = max(float(loc.get("danger_level")) if loc.get("danger_level") != null else 1.0, 1.0)
	match role:
		"logistics":
			return base
		"industrial":
			return base * mineral
		"raider", "scavenger":
			return danger
		"combat":
			return (base + danger) * 0.5
		_:
			return base


# Leaves for `next`, burning a jump's fuel, or stays a while longer without the fuel.
func _depart(record: Dictionary) -> void:
	if record.next == "" or record.next == record.sector:
		record.next = _pick_next(record)
	var cost: int = jump_cost(record)
	if int(record.fuel) < cost:
		if is_hub(record.sector):
			_restock(record)
		record.until = GameState.world_time + Constants.TRAFFIC_DWELL_TIME[0]
		if int(record.fuel) < cost:
			return
	record.fuel = int(record.fuel) - cost
	record.from = record.sector
	record.sector = record.next
	record.status = "transit"
	record.until = GameState.world_time + Constants.TRAFFIC_TRANSIT_TIME


func _arrive(record: Dictionary) -> void:
	record.status = "dwell"
	record["arriving"] = true  # Shows up at the jump shell, not at its work
	record.erase("visited_station")
	record.until = GameState.world_time + rand_range(Constants.TRAFFIC_DWELL_TIME[0], Constants.TRAFFIC_DWELL_TIME[1])
	if is_hub(record.sector):
		_restock(record)
	record.next = _pick_next(record)


# At a hub: sells the hold at that sector's market prices, buys fuel to TRAFFIC_FUEL_JUMPS jumps' worth, and is repaired.
func _hub_location_id(sector_id: String) -> String:
	var havens: Array = TemplateDatabase.sector_layouts.get(sector_id, {}).get("havens", [])
	for haven in havens:
		var hid: String = str(haven.get("id", ""))
		if hid != "":
			return hid
	return GameState.home_location_id


func _restock(record: Dictionary) -> void:
	var loc_id: String = _hub_location_id(str(record.get("sector", "")))
	for commodity_id in record.cargo:
		var commodity = TemplateDatabase.get_template(commodity_id)
		if commodity is CommodityTemplate:
			record.bank = float(record.bank) + int(record.cargo[commodity_id]) * Market.cargo_sale_price(float(commodity.base_value), loc_id)
	record.cargo = {}
	var fuel = TemplateDatabase.get_template(Constants.FUEL_COMMODITY)
	var price: float = float(Market.price(float(fuel.base_value), loc_id)) if fuel is CommodityTemplate else 25.0
	var want: int = jump_cost(record) * Constants.TRAFFIC_FUEL_JUMPS - int(record.fuel)
	var bought: int = int(clamp(want, 0, floor(max(0.0, float(record.bank)) / price)))
	record.fuel = int(record.fuel) + bought
	record.bank = float(record.bank) - bought * price
	record.hull = 1.0


# A neighbour to go to: toward a hub when short of fuel for two more jumps, otherwise weighted by role.
func _pick_next(record: Dictionary) -> String:
	var neighbours: Array = neighbours_of(record.sector)
	if neighbours.empty():
		return record.sector
	var role: String = str(record.get("role", ""))
	if int(record.fuel) < 2 * jump_cost(record):
		var hubs: Array = []
		for n in neighbours:
			if is_hub(n):
				hubs.append(n)
		if not hubs.empty():
			return _pick_weighted(hubs, role)
	return _pick_weighted(neighbours, role)


static func _pick_weighted(candidates: Array, role: String) -> String:
	var total := 0.0
	var weights: Array = []
	for sector_id in candidates:
		var w: float = max(sector_weight(sector_id, role), 0.0)
		weights.append(w)
		total += w
	if total <= 0.0:
		return candidates[randi() % candidates.size()]
	var roll: float = randf() * total
	var acc := 0.0
	for i in range(candidates.size()):
		acc += float(weights[i])
		if roll <= acc:
			return candidates[i]
	return candidates[candidates.size() - 1]


static func neighbours_of(sector_id: String) -> Array:
	var found: Array = []
	for id in TemplateDatabase.locations:
		var location = TemplateDatabase.locations[id]
		if location.get("connections") == null:
			continue
		if id == sector_id:
			for other in location.connections:
				if not other in found:
					found.append(other)
		elif sector_id in location.connections and not id in found:
			found.append(id)
	return found


static func jump_cost(record: Dictionary) -> int:
	var mass: float = float(ShipLaws.ship_stats(record.genome.ship).get("mass", Constants.FUEL_MASS_PER_UNIT))
	return int(max(1.0, ceil(mass / Constants.FUEL_MASS_PER_UNIT)))


# --- In the player's sector ---

func _spawn(record: Dictionary) -> void:
	var spawner = get_parent()
	if not (is_instance_valid(spawner) and spawner.has_method("spawn_npc_from_template")):
		return
	if not record.has("level"):  # From an older save: a level now, kept with it
		record.level = pilot_level(record)
	var built: Dictionary = Genome.build(record.genome, "traffic_" + record.id, record.faction)
	var entry: Vector3 = _entry_point()
	var arriving: bool = bool(record.get("arriving", false))
	record.erase("arriving")
	var work: Vector3 = _work_point(record, entry)
	var exit_point: Vector3 = _departure_point(record.next)
	var position: Vector3 = _jump_shell_point(entry, record.from if record.from != "" else record.next) + _scatter(Constants.TRAFFIC_ARRIVAL_SCATTER) if arriving else work + _scatter(Constants.TRAFFIC_ARRIVAL_SCATTER)
	var body = spawner.spawn_npc_from_template(Constants.NPC_BASE_TEMPLATE_PATH, position, {
		"faction": record.faction,
		"ship_template_id": built.ship_template_id,
		"fit": built.fit,
		"ship_variant": str(record.genome.get("variant", "")),
		"skill": PilotLevel.skill_for(int(record.level)),
		"pilot_level": int(record.level),
		"behavior": record.genome.get("behavior", Genome.default_behavior()),
		"patrol_center": work,
		"home_point": exit_point,
		"wallet": float(record.bank),
		"roam_beacons": str(record.role) != "logistics",
		"job_override": _job_for_role(str(record.role)),
	})
	if not is_instance_valid(body):
		return
	body.set_meta("traveler", record.id)
	body.hull = body.hull_max * clamp(float(record.hull), 0.05, 1.0)
	for commodity_id in record.cargo:
		body.add_cargo(commodity_id, int(record.cargo[commodity_id]))
	_bodies[record.id] = body


# Its time is up: it visits an open/friendly station if appropriate, then flies out along its next sector's jump vector and jumps there.
func _send_off(record: Dictionary, body: Node) -> void:
	if int(record.fuel) < jump_cost(record):  # It cannot jump: it stays a while longer
		record.until = GameState.world_time + Constants.TRAFFIC_DWELL_TIME[0]
		return
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if ai == null or ai.is_leaving():
		return
	if ai.has_method("player_role") and ai.player_role() != "":
		record.until = GameState.world_time + Constants.TRAFFIC_DWELL_TIME[0] * 0.5
		return  # Do not pull active player wingmen or hired escorts out of the sector
	if ai.has_method("get_state") and ai.get_state() == ai.AIState.COMBAT:
		return  # Let combat finish before departing
	var exit_point: Vector3 = _departure_point(record.next)
	if record.role in ["logistics", "industrial", "scavenger"] and not bool(record.get("visited_station", false)):
		var station: Spatial = _station_to_visit(str(record.faction))
		if is_instance_valid(station) and ai.has_method("visit_station_then_leave"):
			record["visited_station"] = true
			ai.visit_station_then_leave(station, exit_point)
			return
	if ai.has_method("leave_toward"):
		ai.leave_toward(exit_point)


func _welcome_stations(faction: String) -> Array:
	if not is_inside_tree():
		return []
	var own: Array = []
	var open: Array = []
	for station in get_tree().get_nodes_in_group("faction_station"):
		if not (is_instance_valid(station) and station.has_method("get_undock_position")):
			continue
		if is_instance_valid(GlobalRefs.current_zone) and not GlobalRefs.current_zone.is_a_parent_of(station):
			continue
		var st_faction: String = str(station.get("faction"))
		if st_faction == faction:
			own.append(station)
		elif Havens.welcome_at(faction, st_faction, TemplateDatabase.factions):
			open.append(station)
	return own if not own.empty() else open


func _station_to_visit(faction: String) -> Spatial:
	var candidates: Array = _welcome_stations(faction)
	if candidates.empty():
		return null
	return candidates[randi() % candidates.size()]


func _sync(record: Dictionary, body: Node) -> void:
	record.cargo = body.cargo.duplicate()
	record.hull = float(body.hull) / max(float(body.hull_max), 1.0)
	if body.get("wallet") != null:
		record.bank = float(body.wallet)


func _on_agent_despawning(body) -> void:
	if not (is_instance_valid(body) and body.has_meta("traveler")):
		return
	var id: String = str(body.get_meta("traveler"))
	_bodies.erase(id)
	if _unloading:
		return
	var record: Dictionary = _record(id)
	if not record.empty():  # Flew out through the jump point (DEPART): it jumps
		_sync(record, body)
		_depart(record)
		if record.status != "transit" and int(record.fuel) < jump_cost(record):
			# Stranded without jump fuel: retire from active roster so it doesn't despawn/respawn in a loop
			GameState.travelers.erase(record)
			GameState.traffic_replacements.append(GameState.world_time + Constants.TRAFFIC_REPLACE_TIME)


func _on_agent_disabled(body) -> void:
	if not (is_instance_valid(body) and body.has_meta("traveler")):
		return
	var id: String = str(body.get_meta("traveler"))
	_bodies.erase(id)
	var record: Dictionary = _record(id)
	if not record.empty():
		GameState.travelers.erase(record)
		GameState.traffic_replacements.append(GameState.world_time + Constants.TRAFFIC_REPLACE_TIME)


func suppress_next_unload_sync() -> void:
	_suppress_unload_sync = true


func get_live_bodies() -> Dictionary:
	return _bodies


func sync_all() -> void:
	for id in _bodies:
		var record: Dictionary = _record(id)
		if not record.empty() and is_instance_valid(_bodies[id]):
			_sync(record, _bodies[id])


func spawn_from_snapshot(record: Dictionary) -> RigidBody:
	var had_arriving := record.has("arriving")
	record.erase("arriving")
	_spawn(record)
	if had_arriving:
		pass
	return _bodies.get(record.id)


func _on_zone_unloading(zone) -> void:
	_unloading = true
	if _suppress_unload_sync:
		_suppress_unload_sync = false
		_bodies.clear()
		return
	if GameState.current_zone_instance == zone:
		for id in _bodies:
			var record: Dictionary = _record(id)
			if not record.empty() and is_instance_valid(_bodies[id]):
				_sync(record, _bodies[id])
	_bodies.clear()


func _on_zone_loaded(_zone, _path, _container) -> void:
	_unloading = false
	_next_arrival = -INF


func _record(id: String) -> Dictionary:
	for record in GameState.travelers:
		if record.id == id:
			return record
	return {}


func _entry_point() -> Vector3:
	return preload("res://src/scenes/game_world/sector_layout/sector_layout.gd").entry_of(GlobalRefs.current_zone).at


# Where ships come in from, or go out toward, `sector_id` (the jump shell on its side): the entry
# beacon's radius out from the entry, as the player arrives (AgentSystem); no radius, the sector's
# jump_in_distance.
func _jump_shell_point(entry: Vector3, sector_id: String) -> Vector3:
	var here = TemplateDatabase.locations.get(GameState.current_sector_id)
	var there = TemplateDatabase.locations.get(sector_id)
	var distance: float = float(here.jump_in_distance) if here != null and here.get("jump_in_distance") != null else 20000.0
	var radius: float = float(preload("res://src/scenes/game_world/sector_layout/sector_layout.gd").entry_of(GlobalRefs.current_zone).radius)
	if radius > 0.0:
		distance = radius
	var direction: Vector3 = (there.global_position - here.global_position).normalized() if here != null and there != null else _scatter(1.0).normalized()
	return entry + direction * distance * 0.9


# Outward departure point along the destination sector's jump vector from the sector centre.
func _departure_point(sector_id: String) -> Vector3:
	var here = TemplateDatabase.locations.get(GameState.current_sector_id)
	var there = TemplateDatabase.locations.get(sector_id)
	var direction: Vector3 = (there.global_position - here.global_position).normalized() if here != null and there != null and here.global_position != there.global_position else _scatter(1.0).normalized()
	var network = BeaconNetwork.of(self) if is_inside_tree() else null
	var radius: float = float(network.play_radius) if network != null and network.play_radius < INF else 50000.0
	return direction * radius


static func _job_for_role(role: String) -> String:
	match role:
		"industrial", "prospector":
			return "mine"
		"logistics":
			return "trade"
		"raider":
			return "hunt"
		"scavenger":
			return "scavenge"
		"combat":
			return "patrol"
		_:
			return ""


# Where a traveller works by role: logistics head to welcome stations, combat patrols faction
# pickets (or welcome stations), prospectors mine weighted ore fields, and raiders/scavengers
# work weighted ore fields; falls back to entry when no matching target exists.
func _work_point(record: Dictionary, entry: Vector3) -> Vector3:
	var role: String = str(record.get("role", ""))
	var faction: String = str(record.get("faction", ""))
	if role == "logistics":
		var station: Spatial = _station_to_visit(faction)
		return station.get_undock_position() if is_instance_valid(station) else entry
	if role == "combat":
		var network = BeaconNetwork.of(self) if is_inside_tree() else null
		if network != null:
			var pickets: Array = []
			for beacon in network.beacons:
				if beacon.kind == "patrol" and beacon.faction == faction:
					pickets.append(beacon)
			if not pickets.empty():
				return pickets[randi() % pickets.size()].global_transform.origin
		var station: Spatial = _station_to_visit(faction)
		if is_instance_valid(station):
			return station.get_undock_position()
	var field = _pick_field(faction)
	var centre: Vector3 = field.global_transform.origin if field != null else entry
	if role != "industrial" and role != "prospector":
		return centre
	var best: Spatial = null
	var best_distance: float = field.radius + Constants.BEACON_LOITER_RADIUS if field != null else Constants.TRAFFIC_WORK_SEARCH
	for rock in get_tree().get_nodes_in_group("mineable"):
		var distance: float = rock.global_transform.origin.distance_to(centre)
		if distance < best_distance:
			best = rock
			best_distance = distance
	return best.global_transform.origin if best != null else centre


# Picks a non-territorial ore-bearing field beacon weighted by its ore deposit, or null if none.
func _pick_field(_faction: String):
	var network = BeaconNetwork.of(self) if is_inside_tree() else null
	if network == null:
		return null
	var rocks: Array = get_tree().get_nodes_in_group("mineable")
	var candidates: Array = []
	var weights: Array = []
	var total := 0.0
	for beacon in network.beacons:
		if beacon.kind != "field" or _territory_near(network, beacon):
			continue
		var ore := 0
		for rock in rocks:
			if rock.global_transform.origin.distance_to(beacon.global_transform.origin) <= beacon.radius + Constants.BEACON_LOITER_RADIUS:
				ore += rock.get_deposit()
		if ore > 0:
			candidates.append(beacon)
			weights.append(float(ore))
			total += float(ore)
	if candidates.empty():
		return null
	if candidates.size() == 1:
		return candidates[0]
	var roll: float = randf() * total
	var acc := 0.0
	for i in range(candidates.size()):
		acc += float(weights[i])
		if roll <= acc:
			return candidates[i]
	return candidates[candidates.size() - 1]


# The field beacon of the current sector with the most ore in reach (as BeaconNetwork counts it),
# away from territorial factions' havens (a xenohive's belt is a risk for the sector's own
# prospectors, not a traveller's work; rivals' outposts by a belt draw them all the more); null if none.
func _hotspot(_faction: String):
	var network = BeaconNetwork.of(self) if is_inside_tree() else null
	if network == null:
		return null
	var rocks: Array = get_tree().get_nodes_in_group("mineable")
	var best = null
	var best_ore := 0
	for beacon in network.beacons:
		if beacon.kind != "field" or _territory_near(network, beacon):
			continue
		var ore := 0
		for rock in rocks:
			if rock.global_transform.origin.distance_to(beacon.global_transform.origin) <= beacon.radius + Constants.BEACON_LOITER_RADIUS:
				ore += rock.get_deposit()
		if ore > best_ore:
			best = beacon
			best_ore = ore
	return best


static func _territory_near(network, field) -> bool:
	for beacon in network.beacons:
		if beacon.kind == "haven" and TemplateDatabase.factions.get(beacon.faction, {}).has("territory") \
				and beacon.global_transform.origin.distance_to(field.global_transform.origin) <= field.radius + Constants.TRAFFIC_HOTSPOT_HAVEN_CLEAR:
			return true
	return false


static func _scatter(radius: float) -> Vector3:
	return Vector3(rand_range(-1, 1), rand_range(-0.3, 0.3), rand_range(-1, 1)).normalized() * radius * randf()
