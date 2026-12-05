# Tests for AgentSystem (AgentSpawner): player and NPC spawning from templates.

extends GutTest

# --- Test Subjects ---
const AgentSystem = preload("res://src/core/systems/agent_system.gd")
const AgentTemplate = preload("res://schema/agent_template.gd")

# --- Helpers ---
const MOCK_AGENT_SCENE = "res://src/tests/helpers/mock_agent.tscn"
const SignalCatcher = preload("res://src/tests/helpers/signal_catcher.gd")

# --- Test State ---
var agent_system_instance = null
var mock_agent_container = null
var signal_catcher = null
const PLAYER_UID = 0
var _original_locations = {}


func before_each():
	_original_locations = TemplateDatabase.locations
	TemplateDatabase.locations = {
		Constants.INITIAL_SECTOR_ID: {
			"jump_in_distance": 2000.0,
			"sector_type": "system"
		}
	}
	GameState.current_sector_id = Constants.INITIAL_SECTOR_ID

	# 1. Clean and set up the global state
	GameState.player_ship_template_id = "ship_default"
	GameState.player_position = Vector3.ZERO
	GameState.player_rotation = Vector3.ZERO
	GameState.player_docked_at = ""
	GameState.player_arrival_direction = Vector3.ZERO
	GameState.player_arrived_from_sector = ""

	# 2. Create mock scene nodes required by the AgentSystem
	mock_agent_container = Node.new()
	mock_agent_container.name = "MockAgentContainer"
	add_child_autofree(mock_agent_container)
	GlobalRefs.agent_container = mock_agent_container

	# 3. Instantiate the system we are testing
	agent_system_instance = AgentSystem.new()
	agent_system_instance.populate_sectors = false  # Only the player; population is tested separately.
	add_child_autofree(agent_system_instance)

	# 4. Setup signal catcher
	signal_catcher = SignalCatcher.new()
	add_child_autofree(signal_catcher)
	EventBus.connect("agent_spawned", signal_catcher, "_on_signal_received")
	EventBus.connect("player_spawned", signal_catcher, "_on_signal_received")


func after_each():
	TemplateDatabase.locations = _original_locations
	# Clean up global state and references
	GameState.player_ship_template_id = ""
	GameState.player_position = Vector3.ZERO
	GameState.player_rotation = Vector3.ZERO
	GameState.player_docked_at = ""
	GameState.player_arrival_direction = Vector3.ZERO
	GameState.player_arrived_from_sector = ""
	GlobalRefs.agent_container = null
	GlobalRefs.agent_spawner = null
	GlobalRefs.player_agent_body = null
	
	if EventBus.is_connected("agent_spawned", signal_catcher, "_on_signal_received"):
		EventBus.disconnect("agent_spawned", signal_catcher, "_on_signal_received")
	if EventBus.is_connected("player_spawned", signal_catcher, "_on_signal_received"):
		EventBus.disconnect("player_spawned", signal_catcher, "_on_signal_received")

	agent_system_instance = null


# --- Test Cases ---

func test_spawn_player_on_zone_loaded():
	watch_signals(EventBus) # Watch EventBus to inspect signal history
	
	# Simulate the zone_loaded signal being emitted
	agent_system_instance._on_Zone_Loaded(null, null, mock_agent_container)
	
	# Assert that a player agent was created in the container
	assert_eq(mock_agent_container.get_child_count(), 1, "AgentContainer should have one child after player spawn.")
	
	# Assert that the correct signals were fired
	assert_signal_emitted(EventBus, "agent_spawned")
	assert_signal_emitted(EventBus, "player_spawned")

	# --- FIX: Specifically get the parameters for the agent_spawned signal ---
	var captured_args = get_signal_parameters(EventBus, "agent_spawned")
	assert_not_null(captured_args, "Should have captured parameters for agent_spawned.")
	
	var spawned_body = captured_args[0]
	var init_data = captured_args[1]
	
	assert_true(is_instance_valid(spawned_body), "Signal should contain a valid agent body.")
	assert_eq(init_data["agent_uid"], PLAYER_UID, "Spawned agent should be linked to the player UID.")
	assert_eq(init_data["overrides"]["agent_type"], "player", "Player spawn should be typed as player.")
	assert_eq(
		init_data["overrides"]["ship_template_id"],
		"ship_default",
		"Player spawn should fly the ship from GameState."
	)


func test_spawn_agent_with_overrides():
	var template = AgentTemplate.new()
	var overrides = {"agent_type": "test_npc", "template_id": "npc_fighter"}
	var npc_uid = 123
	
	var agent_body = agent_system_instance.spawn_agent(MOCK_AGENT_SCENE, Vector3.ZERO, template, overrides, npc_uid)

	assert_not_null(agent_body, "Spawner should return a valid RigidBody instance.")
	assert_eq(agent_body.agent_type, "test_npc", "Agent type override should be applied.")
	assert_eq(agent_body.template_id, "npc_fighter", "Template ID override should be applied.")
	assert_eq(agent_body.agent_uid, npc_uid, "Agent UID should be set correctly.")


func test_spawn_player_on_route_arrival_preserves_saved_rotation():
	GameState.player_arrival_direction = Vector3(0, 0, -1)
	GameState.player_rotation = Vector3(15, 120, -5)

	agent_system_instance._on_Zone_Loaded(null, null, mock_agent_container)

	assert_eq(mock_agent_container.get_child_count(), 1, "Route-arrival spawn should still create the player agent.")
	var spawned_body = GlobalRefs.player_agent_body
	assert_eq(
		spawned_body.rotation_degrees,
		Vector3(15, 120, -5),
		"Route-arrival spawns should preserve the player's saved global orientation."
	)
	var distance_from_origin = spawned_body.global_transform.origin.length()
	assert_true(
		distance_from_origin >= 1799.0 and distance_from_origin <= 2201.0,
		"Route-arrival spawns should apply a varied offset near the anchor position (+/- 10%)."
	)
	assert_true(
		spawned_body.global_transform.origin.normalized().dot(Vector3(0, 0, -1)) > 0.8,
		"Route arrivals should land on the side facing the system the jump came from."
	)


func test_respawn_player_in_place_converts_wreck_and_spawns_live_ship():
	agent_system_instance._on_Zone_Loaded(null, null, mock_agent_container)
	var old_wreck = GlobalRefs.player_agent_body
	assert_not_null(old_wreck)
	old_wreck.is_wreck = true
	agent_system_instance.respawn_player_in_place()
	assert_eq(old_wreck.agent_type, "npc", "Old player wreck becomes salvageable NPC wreck")
	assert_null(old_wreck.get_node_or_null(Constants.PLAYER_INPUT_HANDLER_NAME), "Old wreck loses PlayerInputHandler")
	var new_player = GlobalRefs.player_agent_body
	assert_not_null(new_player)
	assert_ne(new_player, old_wreck, "Respawn creates a fresh live player body")
	assert_false(new_player.is_wreck, "New player ship is not a wreck")
