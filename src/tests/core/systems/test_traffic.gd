# Tests for Traffic: the travellers' roster and their off-screen timetable (dwell, jump with fuel,
# arrive, restock in Elace), and replacements for lost ones.

extends GutTest

const Traffic = preload("res://src/core/systems/traffic.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const Genome = preload("res://src/core/evolution/genome.gd")

var traffic: Node = null
var _saved_locations: Dictionary = {}
var _saved_frozen: bool = false
var _saved_container = null
var _saved_zone = null


func before_each():
	_saved_locations = TemplateDatabase.locations
	_saved_frozen = Evolution.frozen
	_saved_container = GlobalRefs.agent_container
	_saved_zone = GlobalRefs.current_zone
	TemplateDatabase.locations = {}
	for id in ["sector_elace", "sector_cob", "sector_lywin", "sector_vidr"]:
		TemplateDatabase.locations[id] = load("res://database/locations/%s.tres" % id)
	GameState.reset_state()
	GameState.current_sector_id = "sector_vidr"  # Elace is off-screen: nothing spawns
	traffic = Traffic.new()
	add_child_autofree(traffic)


func after_each():
	GameState.reset_state()
	TemplateDatabase.locations = _saved_locations
	Evolution.frozen = _saved_frozen
	GlobalRefs.agent_container = _saved_container
	GlobalRefs.current_zone = _saved_zone


func test_the_roster_fills_in_elace_fuelled():
	traffic.fill_roster()
	assert_eq(GameState.travelers.size(), Traffic._roster_size())
	for record in GameState.travelers:
		assert_eq(record.sector, Constants.INITIAL_SECTOR_ID)
		assert_eq(int(record.fuel), Traffic.jump_cost(record) * Constants.TRAFFIC_FUEL_JUMPS)
		assert_true(record.next in Traffic.neighbours_of(record.sector))
		assert_true(record.genome.has("ship"))
		assert_between(int(record.level), PilotLevel.least_for_weight(Evolution.niche_weight(Genome.niche(record.genome))), Constants.PILOT_LEVELS.size() - 1,
			"A pilot level, as a haven's spawn has, that its hull allows")
	var old: Dictionary = GameState.travelers[0].duplicate(true)
	old.erase("level")
	assert_true(Traffic.pilot_level(old) >= 0, "A traveller from an older save gets one too")


func test_a_traveller_jumps_burning_fuel_and_arrives_after_its_transit():
	traffic.fill_roster()
	var record: Dictionary = GameState.travelers[0]
	var fuel: int = int(record.fuel)
	var next: String = record.next
	GameState.world_time = float(record.until) + 1.0
	traffic.tick()
	assert_eq(record.status, "transit")
	assert_eq(record.sector, next)
	assert_eq(int(record.fuel), fuel - Traffic.jump_cost(record))
	GameState.world_time += Constants.TRAFFIC_TRANSIT_TIME + 1.0
	traffic.tick()
	assert_eq(record.status, "dwell")
	assert_gt(float(record.until), GameState.world_time)


func test_without_fuel_it_stays_and_in_elace_it_sells_and_refuels():
	traffic.fill_roster()
	var record: Dictionary = GameState.travelers[0]
	record.sector = "sector_cob"
	record.next = Constants.INITIAL_SECTOR_ID
	record.fuel = 0
	GameState.world_time = float(record.until) + 1.0
	traffic.tick()
	assert_eq(record.status, "dwell", "No fuel: no jump")
	assert_eq(record.sector, "sector_cob")
	record.fuel = Traffic.jump_cost(record)
	record.cargo = {"commodity_ore": 4}
	var bank: float = float(record.bank)
	GameState.world_time = float(record.until) + 1.0
	traffic.tick()  # Leaves
	GameState.world_time += Constants.TRAFFIC_TRANSIT_TIME + 1.0
	traffic.tick()  # Arrives in Elace
	assert_eq(record.sector, Constants.INITIAL_SECTOR_ID)
	assert_eq(record.status, "dwell")
	assert_true(record.cargo.empty(), "Sold in Elace")
	assert_gt(int(record.fuel), 0, "Refuelled")
	assert_ne(float(record.bank), bank)


func test_a_lost_travellers_place_is_filled_only_when_its_replacement_is_due():
	traffic.fill_roster()
	GameState.travelers.remove(0)
	GameState.traffic_replacements.append(GameState.world_time + Constants.TRAFFIC_REPLACE_TIME)
	traffic.fill_roster()
	assert_eq(GameState.travelers.size(), Traffic._roster_size() - 1)
	GameState.world_time += Constants.TRAFFIC_REPLACE_TIME + 1.0
	traffic.fill_roster()
	assert_eq(GameState.travelers.size(), Traffic._roster_size())


func test_travellers_arrive_the_entry_beacons_radius_out_as_the_player_does():
	GameState.current_sector_id = "sector_elace"
	var zone := Spatial.new()
	add_child_autofree(zone)
	var saved_zone = GlobalRefs.current_zone
	GlobalRefs.current_zone = zone
	var shell: Vector3 = traffic._jump_shell_point(Vector3.ZERO, "sector_cob")
	assert_almost_eq(shell.length(), 20000.0 * 0.9, 1.0, "No layout: the sector's jump_in_distance")
	var layout = preload("res://src/scenes/game_world/sector_layout/sector_layout.gd").new()
	zone.add_child(layout)  # Elace's layout: its entry beacon, 20 km
	layout.entry.radius = 8000.0
	shell = traffic._jump_shell_point(layout.to_global(layout.entry.at), "sector_cob")
	assert_almost_eq(shell.distance_to(layout.to_global(layout.entry.at)), 8000.0 * 0.9, 1.0, "The entry beacon's radius")
	GlobalRefs.current_zone = saved_zone


func test_travellers_work_at_the_richest_field_clear_of_a_territory():
	var network = load("res://src/scenes/game_world/sector_layout/beacon_network.gd").new()
	add_child_autofree(network)
	var made := {}
	for spec in [["open", "field", "", Vector3(0, 0, 0)], ["hive_belt", "field", "", Vector3(40000, 0, 0)],
			["hive", "haven", "xenohive", Vector3(42000, 0, 0)], ["violet_belt", "field", "", Vector3(-40000, 0, 0)],
			["violet_haven", "haven", "violet", Vector3(-41000, 0, 0)]]:
		var beacon = load("res://src/scenes/game_world/sector_layout/beacon.gd").new()
		beacon.kind = spec[1]
		beacon.faction = spec[2]
		beacon.radius = 3000.0
		beacon.transform.origin = spec[3]
		network.add_child(beacon)
		network.register(beacon)
		made[spec[0]] = beacon
	for at in [Vector3(500, 0, 0), Vector3(40500, 0, 0), Vector3(40000, 0, 900), Vector3(-40500, 0, 0), Vector3(-40000, 0, 800)]:
		var rock = load(Constants.FIELD_ROCK_SCENE).instance()
		rock.deposit = 100
		rock.transform.origin = at
		add_child_autofree(rock)
	assert_eq(traffic._hotspot("verdant"), made.violet_belt, "The richest field: a rival's outpost by it draws them the more")
	made.violet_belt.kind = "landmark"
	assert_eq(traffic._hotspot("verdant"), made.open, "Not the hive's, the richer: a territory")
	var point: Vector3 = traffic._work_point({"role": "industrial", "faction": "verdant"}, Vector3(9000, 0, 0))
	assert_eq(point, Vector3(500, 0, 0), "An industrial traveller at the rock there")
	assert_eq(traffic._work_point({"role": "prospector", "faction": "verdant"}, Vector3(9000, 0, 0)), Vector3(500, 0, 0), "Legacy prospector role still snaps to rock")
	assert_eq(traffic._work_point({"role": "fighter", "faction": "verdant"}, Vector3(9000, 0, 0)), Vector3.ZERO, "Others at the field")


class Counting extends "res://src/core/systems/traffic.gd":
	var spawned: Array = []
	func _spawn(record: Dictionary) -> void:
		spawned.append(record.id)
		record.status = "away"  # Has its ship now: not spawned again


func test_travellers_come_in_one_at_a_time_and_apart():
	var counting = Counting.new()
	add_child_autofree(counting)
	GameState.current_sector_id = Constants.INITIAL_SECTOR_ID
	var saved_container = GlobalRefs.agent_container
	var container := Node.new()
	add_child_autofree(container)
	GlobalRefs.agent_container = container
	counting.fill_roster()
	counting.tick()
	counting.tick()
	assert_eq(counting.spawned.size(), 1, "One comes in, not the whole roster at once")
	GameState.world_time += Constants.TRAFFIC_ARRIVAL_GAP
	counting.tick()
	assert_eq(counting.spawned.size(), 2, "the next a gap later")
	GlobalRefs.agent_container = saved_container
	seed(42)
	var a: Vector3 = counting._jump_shell_point(Vector3.ZERO, "sector_cob") + counting._scatter(Constants.TRAFFIC_ARRIVAL_SCATTER)
	var b: Vector3 = counting._jump_shell_point(Vector3.ZERO, "sector_cob") + counting._scatter(Constants.TRAFFIC_ARRIVAL_SCATTER)
	assert_ne(a, b, "Two from the same sector come in apart")


# NPCs do not jump with the player: in a sector with traffic_weight <= 0 (e.g. sector_arena) a traveller
# there is no ship, and it still leaves on its timetable.
func test_travellers_are_ships_only_in_traffic_sectors_and_leave_elsewhere_on_time():
	var arena = load("res://database/locations/sector_arena.tres")
	TemplateDatabase.locations["sector_arena"] = arena
	for id in ["sector_elace", "sector_cob", "sector_lywin", "sector_vidr"]:
		assert_true(Traffic.is_traffic_sector(id), "%s is a traffic sector" % id)
	assert_false(Traffic.is_traffic_sector("sector_arena"), "Arena has traffic_weight 0 and no connections")
	var counting = Counting.new()
	add_child_autofree(counting)
	GameState.current_sector_id = "sector_arena"
	var saved_container = GlobalRefs.agent_container
	var container := Node.new()
	add_child_autofree(container)
	GlobalRefs.agent_container = container
	counting.fill_roster()
	var record: Dictionary = GameState.travelers[0]
	record.sector = "sector_arena"
	record.next = Constants.INITIAL_SECTOR_ID
	counting.tick()
	assert_eq(counting.spawned.size(), 0, "No traveller comes in outside traffic sectors")
	GameState.world_time = float(record.until) + 1.0
	counting.tick()
	assert_eq(record.status, "transit", "It leaves the player's sector on time all the same")
	assert_eq(record.sector, Constants.INITIAL_SECTOR_ID)
	GlobalRefs.agent_container = saved_container


func test_multi_hub_restock_and_role_weighted_routing():
	assert_true(Traffic.is_hub("sector_elace"))
	assert_true(Traffic.is_hub("sector_lywin"))
	assert_false(Traffic.is_hub("sector_cob"))
	assert_false(Traffic.is_hub("sector_vidr"))

	assert_gt(Traffic.sector_weight("sector_elace", "logistics"), Traffic.sector_weight("sector_vidr", "logistics"), "Logistics prefer hubs over frontier")
	assert_gt(Traffic.sector_weight("sector_lywin", "logistics"), Traffic.sector_weight("sector_vidr", "logistics"))
	assert_gt(Traffic.sector_weight("sector_cob", "industrial"), Traffic.sector_weight("sector_lywin", "industrial"), "Industrial prefer ore-rich Cob over Lywin")
	assert_gt(Traffic.sector_weight("sector_vidr", "raider"), Traffic.sector_weight("sector_elace", "raider"), "Raiders prefer high-danger Vidr")
	assert_gt(Traffic.sector_weight("sector_vidr", "scavenger"), Traffic.sector_weight("sector_lywin", "scavenger"), "Scavengers prefer high-danger Vidr")

	traffic.fill_roster()
	var record: Dictionary = GameState.travelers[0]
	record.sector = "sector_vidr"
	record.fuel = 1
	var picked: String = traffic._pick_next(record)
	assert_true(picked in ["sector_elace", "sector_lywin"], "Low-fuel traveller in Vidr picks a connected hub")
	record.sector = "sector_cob"
	record.next = "sector_lywin"
	record.fuel = Traffic.jump_cost(record)
	record.cargo = {"commodity_ore": 3}
	record.hull = 0.5
	var bank: float = float(record.bank)
	GameState.world_time = float(record.until) + 1.0
	traffic.tick()
	GameState.world_time += Constants.TRAFFIC_TRANSIT_TIME + 1.0
	traffic.tick()
	assert_eq(record.sector, "sector_lywin")
	assert_true(record.cargo.empty(), "Sold cargo in Lywin hub")
	assert_gt(int(record.fuel), 0, "Refuelled in Lywin hub")
	assert_eq(float(record.hull), 1.0, "Repaired in Lywin hub")
	assert_ne(float(record.bank), bank)


func test_who_travels_comes_from_the_factions():
	var by_kind := {}
	for entry in Traffic.roster():
		by_kind["%s %s" % [entry.faction, entry.role]] = entry.count
	var expected := {}
	for fid in TemplateDatabase.factions:
		var traffic_spec: Dictionary = TemplateDatabase.factions[fid].get("traffic", {})
		for role in traffic_spec:
			if int(traffic_spec[role]) > 0:
				expected["%s %s" % [fid, role]] = int(traffic_spec[role])
	assert_gt(expected.size(), 0, "Factions declare traffic roles")
	assert_eq(by_kind.size(), expected.size(), "Traffic roster matches every faction's declared traffic")
	for kind in expected:
		assert_eq(by_kind.get(kind), expected[kind], kind)


func test_departure_point_aligns_with_jump_vector():
	GameState.current_sector_id = "sector_elace"
	var exit_cob: Vector3 = traffic._departure_point("sector_cob")
	var expected_dir: Vector3 = (TemplateDatabase.locations["sector_cob"].global_position - TemplateDatabase.locations["sector_elace"].global_position).normalized()
	assert_almost_eq(exit_cob.normalized().dot(expected_dir), 1.0, 0.001, "Departure point aligns outward with Elace->Cob jump vector")
	assert_almost_eq(exit_cob.length(), 50000.0, 1.0, "Fallback departure radius without BeaconNetwork is 50 km")


func test_traveller_labels_and_station_visit_before_departure():
	var AgentScript = load("res://src/core/agents/agent.gd")
	var AIScript = load("res://src/modules/piloting/ship_controller_ai.gd")
	var ship = AgentScript.new()
	var tmpl := ShipTemplate.new()
	ship.ship_template = tmpl
	add_child_autofree(ship)
	var ai = AIScript.new()
	ship.add_child(ai)
	ai.initialize({"patrol_center": Vector3.ZERO})

	var exit_pt := Vector3(-50000, 0, 0)
	ai.leave_toward(exit_pt)
	assert_eq(ai.get_activity_label(), "DEPARTING", "Traveller leaving directly shows DEPARTING, not HAULING")

	var station_script := GDScript.new()
	station_script.source_code = "extends Spatial\nvar location_id := \"station_test\"\nvar faction := \"scavengers\"\nfunc get_undock_position() -> Vector3: return global_transform.origin\n"
	station_script.reload()
	var station := Spatial.new()
	station.set_script(station_script)
	station.global_transform.origin = Vector3(100, 0, 0)
	add_child_autofree(station)

	ship.global_transform.origin = Vector3(100, 0, 0)
	ai.visit_station_then_leave(station, exit_pt)
	assert_eq(ai.get_activity_label(), "DOCKING", "Empty traveller heading to station shows DOCKING")
	ship.cargo_capacity = 10
	ship.cargo = {"test_ore": 2}
	var saved_comm = TemplateDatabase.assets_commodities
	var ore = CommodityTemplate.new()
	ore.base_value = 50
	TemplateDatabase.assets_commodities = {"test_ore": ore}
	assert_eq(ai.get_activity_label(), "HAULING", "Loaded traveller heading to station shows HAULING")
	TemplateDatabase.assets_commodities = saved_comm

	ai._process_depart()
	assert_eq(ai.get_state(), AIScript.AIState.DOCKED, "Arriving at station docks the traveller")
	assert_true(ai.is_leaving(), "Still marked as leaving while docked before departure")
	ai._process_docked(Constants.HAVEN_DOCK_TIME + 1.0)
	assert_eq(ai.get_state(), AIScript.AIState.DEPART, "After dock time, undocks straight into DEPART")
	assert_eq(ai.get_activity_label(), "DEPARTING", "Undocked traveller now shows DEPARTING toward jump exit")


func test_new_travellers_arrive_at_jump_shell():
	traffic.fill_roster()
	assert_gt(GameState.travelers.size(), 0)
	for record in GameState.travelers:
		assert_true(bool(record.get("arriving", false)), "New traveller spawns at jump shell, not work point")


func test_job_for_role_mapping():
	assert_eq(Traffic._job_for_role("industrial"), "mine")
	assert_eq(Traffic._job_for_role("prospector"), "mine")
	assert_eq(Traffic._job_for_role("logistics"), "trade")
	assert_eq(Traffic._job_for_role("raider"), "hunt")
	assert_eq(Traffic._job_for_role("scavenger"), "scavenge")
	assert_eq(Traffic._job_for_role("combat"), "patrol")
	assert_eq(Traffic._job_for_role("unknown"), "")


func test_work_point_routes_by_role():
	var network = load("res://src/scenes/game_world/sector_layout/beacon_network.gd").new()
	add_child_autofree(network)
	var field = load("res://src/scenes/game_world/sector_layout/beacon.gd").new()
	field.kind = "field"
	field.radius = 3000.0
	field.transform.origin = Vector3(0, -24000, 0)
	network.add_child(field)
	network.register(field)

	var rock = load(Constants.FIELD_ROCK_SCENE).instance()
	rock.deposit = 100
	rock.transform.origin = Vector3(0, -24000, 500)
	add_child_autofree(rock)

	var picket = load("res://src/scenes/game_world/sector_layout/beacon.gd").new()
	picket.kind = "patrol"
	picket.faction = "violet"
	picket.transform.origin = Vector3(24000, 0, -8000)
	network.add_child(picket)
	network.register(picket)

	var entry := Vector3(9000, 0, 0)
	assert_eq(traffic._work_point({"role": "logistics", "faction": "freeport"}, entry), entry, "Logistics falls back to entry without welcome stations")

	var station_script := GDScript.new()
	station_script.source_code = "extends Spatial\nvar faction := \"freeport\"\nfunc get_undock_position() -> Vector3: return global_transform.origin\n"
	station_script.reload()
	var station := Spatial.new()
	station.set_script(station_script)
	station.add_to_group("faction_station")
	station.global_transform.origin = Vector3(30000, 0, 5000)
	add_child_autofree(station)

	var saved_zone = GlobalRefs.current_zone
	GlobalRefs.current_zone = null
	assert_eq(traffic._work_point({"role": "logistics", "faction": "freeport"}, entry), Vector3(30000, 0, 5000), "Logistics works at a welcome station, not a field")
	assert_eq(traffic._work_point({"role": "combat", "faction": "violet"}, entry), Vector3(24000, 0, -8000), "Combat prefers its faction patrol beacon over a field")
	assert_eq(traffic._work_point({"role": "industrial", "faction": "verdant"}, entry), Vector3(0, -24000, 500), "Industrial snaps to ore rock in field")
	GlobalRefs.current_zone = saved_zone


func test_opportunistic_factions_carry_harpoons_in_frozen_traffic():
	seed(42)
	var saved_frozen: bool = Evolution.frozen
	Evolution.frozen = true
	for pair in [["raiders", "raider"], ["syndicate", "logistics"], ["syndicate", "raider"], ["scavengers", "scavenger"]]:
		for _i in range(6):
			var g: Dictionary = Traffic.best_genome(pair[0], pair[1])
			var has_harpoon := false
			for part in g.get("tools", []):
				if part is Dictionary and str(part.get("kind", "")) == "harpoon":
					has_harpoon = true
					break
			assert_true(has_harpoon, "%s (%s) traveller carries a harpoon" % [pair[0], pair[1]])
	Evolution.frozen = saved_frozen
