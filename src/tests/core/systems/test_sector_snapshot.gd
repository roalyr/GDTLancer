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


func before_each():
	_saved_save_dir = GameStateManager.save_dir
	GameStateManager.save_dir = "user://test_snapshot_saves/"
	GameState.reset_state()


func after_each():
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
	assert_true(GameStateManager.save_game(98), "Save game with sector_snapshots")
	GameState.reset_state()
	assert_true(GameState.sector_snapshots.empty(), "Reset clears snapshots")
	assert_true(GameStateManager.load_game(98), "Load game restores snapshots")
	assert_true(GameState.sector_snapshots.has("sector_vidr"))
	assert_almost_eq(float(GameState.sector_snapshots["sector_vidr"]["saved_at"]), 1234.5, 0.01)
	assert_almost_eq(float(GameState.sector_snapshots["sector_vidr"]["beacons"]["VidrBField"]["heat"]), 2.5, 0.01)
