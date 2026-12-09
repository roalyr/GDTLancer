# Tests for MainHUD projected targets, overlay toggles and target brackets.

extends "res://addons/gut/test.gd"

var MainHUDScene = load("res://scenes/ui/hud/main_hud.tscn")
var MainHUDScript = load("res://src/core/ui/main_hud/main_hud.gd")
var ProjectedTargetBracketScene = load("res://scenes/ui/hud/projected_target_bracket.tscn")
var ProjectedTargetBracketScript = load("res://src/core/ui/main_hud/projected_target_bracket.gd")
var LocationTemplateScript = load("res://schema/location_template.gd")
var RouteTargetScript = load("res://src/core/targeting/route_target.gd")
var NavigationSystemScript = load("res://src/core/agents/components/navigation_system.gd")
var DockableStationScript = load("res://src/scenes/game_world/station/dockable_station.gd")
var AgentScript = load("res://src/core/agents/agent.gd")
var HUDTargetProjectorClass = load("res://src/core/ui/main_hud/hud_target_projector.gd")
var PlayerControllerShipScript = load("res://src/modules/piloting/player_controller_ship.gd")
var StateFreeFlightScript = load("res://src/modules/piloting/player_input_states/state_free_flight.gd")

var _saved_locations: Dictionary = {}


func before_each():
	_saved_locations = TemplateDatabase.locations
	TemplateDatabase.locations = {}


func after_each():
	GlobalRefs.main_hud = null
	GlobalRefs.player_agent_body = null
	GlobalRefs.main_camera = null
	GlobalRefs.current_zone = null
	GameState.reset_state()
	TemplateDatabase.locations = _saved_locations


func test_collect_world_projected_targets_includes_scene_objects_and_npcs_but_excludes_player_and_jump_points():
	var zone = Spatial.new()
	zone.name = "ZoneRoot"
	add_child_autofree(zone)

	var station = StaticBody.new()
	station.set_script(DockableStationScript)
	station.name = "Station Elace a1"
	zone.add_child(station)

	var star = StaticBody.new()
	star.name = "Star Elace"
	zone.add_child(star)

	var jump_point = StaticBody.new()
	jump_point.name = "JumpPoint"
	zone.add_child(jump_point)
	jump_point.add_to_group("jump_point")

	var player = RigidBody.new()
	player.set_script(AgentScript)
	player.name = "Player"
	player.agent_type = "player"
	zone.add_child(player)

	var npc = RigidBody.new()
	npc.set_script(AgentScript)
	npc.name = "NPC Ship"
	npc.agent_type = "npc"
	zone.add_child(npc)

	GlobalRefs.current_zone = zone
	GlobalRefs.player_agent_body = player

	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera

	var hit_surface = StaticBody.new()
	hit_surface.name = "HitSurface"
	hit_surface.collision_layer = 0
	npc.add_child(hit_surface)

	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var targets: Array = hud._collect_world_projected_targets()

	assert_has(targets, station, "Dockable stations should get projected HUD targets.")
	assert_has(targets, star, "Static scene objects should get projected HUD targets.")
	assert_has(targets, npc, "NPC agents should get projected HUD targets.")
	assert_false(targets.has(hit_surface), "HitSurface StaticBodies should never get projected HUD brackets, even when disabled on layer 0.")
	assert_false(targets.has(player), "The player agent should not get a self-targeting HUD bracket.")
	assert_false(targets.has(jump_point), "Legacy physical jump points should not get projected HUD brackets.")


func test_navigation_system_accessor_returns_current_command_type() -> void:
	var navigation_system = autofree(NavigationSystemScript.new())
	navigation_system._current_command = {"type": navigation_system.CommandType.APPROACH}

	assert_eq(
		navigation_system.get_current_command_type(),
		navigation_system.CommandType.APPROACH,
		"NavigationSystem should expose the active command type through the HUD-safe accessor."
	)

	navigation_system._current_command = {}
	assert_eq(
		navigation_system.get_current_command_type(),
		navigation_system.CommandType.IDLE,
		"NavigationSystem should fall back to IDLE when no command is active."
	)


func test_player_controller_accessors_report_free_flight_and_navigation_command() -> void:
	var controller = autofree(PlayerControllerShipScript.new())
	controller._current_input_state = autofree(StateFreeFlightScript.new())

	var agent_body = RigidBody.new()
	add_child_autofree(agent_body)
	var navigation_system = NavigationSystemScript.new()
	navigation_system.name = "NavigationSystem"
	navigation_system._current_command = {"type": navigation_system.CommandType.FLEE}
	agent_body.add_child(navigation_system)
	controller.agent_body = agent_body

	assert_true(controller.is_free_flight_active(), "PlayerControllerShip should expose free-flight state through the new accessor.")
	assert_eq(
		controller.get_active_navigation_command_type(),
		navigation_system.CommandType.FLEE,
		"PlayerControllerShip should surface the live NavigationSystem command type through the new accessor."
	)

	controller._current_input_state = null
	assert_false(controller.is_free_flight_active(), "Free-flight accessor should turn off once the free-flight state is no longer active.")


func test_main_hud_overlay_classification_and_filtering_track_requested_categories() -> void:
	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera

	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")

	var route_target = RouteTargetScript.new().configure(
		"sector_elace",
		"sector_cob",
		"Cob System",
		Vector3(0, 0, -100)
	)
	var stellar = StaticBody.new()
	stellar.name = "Planet Elace A"
	add_child_autofree(stellar)
	var structure = StaticBody.new()
	structure.name = "Relay Station"
	structure.add_to_group("dockable_station")
	add_child_autofree(structure)

	assert_eq(hud._get_projected_target_overlay_kind(route_target), hud.OVERLAY_KIND_JUMP, "Jump routes should classify into the Jump overlay bucket.")
	assert_eq(hud._get_projected_target_overlay_kind(stellar), hud.OVERLAY_KIND_STELLAR, "Named celestial bodies should classify into the Stellar overlay bucket.")
	assert_eq(hud._get_projected_target_overlay_kind(structure), hud.OVERLAY_KIND_STRUCTURES, "Stations and other non-celestial world targets should stay in the Structures overlay bucket.")
	var rock = StaticBody.new()
	rock.name = "Rock12"
	rock.add_to_group("asteroid")
	add_child_autofree(rock)
	assert_eq(hud._get_projected_target_overlay_kind(rock), hud.OVERLAY_KIND_STELLAR, "Asteroids are celestial: they toggle with planets, not with ships and stations.")
	var wreck = RigidBody.new()
	wreck.set_script(load("res://src/core/agents/agent.gd"))
	add_child_autofree(wreck)
	assert_eq(hud._get_projected_target_overlay_kind(wreck), hud.OVERLAY_KIND_STRUCTURES, "A live ship toggles with structures")
	wreck.is_wreck = true
	assert_eq(hud._get_projected_target_overlay_kind(wreck), hud.OVERLAY_KIND_STELLAR, "but its wreck with the celestial bodies.")
	var ship = AgentScript.new()
	add_child_autofree(ship)
	assert_eq(hud._get_projected_target_overlay_kind(ship), hud.OVERLAY_KIND_STRUCTURES)

	hud._on_ButtonOverlayStructures_pressed()
	assert_false(hud._is_projected_target_overlay_enabled(hud.OVERLAY_KIND_STRUCTURES), "Structures overlay toggle should disable the Structures bucket when switched off.")
	assert_true(hud._is_projected_target_overlay_enabled(hud.OVERLAY_KIND_STELLAR), "Disabling Structures must not disable Stellar overlays.")
	hud._on_ButtonOverlayStructures_pressed()
	assert_true(hud._is_projected_target_overlay_enabled(hud.OVERLAY_KIND_STRUCTURES), "Structures overlay toggle should re-enable the Structures bucket on the next press.")


func test_main_hud_refreshes_persistent_button_states_from_live_owners() -> void:
	var camera = _create_toggle_state_camera()
	GlobalRefs.main_camera = camera

	var player_body = RigidBody.new()
	player_body.name = "Player"
	add_child_autofree(player_body)
	var controller = _create_toggle_state_controller()
	controller.name = Constants.PLAYER_INPUT_HANDLER_NAME
	player_body.add_child(controller)
	GlobalRefs.player_agent_body = player_body

	var tracked_target = Spatial.new()
	add_child_autofree(tracked_target)

	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")

	assert_eq(hud.button_overlay_structures.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Overlay toggles should start in the ON visual state.")
	assert_eq(hud.button_overlay_stellar.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Overlay toggles should start in the ON visual state.")
	assert_eq(hud.button_overlay_jump.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Overlay toggles should start in the ON visual state.")

	controller.free_flight_active = true
	controller.nav_command_type = MainHUDScript.NAV_COMMAND_IDLE
	hud._refresh_toggle_button_states()
	assert_eq(hud.button_manual_flight.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Manual Flight should highlight while free flight is active.")
	assert_eq(hud.button_orbit.modulate, MainHUDScript.BUTTON_INACTIVE_MODULATE, "Orbit should remain inactive while free flight owns piloting.")

	controller.free_flight_active = false
	controller.nav_command_type = MainHUDScript.NAV_COMMAND_ORBIT
	hud._refresh_toggle_button_states()
	assert_eq(hud.button_manual_flight.modulate, MainHUDScript.BUTTON_INACTIVE_MODULATE, "Manual Flight should clear once free flight is inactive.")
	assert_eq(hud.button_orbit.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Orbit should highlight while orbit command is active.")

	controller.nav_command_type = MainHUDScript.NAV_COMMAND_APPROACH
	hud._refresh_toggle_button_states()
	assert_eq(hud.button_approach.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Approach should highlight while the approach command is active.")
	assert_eq(hud.button_orbit.modulate, MainHUDScript.BUTTON_INACTIVE_MODULATE, "Only the active persistent command should stay highlighted.")

	controller.nav_command_type = MainHUDScript.NAV_COMMAND_FLEE
	hud._refresh_toggle_button_states()
	assert_eq(hud.button_flee.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Flee should highlight while the flee command is active.")
	assert_eq(hud.button_approach.modulate, MainHUDScript.BUTTON_INACTIVE_MODULATE, "Approach should clear after the command changes.")

	camera.camera_mode = MainHUDScript.CAMERA_MODE_TARGET_TRACKING
	camera.look_target = tracked_target
	hud._refresh_toggle_button_states()
	assert_eq(hud.button_camera.modulate, MainHUDScript.BUTTON_ACTIVE_MODULATE, "Camera button should highlight while target-follow mode is active.")

	hud._on_ButtonOverlayJump_pressed()
	assert_eq(hud.button_overlay_jump.modulate, Constants.UI_SWITCH_OFF_MODULATE, "Overlay buttons should use the OFF visual state (grey) after their toggle is disabled.")


func test_main_hud_projected_target_distance_fade_alpha_matches_center_and_edge_targets() -> void:
	var hud = autofree(MainHUDScript.new())

	assert_almost_eq(
		hud._compute_projected_target_distance_fade_alpha(0.0),
		1.0,
		0.0001,
		"Projected targets should stay fully opaque at screen center."
	)
	assert_almost_eq(
		hud._compute_projected_target_distance_fade_alpha(1.0),
		0.1,
		0.0001,
		"Projected targets should retain roughly 10% opacity at the screen edge."
	)
	assert_true(
		hud._compute_projected_target_distance_fade_alpha(0.5) < 1.0 and hud._compute_projected_target_distance_fade_alpha(0.5) > 0.1,
		"Projected target fade should interpolate between center and edge opacity."
	)


func test_projected_target_bracket_scene_owns_centered_info_label_for_jump_routes() -> void:
	var bracket = _create_projected_target_bracket()
	var route_target = RouteTargetScript.new().configure(
		"sector_elace",
		"sector_cob",
		"Cob System",
		Vector3(1, 0, 0)
	)
	bracket.configure_target(route_target)
	yield(get_tree(), "idle_frame")
	assert_false(bracket.get_node("InfoPanel").visible, "Unselected brackets should show no label.")
	bracket.set_selected_state(true)

	var info_label = bracket.get_node_or_null("InfoPanel/InfoLabel")
	assert_not_null(info_label, "Projected target bracket scene should own the info label node.")
	assert_eq(
		info_label.get_script().resource_path,
		"res://src/core/ui/helpers/centered_growing_label.gd",
		"Projected target labels should reuse CenteredGrowingLabel."
	)
	assert_eq(info_label.text, "Cob System", "Route brackets should show jump context under the bracket.")
	assert_eq(info_label.get_color("font_color"), Constants.COLOR_UI_JUMP_ROUTE, "Route label should be colored as a jump route.")
	assert_true(bracket.get_node("InfoPanel").visible, "The selected bracket should reveal its info panel.")


func test_projected_target_bracket_applies_colors_by_jump_type() -> void:
	var bracket = _create_projected_target_bracket()
	var types = ["system", "deep_space"]
	var colors = [
		Constants.COLOR_UI_JUMP_SYSTEM,
		Constants.COLOR_UI_JUMP_DEEP_SPACE
	]
	
	for i in range(types.size()):
		var type = types[i]
		var expected_color = colors[i]
		var sector_id = "sector_test_" + type
		TemplateDatabase.locations[sector_id] = {
			"sector_type": type,
			"connections": [],
		}
		
		var route_target = RouteTargetScript.new().configure(
			"sector_elace",
			sector_id,
			"Test System " + type,
			Vector3(1, 0, 0)
		)
		bracket.configure_target(route_target)
		yield(get_tree(), "idle_frame")
		
		var info_label = bracket.get_node("InfoPanel/InfoLabel")
		var normal_bracket = bracket.get_node("BracketNormal")
		
		assert_eq(info_label.get_color("font_color"), expected_color, "Label font color should match the jump type: " + type)
		assert_eq(normal_bracket.modulate, expected_color, "Normal bracket modulate should match the jump type: " + type)


func test_projected_target_bracket_station_label_shows_just_its_name() -> void:
	var bracket = _create_projected_target_bracket()
	var station = StaticBody.new()
	station.set_script(DockableStationScript)
	station.station_name = "Elace Exchange"
	add_child_autofree(station)
	bracket.configure_target(station, station.station_name)
	bracket.set_selected_state(true)
	yield(get_tree(), "idle_frame")

	var info_label = bracket.get_node("InfoPanel/InfoLabel")
	assert_eq(info_label.text, "Elace Exchange", "Essentials only: the name (and the distance)")


class HostileShipStub extends Spatial:
	var is_wreck: bool = false
	var sees: bool = true
	var hostile: bool = true
	func get_faction_color() -> Color:
		return Color.white
	func is_enemy_of(_other) -> bool:
		return hostile
	func detects(_other) -> bool:
		return sees


func test_projected_target_bracket_ships_are_bright_when_they_see_the_player_dim_when_not() -> void:
	var bracket = _create_projected_target_bracket()
	var normal_bracket = bracket.get_node("BracketNormal")
	var saved_player = GlobalRefs.player_agent_body
	var player = Spatial.new()
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var hostile = HostileShipStub.new()
	add_child_autofree(hostile)
	hostile.sees = false
	bracket.configure_target(hostile, "Hostile")
	var red: Color = Constants.COLOR_UI_TARGET_HOSTILE
	var dim: float = Constants.UI_UNAWARE_DIM
	assert_eq(normal_bracket.modulate, Color(red.r * dim, red.g * dim, red.b * dim, red.a * Constants.UI_UNAWARE_ALPHA), "Hostile, has not seen the player: dim red")
	hostile.sees = true
	bracket.refresh_style()
	assert_eq(normal_bracket.modulate, red, "Sees the player: bright red")
	var marker = normal_bracket.get_node("Marker")
	assert_true(marker.hostile, "A hostile's mark is bigger")
	assert_eq(marker.kind, "ship")
	hostile.hostile = false
	hostile.sees = false
	bracket.refresh_style()
	var blue: Color = Constants.COLOR_UI_TARGET_SIDE_NEUTRAL
	assert_eq(normal_bracket.modulate, Color(blue.r * dim, blue.g * dim, blue.b * dim, blue.a * Constants.UI_UNAWARE_ALPHA), "A neutral is blue, not its faction's colour; dimmed too")
	assert_false(marker.hostile)
	assert_eq(bracket.get_node("InfoPanel/InfoLabel").get_color("font_color"), blue, "but not its label")
	GlobalRefs.player_agent_body = saved_player


func test_projected_target_bracket_marks_by_kind_and_celestials_fainter() -> void:
	var bracket = _create_projected_target_bracket()
	var normal_bracket = bracket.get_node("BracketNormal")
	var rock = Spatial.new()
	rock.add_to_group("asteroid")
	add_child_autofree(rock)
	bracket.configure_target(rock, "Rock")
	assert_eq(normal_bracket.get_node("Marker").kind, "rock")
	assert_almost_eq(normal_bracket.modulate.a, Constants.COLOR_UI_ROCK.a * Constants.UI_CELESTIAL_ALPHA, 0.001, "Celestials fainter")
	var station = StaticBody.new()
	station.set_script(DockableStationScript)
	add_child_autofree(station)
	bracket.configure_target(station, "Station")
	assert_eq(normal_bracket.get_node("Marker").kind, "station")
	assert_eq(normal_bracket.modulate, Constants.COLOR_UI_TARGET_SIDE_NEUTRAL, "A neutral station is blue, at full strength")


func test_projected_target_bracket_distance_formatter_matches_requested_magnitudes() -> void:
	var bracket = _create_projected_target_bracket()

	assert_eq(bracket._format_distance_label(3.0), "3", "Single-digit distances should render without padding or suffix.")
	assert_eq(bracket._format_distance_label(14.0), "14", "Two-digit distances should render without padding or suffix.")
	assert_eq(bracket._format_distance_label(211.0), "211", "Three-digit distances should render without padding or suffix.")
	assert_eq(bracket._format_distance_label(1899.0), "1899", "Four-digit short distances should remain in local units.")
	assert_eq(bracket._format_distance_label(2340.0), "2.34k", "Lower kilounit distances should keep two decimals.")
	assert_eq(bracket._format_distance_label(34500.0), "34.5k", "Mid-range kilounit distances should keep one decimal.")
	assert_eq(bracket._format_distance_label(276000.0), "276k", "Large kilounit distances should render as whole kilounits.")
	assert_eq(bracket._format_distance_label(999000.0), "999k", "Upper in-range kilounit distances should cap at whole kilounits.")
	assert_eq(bracket._format_distance_label(1000000.0), "FAR", "Distances beyond the readable range should render as FAR.")


func test_projected_target_bracket_selected_jump_route_shows_far_distance_label() -> void:
	var bracket = _create_projected_target_bracket()
	var route_target = RouteTargetScript.new().configure(
		"sector_elace",
		"sector_cob",
		"Cob System",
		Vector3(1, 0, 0)
	)

	bracket.configure_target(route_target)
	bracket.set_selected_state(true)
	yield(get_tree(), "idle_frame")

	var distance_panel = bracket.get_node("DistancePanel")
	var distance_label = bracket.get_node("DistancePanel/DistanceLabel")
	assert_true(distance_panel.is_visible_in_tree(), "Selected jump routes should not suppress the distance panel visibility.")
	assert_eq(distance_label.text, "FAR", "Selected jump routes should render FAR in the distance label.")


func test_projected_target_bracket_selected_local_target_updates_distance_label_live() -> void:
	var bracket = _create_projected_target_bracket()
	var player = RigidBody.new()
	player.name = "Player"
	player.translation = Vector3.ZERO
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player

	var station = StaticBody.new()
	station.set_script(DockableStationScript)
	station.station_name = "Elace Exchange"
	station.translation = Vector3(3000, 0, 0)
	add_child_autofree(station)

	bracket.configure_target(station, station.station_name)
	bracket.set_selected_state(true)
	yield(get_tree(), "idle_frame")

	var distance_label = bracket.get_node("DistancePanel/DistanceLabel")
	assert_eq(distance_label.text, "3k", "Selected local targets should use the compact distance format without leading zeros.")

	station.translation = Vector3(4000, 0, 0)
	yield(get_tree(), "idle_frame")

	assert_eq(distance_label.text, "4k", "Selected target distance should update while the target moves in the local scene.")


func test_projected_target_bracket_selected_jump_point_shows_far_distance_label() -> void:
	var bracket = _create_projected_target_bracket()
	var player = RigidBody.new()
	player.name = "Player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player

	var jump_point = StaticBody.new()
	jump_point.name = "JumpPoint"
	jump_point.translation = Vector3(3000, 0, 0)
	jump_point.add_to_group("jump_point")
	add_child_autofree(jump_point)

	bracket.configure_target(jump_point, "Jump")
	bracket.set_selected_state(true)
	yield(get_tree(), "idle_frame")

	var distance_label = bracket.get_node("DistancePanel/DistanceLabel")
	assert_eq(distance_label.text, "FAR", "Jump points should render FAR in the selected-target distance label.")


func test_projected_target_bracket_selected_texture_visibility_tracks_state() -> void:
	var bracket = _create_projected_target_bracket()
	yield(get_tree(), "idle_frame")

	var normal_bracket = bracket.get_node("BracketNormal")
	var selected_bracket = bracket.get_node("BracketSelected")
	assert_eq(normal_bracket.stretch_mode, TextureRect.STRETCH_KEEP_CENTERED, "Normal bracket should use the raw texture without scaling.")
	assert_eq(selected_bracket.stretch_mode, TextureRect.STRETCH_KEEP_CENTERED, "Selected bracket should use the raw texture without scaling.")
	assert_true(normal_bracket.visible, "Normal bracket texture should be visible by default.")
	assert_false(selected_bracket.visible, "Selected bracket texture should start hidden.")

	bracket.set_selected_state(true)

	assert_false(normal_bracket.visible, "Normal bracket texture should hide once selected.")
	assert_true(selected_bracket.visible, "Selected bracket texture should appear once selected.")


func test_projected_target_bracket_label_has_no_background_frame() -> void:
	var bracket = _create_projected_target_bracket()
	yield(get_tree(), "idle_frame")

	assert_false(bracket.get_node("InfoPanel") is PanelContainer, "Bracket label should render as text only without a panel frame.")


func test_main_hud_scene_no_longer_instantiates_removed_target_prompt_panels() -> void:
	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera

	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")

	assert_null(
		hud.get_node_or_null("ScreenControls/TopCenterZone (to be removed)"),
		"MainHUD should not keep the old top-center prompt container in the active scene."
	)
	assert_null(
		hud.get_node_or_null("ScreenControls/TopRightZone/RadarDisplay (to be removed)"),
		"MainHUD should not keep the removed radar panel in the active scene."
	)

func _create_projected_target_bracket() -> Button:
	var bracket = ProjectedTargetBracketScene.instance()
	bracket.rect_position = Vector2(20, 20)
	bracket.rect_size = Vector2(150, 150)
	add_child_autofree(bracket)
	return bracket


func _make_location_template(template_id: String, location_name: String, global_position: Vector3):
	var template = LocationTemplateScript.new()
	template.template_id = template_id
	template.location_name = location_name
	template.global_position = global_position
	return template


func _create_toggle_state_camera() -> Camera:
	var script = GDScript.new()
	script.source_code = "extends Camera\nvar camera_mode = 0\nvar look_target = null\nfunc get_camera_mode() -> int:\n\treturn camera_mode\nfunc get_look_at_target():\n\treturn look_target\n"
	script.reload()
	var camera = Camera.new()
	camera.set_script(script)
	add_child_autofree(camera)
	return camera


func _create_toggle_state_controller() -> Node:
	var script = GDScript.new()
	script.source_code = "extends Node\nvar free_flight_active = false\nvar nav_command_type = 0\nfunc is_free_flight_active() -> bool:\n\treturn free_flight_active\nfunc get_active_navigation_command_type() -> int:\n\treturn nav_command_type\n"
	script.reload()
	var controller = Node.new()
	controller.set_script(script)
	return controller


func test_main_hud_dock_button_label_toggles_between_dock_and_travel() -> void:
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")

	var label_dock = hud.get_node("ScreenControls/BottomCenterZone/ButtonDock/LabelButtonDock")
	assert_eq(label_dock.text, "DOCK", "Dock button label should be DOCK by default.")

	# Select a non-jump target (e.g. station)
	var station = StaticBody.new()
	station.set_script(DockableStationScript)
	station.station_name = "Elace Exchange"
	add_child_autofree(station)
	hud._on_Player_Target_Selected(station)
	yield(get_tree(), "idle_frame")
	assert_eq(label_dock.text, "DOCK", "Dock button label should remain DOCK when a station target is selected.")

	# Select a route target (jump target)
	var route_target = RouteTargetScript.new().configure(
		"sector_elace",
		"sector_cob",
		"Cob System",
		Vector3(1, 0, 0)
	)
	hud._on_Player_Target_Selected(route_target)
	yield(get_tree(), "idle_frame")
	assert_eq(label_dock.text, "TRAVEL", "Dock button label should change to TRAVEL when a jump route is selected.")

	# Deselect target
	hud._on_Player_Target_Deselected()
	yield(get_tree(), "idle_frame")
	assert_eq(label_dock.text, "DOCK", "Dock button label should return to DOCK on target deselect.")


func test_selected_bracket_is_red_on_live_hostile_and_yellow_once_wrecked():
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var hostile = AgentScript.new()
	add_child_autofree(hostile)
	hostile.faction = "raiders"  # Hostile standing with the player from the start
	bracket.configure_target(hostile, "Hostile")
	assert_eq(bracket.get_node("BracketNormal").modulate, Constants.COLOR_UI_TARGET_HOSTILE, "Hostile to you: red even unselected.")
	bracket.set_selected_state(true)
	var selected: Control = bracket.get_node("BracketSelected")
	assert_eq(selected.modulate, Constants.COLOR_UI_TARGET_HOSTILE)
	hostile.become_wreck()
	bracket._process(0.016)
	assert_eq(selected.modulate, Constants.COLOR_UI_TARGET_SELECTED)



func test_detected_ship_in_view_gets_a_visible_bracket_undetected_one_does_not():
	var zone = Spatial.new()
	add_child_autofree(zone)
	GlobalRefs.current_zone = zone
	var player = AgentScript.new()
	player.agent_type = "player"
	zone.add_child(player)
	GlobalRefs.player_agent_body = player
	var near = AgentScript.new()
	zone.add_child(near)
	near.global_transform.origin = Vector3(0, 0, -300)
	var far = AgentScript.new()
	zone.add_child(far)
	far.global_transform.origin = Vector3(0, 0, -9000)
	var camera = Camera.new()
	add_child_autofree(camera)
	camera.global_transform.origin = Vector3(0, 0, 50)
	camera.current = true
	GlobalRefs.main_camera = camera
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	hud._main_camera = camera
	hud._rebuild_world_target_overlay()
	hud._update_world_target_overlay()
	assert_false(hud._world_target_buttons[near.get_instance_id()].visible, "Placed first, it waits a moment (no flash in the corner)")
	OS.delay_msec(int(Constants.HUD_BRACKET_APPEAR_DELAY * 1000.0) + 50)  # Real time: the wait is by the clock
	hud._update_world_target_overlay()
	assert_true(hud._world_target_buttons[near.get_instance_id()].visible, "Detected and in view: bracket shown.")
	assert_false(hud._world_target_buttons[far.get_instance_id()].visible, "Beyond its signature: no bracket.")


func test_unselected_ship_brackets_take_their_side_colour():
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	var ship = AgentScript.new()
	add_child_autofree(ship)
	ship.faction = "verdant"
	ship.hull = 10.0
	bracket.configure_target(ship, "Verdant Fighter")
	assert_eq(bracket.get_node("BracketNormal").modulate, Constants.COLOR_UI_TARGET_SIDE_NEUTRAL, "Neutral to you: white-grey, not its faction colour.")
	ship.apply_damage(1.0, player)
	bracket.refresh_style()
	assert_eq(bracket.get_node("BracketNormal").modulate, Constants.COLOR_UI_TARGET_HOSTILE, "Shot by you: hostile.")
	ship.become_wreck()
	bracket.refresh_style()
	assert_eq(bracket.get_node("BracketNormal").modulate, Constants.COLOR_UI_WRECK)


func test_freed_target_is_not_a_route_and_not_valid():
	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	var gone = AgentScript.new()
	add_child(gone)
	gone.free()
	assert_false(hud._target_projector.is_route_target(gone), "A despawned wreck is no longer null, but must not be touched.")
	assert_false(hud._target_projector.is_target_valid(gone))



func test_ship_lost_frames_the_wreck_without_a_popup_or_pausing():
	var player = RigidBody.new()
	player.set_script(AgentScript)
	player.agent_type = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var enemy = Spatial.new()
	add_child_autofree(enemy)
	var camera = load("res://scenes/prefabs/camera/orbit_camera.tscn").instance()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera
	camera.set_target_node(player)
	camera.set_camera_mode(1)  # Tracking an enemy when the ship is lost
	camera.set_look_at_target(enemy)
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)

	hud._on_agent_disabled(player)
	assert_false(get_tree().paused, "The game keeps running (WorldManager respawns the player at home)")
	assert_eq(camera.get_camera_mode(), 0, "and the camera orbits")
	assert_eq(camera._position_controller._target, player, "the wreck.")
	get_tree().paused = false



func _route_buttons(hud) -> Array:
	var found: Array = []
	for child in hud.projected_target_overlay.get_children():
		if child.name.begins_with("Route_"):
			found.append(child)
	return found


# 0.x is Elace only: with jumps off the HUD has no routes to other sectors and no jump toggle.
func test_with_jumps_off_the_hud_shows_no_routes_and_no_jump_toggle() -> void:
	var camera = Camera.new()
	add_child_autofree(camera)
	GlobalRefs.main_camera = camera
	TemplateDatabase.locations = {
		"sector_elace": _make_location_template("sector_elace", "Elace", Vector3.ZERO),
		"sector_cob": _make_location_template("sector_cob", "Cob", Vector3(0, 0, -100)),
	}
	TemplateDatabase.locations.sector_elace.connections = PoolStringArray(["sector_cob"])
	GameState.current_sector_id = "sector_elace"
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	hud._target_projector.rebuild_route_target_overlay()
	assert_eq(_route_buttons(hud).size(), 1, "With jumps on: a route to Cob")
	Constants.jumps_enabled = false
	hud._target_projector.rebuild_route_target_overlay()
	yield(get_tree(), "idle_frame")
	var routes: int = _route_buttons(hud).size()
	var hud_off = MainHUDScene.instance()
	add_child_autofree(hud_off)
	yield(get_tree(), "idle_frame")
	var toggle_visible: bool = hud_off.button_overlay_jump.visible
	Constants.jumps_enabled = true  # As the pre-run hook leaves it
	assert_eq(routes, 0, "Jumps off: no routes")
	assert_false(toggle_visible, "and no jump overlay toggle")


func test_hostile_marks_fill_once_they_see_you_and_show_their_distance_unselected():
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	var hostile = AgentScript.new()
	add_child_autofree(hostile)
	hostile.faction = "raiders"
	hostile.global_transform.origin = Vector3(0, 0, -1500)
	bracket.configure_target(hostile, "Raider")
	var marker = bracket.get_node("BracketNormal/Marker")
	var label: Label = bracket.get_node("DistancePanel/DistanceLabel")
	assert_eq(marker.filled, hostile.detects(player), "Filled exactly when it sees you")
	assert_eq(label.text, "1500", "Unselected, a hostile still shows its distance")
	assert_eq(label.get_color("font_color"), Constants.COLOR_UI_TARGET_HOSTILE, "At full strength, aware or not")
	bracket.set_selected_state(true)
	assert_eq(label.theme_type_variation, "LargeLabel", "Selected: the large look")
	bracket.set_selected_state(false)
	assert_eq(label.theme_type_variation, "")
	hostile.become_wreck()
	bracket.refresh_style()
	bracket._process(0.016)
	assert_eq(label.text, "", "A wreck's distance shows only when selected")


func test_a_ship_turning_hostile_gets_its_pips_and_distance():
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	var ship = AgentScript.new()
	add_child_autofree(ship)
	ship.faction = "freeport"
	ship.pilot_level = 2
	ship.global_transform.origin = Vector3(0, 0, -1500)
	bracket.configure_target(ship, "Trader")
	var marker = bracket.get_node("BracketNormal/Marker")
	var label: Label = bracket.get_node("DistancePanel/DistanceLabel")
	assert_eq(marker.level, -1, "Friendly: no pips")
	assert_eq(label.text, "", "and no distance")
	ship._hold_grudge(player)  # The player shot it
	bracket.refresh_style()
	bracket._process(0.016)
	assert_true(marker.hostile, "Hostile now")
	assert_eq(marker.level, 2, "Its pips")
	assert_eq(label.text, "1500", "and its distance")


func test_the_selected_bracket_takes_a_ships_side_colour_and_objects_stay_yellow():
	var TargetKinds = load("res://src/core/ui/main_hud/target_kinds.gd")
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var ship = AgentScript.new()
	add_child_autofree(ship)
	ship.faction = "freeport"  # Allied at the start
	ship.global_transform.origin = Vector3(0, 0, -500)
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	bracket.configure_target(ship, "Trader")
	bracket.set_selected_state(true)
	var selected = bracket.get_node("BracketSelected")
	assert_eq(selected.modulate, bracket._awareness_shade(TargetKinds.side_color("allied")), "An allied ship: green")
	assert_eq(bracket.get_node("DistancePanel/DistanceLabel").get_color("font_color"), TargetKinds.side_color("allied"), "its distance too, undimmed")
	ship._hold_grudge(player)
	bracket._process(0.016)
	assert_eq(selected.modulate, bracket._awareness_shade(TargetKinds.side_color("hostile")), "Turned hostile: red")
	var rock = Spatial.new()
	add_child_autofree(rock)
	var other = ProjectedTargetBracketScene.instance()
	add_child_autofree(other)
	other.configure_target(rock, "Rock")
	other.set_selected_state(true)
	assert_eq(other.get_node("BracketSelected").modulate, TargetKinds.graded(Constants.COLOR_UI_TARGET_SELECTED), "An object: yellow")


func test_only_the_nearest_hostiles_show_their_distance():
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var hud = {"_world_target_buttons": {}}
	var projector = HUDTargetProjectorClass.new(FakeHud.new(hud))
	var labels: Array = []
	for index in range(Constants.HUD_MARK_DISTANCES + 2):
		var hostile = AgentScript.new()
		add_child_autofree(hostile)
		hostile.faction = "raiders"
		hostile.global_transform.origin = Vector3(0, 0, -100.0 * (index + 1))  # All within sensor range
		var bracket = ProjectedTargetBracketScene.instance()
		add_child_autofree(bracket)
		bracket.configure_target(hostile, "Raider")
		bracket.world_shown = index > 0  # The nearest is hidden (its overlay off): not ranked
		hud._world_target_buttons[index] = bracket
		labels.append(bracket.get_node("DistancePanel/DistanceLabel"))
	projector._limit_mark_distances()
	for index in range(1, labels.size()):
		assert_true(player.detects(hud._world_target_buttons[index].target_ref), "Raider %d seen" % index)
		assert_eq(labels[index].text != "", index <= Constants.HUD_MARK_DISTANCES, "Raider %d" % index)


func test_xenohive_is_purple_whatever_its_side():
	var player = AgentScript.new()
	player.faction = "player"
	add_child_autofree(player)
	GlobalRefs.player_agent_body = player
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	var drone = AgentScript.new()
	add_child_autofree(drone)
	drone.faction = "xenohive"
	bracket.configure_target(drone, "Drone")
	assert_eq(bracket.get_node("BracketNormal/Marker").kind, "ship")
	var shade: Color = bracket.get_node("BracketNormal").modulate
	assert_true(shade.b > shade.r and shade.r > shade.g, "Purple (dimmed or not)")


class FakeHud extends Control:
	var _data: Dictionary
	func _init(data: Dictionary) -> void:
		_data = data
	func _get(property):
		return _data.get(property)


# Ships coming, going and wrecked change only their own brackets: the others stay as they are (a
# rebuild of them all made every bracket blink), and a zone's sweep keeps the ones still wanted.
func test_ships_coming_and_going_leave_the_other_brackets_alone():
	var zone = Spatial.new()
	add_child_autofree(zone)
	GlobalRefs.current_zone = zone
	var player = AgentScript.new()
	player.agent_type = "player"
	zone.add_child(player)
	GlobalRefs.player_agent_body = player
	var near = AgentScript.new()
	zone.add_child(near)
	near.global_transform.origin = Vector3(0, 0, -300)
	var camera = Camera.new()
	add_child_autofree(camera)
	camera.global_transform.origin = Vector3(0, 0, 50)
	camera.current = true
	GlobalRefs.main_camera = camera
	var hud = MainHUDScene.instance()
	add_child_autofree(hud)
	yield(get_tree(), "idle_frame")
	hud._main_camera = camera
	hud._rebuild_world_target_overlay()
	hud._update_world_target_overlay()
	OS.delay_msec(int(Constants.HUD_BRACKET_APPEAR_DELAY * 1000.0) + 50)
	hud._update_world_target_overlay()
	var bracket = hud._world_target_buttons[near.get_instance_id()]
	assert_true(bracket.visible)
	var other = AgentScript.new()
	zone.add_child(other)
	other.global_transform.origin = Vector3(0, 0, -400)
	EventBus.emit_signal("agent_spawned", other, {})
	assert_true(hud._world_target_buttons.has(other.get_instance_id()), "A new ship gets its bracket")
	assert_eq(hud._world_target_buttons[near.get_instance_id()], bracket, "the others are the same brackets")
	assert_true(bracket.visible, "still shown")
	EventBus.emit_signal("agent_despawning", other)
	assert_false(hud._world_target_buttons.has(other.get_instance_id()), "A ship gone takes its bracket")
	assert_true(bracket.visible, "and leaves the others")
	near.is_wreck = true
	EventBus.emit_signal("agent_disabled", near)
	assert_eq(hud._world_target_buttons[near.get_instance_id()], bracket, "Wrecked: the same bracket, relabelled")
	assert_string_starts_with(bracket._target_label, "Wreck of")
	hud._rebuild_world_target_overlay()
	assert_eq(hud._world_target_buttons[near.get_instance_id()], bracket, "A zone's sweep keeps the brackets still wanted")
	assert_true(bracket.visible, "shown as they were")
	other.free()


func test_player_visible_beacons_are_projectable_despite_zero_collision_layer() -> void:
	var BeaconScript = load("res://src/scenes/game_world/sector_layout/beacon.gd")
	var projector = load("res://src/core/ui/main_hud/hud_target_projector.gd").new(null)

	var visible_beacon = BeaconScript.new()
	visible_beacon.player_visible = true
	add_child_autofree(visible_beacon)
	assert_eq(visible_beacon.collision_layer, 0, "Beacons have collision_layer 0")
	assert_true(projector.is_world_projectable_target(visible_beacon), "player_visible beacons are projectable on HUD and map")

	var hidden_beacon = BeaconScript.new()
	hidden_beacon.player_visible = false
	add_child_autofree(hidden_beacon)
	assert_false(projector.is_world_projectable_target(hidden_beacon), "NPC-only beacons are not projectable")


func test_discovery_beacon_has_distinct_color_and_ping_animates_bracket():
	var BeaconScript = load("res://src/scenes/game_world/sector_layout/beacon.gd")
	var TargetKinds = load("res://src/core/ui/main_hud/target_kinds.gd")
	var discovery = BeaconScript.new()
	discovery.kind = "discovery"
	add_child_autofree(discovery)
	assert_eq(TargetKinds.color_of(discovery, null), TargetKinds.graded(Constants.COLOR_UI_DISCOVERY), "Discovery beacons use distinct cyan color")

	var ship = AgentScript.new()
	add_child_autofree(ship)
	var bracket = ProjectedTargetBracketScene.instance()
	add_child_autofree(bracket)
	bracket.configure_target(ship, "Pinger")
	bracket.visible = true
	EventBus.emit_signal("scanner_pinged", ship)
	bracket._process(bracket.PING_PULSE_DURATION * 0.5)
	assert_gt(bracket._normal_bracket.rect_scale.x, 1.2, "Bracket grows on scanner ping")
	bracket._process(bracket.PING_PULSE_DURATION)
	assert_almost_eq(bracket._normal_bracket.rect_scale.x, 1.0, 0.001, "Bracket returns to nominal scale")


func test_format_ship_variant_inserts_before_class_parens():
	var MainHUDScript = load("res://src/core/ui/main_hud/main_hud.gd")
	assert_eq(MainHUDScript.format_ship_variant("Tiger (Frigate)", "raider"), "Tiger-raider (Frigate)")
	assert_eq(MainHUDScript.format_ship_variant("Tiger (Frigate)", ""), "Tiger (Frigate)")
	assert_eq(MainHUDScript.format_ship_variant("Vulture", "scout"), "Vulture-scout")
