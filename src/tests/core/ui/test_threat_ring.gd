# Tests for ThreatRing: which ships it shows and which way their arrows point.

extends GutTest

const ThreatRing = preload("res://src/core/ui/main_hud/threat_ring.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")


func before_each():
	GameState.reset_state()


func after_each():
	GlobalRefs.player_agent_body = null
	GlobalRefs.main_camera = null
	GameState.reset_state()


func _ship(faction: String, at: Vector3, agent_type: String = "npc") -> Node:
	var body = AgentScript.new()
	body.agent_type = agent_type
	body.faction = faction
	body.translation = at
	add_child_autofree(body)
	return body


func test_it_shows_hostile_ships_in_range_only():
	var player = _ship("player", Vector3.ZERO, "player")
	var raider = _ship("raiders", Vector3(0, 0, 1000))  # Bare hulls: 1500 m signature, sensors 1
	var friend = _ship("verdant", Vector3(0, 0, 800))
	var unseen = _ship("raiders", Vector3(0, 0, 5000))
	var docked = _ship("raiders", Vector3(0, 0, 500))
	docked.is_docked = true
	var shown: Array = ThreatRing.threats(player, [player, raider, friend, unseen, docked])
	assert_eq(shown, [raider], "Hostile, detected, undocked")


func test_arrows_point_the_way_to_turn():
	var camera := Transform.IDENTITY  # Looking down -Z, up +Y
	assert_eq(ThreatRing.screen_direction(camera, Vector3(100, 0, 50)), Vector2(1, 0), "Behind and to the right: right")
	assert_eq(ThreatRing.screen_direction(camera, Vector3(0, 100, 50)), Vector2(0, -1), "Above: up the screen")
	assert_eq(ThreatRing.screen_direction(camera, Vector3(0, 0, 100)), Vector2(0, 1), "Dead astern: down")


class SeerStub extends Spatial:
	var sees: bool = true
	func detects(_other) -> bool:
		return sees


func test_an_arrow_is_dim_while_the_hostile_has_not_seen_the_player():
	var ship = SeerStub.new()
	add_child_autofree(ship)
	var bright: Color = ThreatRing.arrow_colour(ship, null, 1.0)
	assert_eq(bright, Constants.THREAT_COLOR, "Near, and it sees the player: full red")
	ship.sees = false
	var dim: Color = ThreatRing.arrow_colour(ship, null, 1.0)
	assert_almost_eq(dim.r, Constants.THREAT_COLOR.r * Constants.UI_UNAWARE_DIM, 0.001)
	assert_almost_eq(dim.a, Constants.UI_UNAWARE_ALPHA, 0.001)


func test_threat_ring_clears_canvas_when_threats_leave_or_player_docks_or_zone_unloads():
	var camera := Camera.new()
	add_child_autofree(camera)
	camera.current = true
	GlobalRefs.main_camera = camera
	var player = _ship("player", Vector3.ZERO, "player")
	GlobalRefs.player_agent_body = player
	var raider = _ship("raiders", Vector3(0, 0, 1000))
	var ring = ThreatRing.new()
	add_child_autofree(ring)

	ring._process(0.0)
	assert_true(ring._canvas.visible, "Off-screen detected hostile shows canvas")
	assert_true(ring._had_arrows)
	assert_true(ring.visible)

	raider.translation = Vector3(0, 0, 5000)  # Drops out of sensor range between refresh ticks
	ring._process(0.01)
	assert_false(ring._canvas.visible, "Out-of-range hostile clears canvas immediately")
	assert_false(ring._had_arrows)
	assert_true(ring.visible, "ThreatRing.visible stays owned by MainHUD")

	raider.translation = Vector3(0, 0, 1000)
	ring._refresh_left = 0.0
	ring._process(0.0)
	assert_true(ring._canvas.visible)

	player.is_docked = true
	ring._process(0.01)
	assert_false(ring._canvas.visible, "Docking clears threat ring")
	assert_false(ring._had_arrows)

	player.is_docked = false
	ring._refresh_left = 0.0
	ring._process(0.0)
	assert_true(ring._canvas.visible)

	EventBus.emit_signal("zone_unloading", null)
	assert_false(ring._canvas.visible, "Zone unload clears threat ring")
	assert_false(ring._had_arrows)
