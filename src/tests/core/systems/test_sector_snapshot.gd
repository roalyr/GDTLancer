# Tests for SectorSnapshot (Option A): beacon decay, respawn timer catch-up, wreck persistence/TTL,
# and GameStateManager save/load round-trip.

extends GutTest

const SectorSnapshot = preload("res://src/core/systems/sector_snapshot.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")


class FakeLayout:
	extends Node
	var network: Node = null


class FakeNetwork:
	extends Node
	var beacons: Array = []


class FakeBeacon:
	extends Node
	var heat: float = 0.0
	var traffic: float = 0.0


class FakeSpawner:
	extends Node
	var spawned_wrecks: Array = []

	func spawn_npc_from_template(_path: String, pos: Vector3, overrides: Dictionary = {}) -> RigidBody:
		var body = AgentScript.new()
		var tmpl := ShipTemplate.new()
		tmpl.template_id = str(overrides.get("ship_template_id", "ship_default"))
		body.ship_template = tmpl
		body.faction = str(overrides.get("faction", "raiders"))
		add_child(body)
		body.global_transform.origin = pos
		spawned_wrecks.append(body)
		return body


var _saved_save_dir: String = ""
var _saved_frozen: bool = false
var _saved_has_subcap_layout: bool = false
var _saved_subcap_layout = null
var _wrote_saves: bool = false


func before_each():
	_wrote_saves = false
	_saved_save_dir = GameStateManager.save_dir
	_saved_frozen = Evolution.frozen
	_saved_has_subcap_layout = TemplateDatabase.sector_layouts.has("_test_subcap_sector")
	_saved_subcap_layout = TemplateDatabase.sector_layouts.get("_test_subcap_sector", null)
	GameStateManager.save_dir = "user://test_snapshot_saves/"
	GameState.reset_state()


func after_each():
	GlobalRefs.player_agent_body = null
	GlobalRefs.current_zone = null
	GlobalRefs.agent_container = null
	Evolution.frozen = _saved_frozen
	Evolution.new_run()
	if _saved_has_subcap_layout:
		TemplateDatabase.sector_layouts["_test_subcap_sector"] = _saved_subcap_layout
	else:
		TemplateDatabase.sector_layouts.erase("_test_subcap_sector")
	if _wrote_saves:
		GameStateManager.save_dir = "user://test_snapshot_saves/"
		GameStateManager.delete_all_saves()
	GameStateManager.save_dir = _saved_save_dir
	GameState.reset_state()


func test_beacon_heat_and_traffic_decay_across_elapsed_time():
	var layout := FakeLayout.new()
	var net := FakeNetwork.new()
	var b := FakeBeacon.new()
	b.name = "BeltA"
	b.heat = 4.0
	b.traffic = 8.0
	net.beacons.append(b)
	layout.network = net
	add_child_autofree(layout)
	add_child_autofree(net)
	add_child_autofree(b)

	GameState.world_time = 100.0
	var snap: Dictionary = SectorSnapshot.capture(layout, [], [], [], get_tree())
	assert_true(snap.beacons.has("BeltA"))

	GameState.world_time += Constants.BEACON_HEAT_HALF_LIFE
	b.heat = 0.0
	b.traffic = 0.0
	var spawner := FakeSpawner.new()
	add_child_autofree(spawner)
	SectorSnapshot.restore(snap, spawner, layout, [], [], [])
	assert_almost_eq(b.heat, 2.0, 0.05, "Beacon heat decays by half over one heat half-life")
	assert_almost_eq(b.traffic, 8.0 * pow(0.5, Constants.BEACON_HEAT_HALF_LIFE / Constants.BEACON_TRAFFIC_HALF_LIFE), 0.05, "Beacon traffic decays by traffic half-life")


func test_dead_slot_respawn_timers_advance_on_return():
	var layout := FakeLayout.new()
	add_child_autofree(layout)
	var spawner := FakeSpawner.new()
	add_child_autofree(spawner)

	GameState.world_time = 200.0
	var now: float = Evolution.game_time
	var haven_slots := [
		{"haven": {"id": "h1"}, "faction": "verdant", "body": null, "ready_at": now + 60.0, "extra": 0},
		{"haven": {"id": "h1"}, "faction": "verdant", "body": null, "ready_at": now + 20.0, "extra": 0},
	]
	var snap: Dictionary = SectorSnapshot.capture(layout, haven_slots, [], [], get_tree())

	GameState.world_time = 230.0
	var restored := [
		{"haven": {"id": "h1"}, "faction": "verdant", "body": null, "ready_at": 0.0, "extra": 0},
		{"haven": {"id": "h1"}, "faction": "verdant", "body": null, "ready_at": 0.0, "extra": 0},
	]
	SectorSnapshot.restore(snap, spawner, layout, restored, [], [])
	assert_almost_eq(restored[0].ready_at, Evolution.game_time + 30.0, 0.5, "Remaining respawn time reduced by elapsed world_time")
	assert_almost_eq(restored[1].ready_at, Evolution.game_time, 0.5, "Expired respawn timer is immediately ready")


func test_wrecks_persist_and_expire_past_ttl():
	var layout := FakeLayout.new()
	add_child_autofree(layout)
	var spawner := FakeSpawner.new()
	add_child_autofree(spawner)

	var fresh_wreck := AgentScript.new()
	var tmpl := ShipTemplate.new()
	tmpl.template_id = "ship_default"
	fresh_wreck.ship_template = tmpl
	fresh_wreck.faction = "raiders"
	add_child_autofree(fresh_wreck)
	fresh_wreck.global_transform.origin = Vector3(1200, 300, -400)
	fresh_wreck.become_wreck()
	fresh_wreck.salvage = {"test_scrap": 7}

	GameState.world_time = 500.0
	var snap: Dictionary = SectorSnapshot.capture(layout, [], [], [], get_tree())
	assert_eq(snap.wrecks.size(), 1, "Captured wreck")

	fresh_wreck.queue_free()
	yield(get_tree(), "idle_frame")

	GameState.world_time = 500.0 + 100.0
	SectorSnapshot.restore(snap, spawner, layout, [], [], [])
	assert_eq(spawner.spawned_wrecks.size(), 1, "Fresh wreck restored before TTL")
	assert_true(spawner.spawned_wrecks[0].is_wreck)
	assert_eq(int(spawner.spawned_wrecks[0].salvage.get("test_scrap", 0)), 7, "Salvage preserved")
	assert_almost_eq(spawner.spawned_wrecks[0].global_transform.origin, Vector3(1200, 300, -400), Vector3.ONE * 0.1)

	spawner.spawned_wrecks[0].queue_free()
	spawner.spawned_wrecks.clear()
	yield(get_tree(), "idle_frame")

	GameState.world_time = 500.0 + Constants.SECTOR_SNAPSHOT_WRECK_TTL + 10.0
	SectorSnapshot.restore(snap, spawner, layout, [], [], [])
	assert_eq(spawner.spawned_wrecks.size(), 0, "Expired wreck skipped past TTL")


func test_sector_snapshots_survive_save_and_load_round_trip():
	GameState.player_ship_template_id = "ship_default"
	GameState.current_sector_id = "sector_cob"
	GameState.sector_snapshots = {
		"sector_vidr": {
			"saved_at": 1234.5,
			"beacons": {"VidrBField": {"heat": 2.5, "traffic": 1.25}},
			"haven_slots": [{"alive": false, "respawn_in": 45.0}],
			"subcap_slots": [],
			"platform_slots": [{"alive": true, "hull": 0.75}],
			"wrecks": [],
		}
	}
	_wrote_saves = true
	assert_true(GameStateManager.save_game(98), "Save game with sector_snapshots")
	GameState.reset_state()
	assert_true(GameState.sector_snapshots.empty(), "Reset clears snapshots")
	assert_true(GameStateManager.load_game(98), "Load game restores snapshots")
	assert_true(GameState.sector_snapshots.has("sector_vidr"))
	assert_almost_eq(float(GameState.sector_snapshots["sector_vidr"]["saved_at"]), 1234.5, 0.01)
	assert_almost_eq(float(GameState.sector_snapshots["sector_vidr"]["beacons"]["VidrBField"]["heat"]), 2.5, 0.01)


func _make_ai_ship(faction_id: String, pos: Vector3, role: String = "combat") -> RigidBody:
	var AIScript = load("res://src/modules/piloting/ship_controller_ai.gd")
	var body = AgentScript.new()
	body.faction = faction_id
	body.hull_max = 200.0
	body.hull = 200.0
	body.power_max = 100.0
	body.power = 100.0
	var tmpl := ShipTemplate.new()
	tmpl.template_id = "ship_default"
	tmpl.hull_integrity = 200
	body.ship_template = tmpl
	var ai = AIScript.new()
	ai.name = Constants.AI_CONTROLLER_NODE_NAME
	ai.agent_script = body
	ai._job_override = role
	body.add_child(ai)
	add_child_autofree(body)
	body.global_transform.origin = pos
	return body


class FullFakeSpawner:
	extends Node
	var test_owner = null
	var next_faction := "raiders"
	var next_role := "combat"
	var spawned_wrecks: Array = []

	func _spawn_haven_npc(_layout, haven: Dictionary, faction: String):
		return test_owner._make_ai_ship(faction, haven.station.global_transform.origin, next_role)

	func _spawn_haven_life(_layout, haven: Dictionary, faction: String, _life: Dictionary):
		return test_owner._make_ai_ship(faction, haven.station.global_transform.origin, next_role)

	func spawn_platform(_station, faction: String, _at: Vector3):
		var p = AgentScript.new()
		p.faction = faction
		p.is_platform = true
		p.hull_max = 500.0
		p.hull = 500.0
		add_child(p)
		return p

	func spawn_npc_from_template(_path: String, pos: Vector3, overrides: Dictionary = {}) -> RigidBody:
		var body = AgentScript.new()
		var tmpl := ShipTemplate.new()
		tmpl.template_id = str(overrides.get("ship_template_id", "ship_default"))
		body.ship_template = tmpl
		body.faction = str(overrides.get("faction", "raiders"))
		add_child(body)
		body.global_transform.origin = pos
		spawned_wrecks.append(body)
		return body


func test_save_load_restores_hostile_combat_state_grudge_and_velocity():
	var AIScript = load("res://src/modules/piloting/ship_controller_ai.gd")
	var player = AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	add_child_autofree(player)
	player.global_transform.origin = Vector3(100, 0, 200)
	player.linear_velocity = Vector3(15, 0, -25)
	GlobalRefs.player_agent_body = player

	var station := Spatial.new()
	station.name = "TestStation"
	add_child_autofree(station)

	var raider = _make_ai_ship("raiders", Vector3(450, 10, -320), "hunt")
	raider.linear_velocity = Vector3(-40, 2, 18)
	raider.hull = 120.0
	raider.bounties = {"verdant": 500.0}
	raider._hold_grudge(player)
	var raider_ai = raider.get_node(Constants.AI_CONTROLLER_NODE_NAME)
	raider_ai._target_agent = player
	raider_ai._change_state(AIScript.AIState.COMBAT)

	var layout := FakeLayout.new()
	var net := FakeNetwork.new()
	layout.network = net
	add_child_autofree(layout)
	add_child_autofree(net)

	var haven_slots := [{"haven": {"id": "h1", "station": station}, "faction": "raiders", "body": raider, "ready_at": 0.0, "extra": 0}]
	var snap: Dictionary = SectorSnapshot.capture(layout, haven_slots, [], [], get_tree())

	# Simulate fresh zone restore
	raider.queue_free()
	player.linear_velocity = Vector3.ZERO
	var spawner := FullFakeSpawner.new()
	spawner.test_owner = self
	spawner.next_role = "hunt"
	add_child_autofree(spawner)
	var restored_slots := [{"haven": {"id": "h1", "station": station}, "faction": "raiders", "body": null, "ready_at": 0.0, "extra": 0}]
	SectorSnapshot.restore(snap, spawner, layout, restored_slots, [], [])

	var restored = restored_slots[0].body
	assert_not_null(restored, "Hostile raider respawned")
	assert_almost_eq(restored.global_transform.origin.x, 450.0, 0.01)
	assert_almost_eq(restored.global_transform.origin.z, -320.0, 0.01)
	assert_almost_eq(restored.linear_velocity.x, -40.0, 0.01)
	assert_almost_eq(restored.hull, 120.0, 0.01)
	assert_eq(float(restored.bounties.get("verdant", 0.0)), 500.0)
	assert_true(restored._grudges.has(player.get_instance_id()), "Grudge on player preserved")
	var r_ai = restored.get_node(Constants.AI_CONTROLLER_NODE_NAME)
	assert_eq(r_ai._current_state, AIScript.AIState.COMBAT, "Raider resumes COMBAT")
	assert_eq(r_ai._target_agent, player, "Raider still targets player")
	assert_almost_eq(player.linear_velocity.x, 15.0, 0.01, "Player velocity restored")
	GlobalRefs.player_agent_body = null


func test_save_load_restores_player_escort_wing_and_caravan():
	var AIScript = load("res://src/modules/piloting/ship_controller_ai.gd")
	var PlayerCtrlScript = load("res://src/modules/piloting/player_controller_ship.gd")
	var Interactions = load("res://src/core/systems/interactions.gd")
	var player = AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	var pctrl = PlayerCtrlScript.new()
	pctrl.name = Constants.PLAYER_INPUT_HANDLER_NAME
	pctrl.agent_body = player
	player.add_child(pctrl)
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player

	var station := Spatial.new()
	station.name = "VerdantStation"
	station.add_to_group("faction_station")
	add_child_autofree(station)

	var trader = _make_ai_ship("verdant", Vector3(200, 0, 0), "trade")
	var trader_ai = trader.get_node(Constants.AI_CONTROLLER_NODE_NAME)
	trader_ai._station = station
	trader_ai.admit_player(player)
	trader_ai._change_state(AIScript.AIState.DEPART)

	var wingman = _make_ai_ship("verdant", Vector3(-150, 0, 100), "patrol")
	var wing_ai = wingman.get_node(Constants.AI_CONTROLLER_NODE_NAME)
	wing_ai.follow_player(player, true)

	pctrl.set_escort_ward(trader)

	var layout := FakeLayout.new()
	var net := FakeNetwork.new()
	layout.network = net
	add_child_autofree(layout)
	add_child_autofree(net)

	var haven_slots := [
		{"haven": {"id": "h1", "station": station}, "faction": "verdant", "body": trader, "ready_at": 0.0, "extra": 0},
		{"haven": {"id": "h1", "station": station}, "faction": "verdant", "body": wingman, "ready_at": 0.0, "extra": 0},
	]
	var snap: Dictionary = SectorSnapshot.capture(layout, haven_slots, [], [], get_tree())

	pctrl.set_escort_ward(null)
	trader.queue_free()
	wingman.queue_free()

	var spawner := FullFakeSpawner.new()
	spawner.test_owner = self
	add_child_autofree(spawner)
	var restored_slots := [
		{"haven": {"id": "h1", "station": station}, "faction": "verdant", "body": null, "ready_at": 0.0, "extra": 0},
		{"haven": {"id": "h1", "station": station}, "faction": "verdant", "body": null, "ready_at": 0.0, "extra": 0},
	]
	SectorSnapshot.restore(snap, spawner, layout, restored_slots, [], [])

	var r_trader = restored_slots[0].body
	var r_wing = restored_slots[1].body
	assert_eq(pctrl.escort_ward, r_trader, "Player escorting trader resumed")
	assert_true(Interactions.is_active(player, r_trader, "caravan"), "Player caravan resumed")
	assert_true(Interactions.is_active(player, r_wing, "wing"), "Player wing resumed")
	assert_eq(r_trader.get_node(Constants.AI_CONTROLLER_NODE_NAME)._station, station, "Trader destination preserved")
	GlobalRefs.player_agent_body = null


func test_suppress_next_unload_snapshot_preserves_loaded_snapshot():
	var AgentSys = load("res://src/core/systems/agent_system.gd")
	var sys = AgentSys.new()
	add_child_autofree(sys)
	sys._active_sector_id = "sector_elace"
	GameState.sector_snapshots["sector_elace"] = {"saved_at": 999.0, "marker": true}
	var zone := Spatial.new()
	add_child_autofree(zone)
	GameState.current_zone_instance = zone
	sys.suppress_next_unload_snapshot()
	sys._on_zone_unloading(zone)
	assert_true(GameState.sector_snapshots["sector_elace"].has("marker"), "Unloading old zone did not overwrite loaded snapshot")
	GameState.current_zone_instance = null


func test_subcapital_epoch_survives_play_mode_serialize_deserialize():
	var was_frozen: bool = Evolution.frozen
	var had_test_layout: bool = TemplateDatabase.sector_layouts.has("_test_subcap_sector")
	if not had_test_layout:
		TemplateDatabase.sector_layouts["_test_subcap_sector"] = {"havens": [{"id": "station_elace_home", "ships": {"freeport": 1}}]}
	Evolution.frozen = true
	Evolution.new_run()
	var life: Dictionary = Evolution.begin_subcapital_life("freeport", "station_elace_home", "epoch")
	assert_false(life.empty(), "Freeport epoch subcapital spawned")
	var uid: String = str(life.uid)
	var saved: Dictionary = Evolution.serialize()
	Evolution.new_run()
	assert_true(Evolution.deserialize(saved), "Play-mode deserialize succeeded")
	var resumed: Dictionary = Evolution.resume_life(uid)
	assert_false(resumed.empty(), "Subcapital epoch life was not dropped during _deserialize_play")
	assert_eq(str(resumed.get("ship_template_id", "")), "preset_ship_archetype_epoch", "Epoch stays Epoch across load")
	if not had_test_layout:
		TemplateDatabase.sector_layouts.erase("_test_subcap_sector")
	Evolution.frozen = was_frozen
	Evolution.new_run()


func test_player_patrol_time_and_payout_survive_save_and_load():
	var Wages = load("res://src/core/systems/wages.gd")
	var PlayerCtrlScript = load("res://src/modules/piloting/player_controller_ship.gd")
	var player = AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	var pctrl = PlayerCtrlScript.new()
	pctrl.name = Constants.PLAYER_INPUT_HANDLER_NAME
	pctrl.agent_body = player
	player.add_child(pctrl)
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player

	var ward = _make_ai_ship("freeport", Vector3(50, 0, 0), "trade")
	pctrl.set_escort_ward(ward)
	Wages.on_escort(player, 1800.0)
	assert_almost_eq(float(GameState.player_patrol_time.get("freeport", 0.0)), 1800.0, 0.01)

	GameState.player_ship_template_id = "ship_default"
	GameState.current_sector_id = "sector_cob"
	_wrote_saves = true
	assert_true(GameStateManager.save_game(97), "Save game with patrol time")
	GameState.reset_state()
	assert_true(GameState.player_patrol_time.empty())
	assert_true(GameStateManager.load_game(97), "Load game restores patrol time")
	assert_almost_eq(float(GameState.player_patrol_time.get("freeport", 0.0)), 1800.0, 0.01, "Accumulated escort/patrol seconds restored")

	var loaded_player = AgentScript.new()
	loaded_player.agent_type = "player"
	loaded_player.faction = "player"
	loaded_player.set_meta("patrol_time", GameState.player_patrol_time.duplicate())
	add_child_autofree(loaded_player)
	assert_almost_eq(Wages.take_patrol_time(loaded_player, "freeport"), 1800.0, 0.01, "Payout time available at station after load")
	assert_true(GameState.player_patrol_time.get("freeport", 0.0) == 0.0)
	GlobalRefs.player_agent_body = null


func test_player_wing_capture_and_agent_system_respawn_round_trip():
	var AgentSys = load("res://src/core/systems/agent_system.gd")
	var prev_container = GlobalRefs.agent_container
	var prev_player = GlobalRefs.player_agent_body
	var prev_zone = GlobalRefs.current_zone
	var prev_spawner = GlobalRefs.agent_spawner
	var prev_assets = GlobalRefs.asset_system
	var had_preset: bool = TemplateDatabase.presets.has("preset_ship_archetype_basalt")
	if not had_preset:
		TemplateDatabase.presets["preset_ship_archetype_basalt"] = load(Constants.ARCHETYPE_SHIPS_DIR.plus_file("preset_ship_archetype_basalt.tres"))

	var assets = load("res://src/core/systems/asset_system.gd").new()
	add_child_autofree(assets)
	GlobalRefs.asset_system = assets

	var container := Spatial.new()
	add_child_autofree(container)
	GlobalRefs.agent_container = container
	GlobalRefs.current_zone = container

	var player := AgentScript.new()
	player.agent_type = "player"
	player.faction = "player"
	add_child_autofree(player)
	player.global_transform.origin = Vector3(100, 0, 100)
	GlobalRefs.player_agent_body = player

	var wing := _make_ai_ship("verdant", Vector3(-240, 15, 320), "patrol")
	wing.ship_template.template_id = "preset_ship_archetype_basalt"
	wing.cargo_capacity = 20
	wing.hull = 150.0
	wing.add_cargo("ore", 3)
	var wing_ai = wing.get_node(Constants.AI_CONTROLLER_NODE_NAME)
	wing_ai.follow_player(player, true)

	GameState.current_sector_id = "sector_cob"
	GameState.player_wing = SectorSnapshot.capture_player_wing(get_tree())
	assert_eq(GameState.player_wing.size(), 1, "Captured one wingman")
	wing.queue_free()
	yield(get_tree(), "idle_frame")

	var sys = AgentSys.new()
	sys.populate_sectors = false
	add_child_autofree(sys)
	sys._player_agent_body = player

	# Same-sector save/load: wingman spawns at exact saved position
	sys._spawn_player_wing(player.global_transform.origin, false)
	var restored_same: Array = []
	for body in get_tree().get_nodes_in_group("agent_body"):
		if not is_instance_valid(body) or body == player or body.get("is_wreck"):
			continue
		var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
		if ai != null and ai.has_method("player_role") and ai.player_role() == "wing":
			restored_same.append(body)
	assert_eq(restored_same.size(), 1, "Wingman respawned on same-sector load")
	if restored_same.size() == 1:
		var r_body = restored_same[0]
		assert_almost_eq(r_body.global_transform.origin, Vector3(-240, 15, 320), Vector3.ONE * 0.1, "Same-sector load preserves wingman position")
		assert_almost_eq(r_body.hull / max(r_body.hull_max, 1.0), 0.75, 0.02, "Hull share preserved")
		assert_eq(int(r_body.cargo.get("ore", 0)), 3, "Wingman cargo preserved")
		assert_eq(str(r_body.ship_template.template_id), "preset_ship_archetype_basalt", "Wingman ship template preserved")

		# Cross-sector jump: wingman spawns near player's new anchor
		GameState.current_sector_id = "sector_vidr"
		GameState.player_wing = SectorSnapshot.capture_player_wing(get_tree())
		r_body.get_parent().queue_free()
		yield(get_tree(), "idle_frame")

		var jump_anchor := Vector3(5000, 0, -5000)
		player.global_transform.origin = jump_anchor
		sys._spawn_player_wing(jump_anchor, true)
		var restored_jump: Array = []
		for body in get_tree().get_nodes_in_group("agent_body"):
			if not is_instance_valid(body) or body == player or body.get("is_wreck"):
				continue
			var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
			if ai != null and ai.has_method("player_role") and ai.player_role() == "wing":
				restored_jump.append(body)
		assert_eq(restored_jump.size(), 1, "Wingman respawned after sector jump")
		if restored_jump.size() == 1:
			var j_body = restored_jump[0]
			assert_lt(j_body.global_transform.origin.distance_to(jump_anchor), 500.0, "Jump-in spawns wingman in formation near player")
			j_body.get_parent().queue_free()

	GameState.player_wing.clear()
	if not had_preset:
		TemplateDatabase.presets.erase("preset_ship_archetype_basalt")
	GlobalRefs.agent_container = prev_container
	GlobalRefs.player_agent_body = prev_player
	GlobalRefs.current_zone = prev_zone
	GlobalRefs.agent_spawner = prev_spawner
	GlobalRefs.asset_system = prev_assets
