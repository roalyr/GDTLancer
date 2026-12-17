# Tests for SectorLoader: sector loading and procedural fallback.

extends GutTest

const LocationTemplateScript = preload("res://schema/location_template.gd")

## Unit tests for SectorLoader: sector loading, JumpPoint injection, nebula offset.

var sector_loader: Reference = null
var _saved_locations: Dictionary = {}


func before_each():
	_saved_locations = TemplateDatabase.locations
	TemplateDatabase.locations = {}
	GameState.reset_state()
	_seed_template_database()
	var Script = load("res://src/core/systems/sector_loader.gd")
	sector_loader = Script.new()


func after_each():
	GameState.reset_state()
	TemplateDatabase.locations = _saved_locations
	sector_loader = null


# =============================================================================
# === TESTS ===================================================================
# =============================================================================

func test_load_sector_returns_spatial():
	var zone = sector_loader.load_sector("sector_elace")
	assert_not_null(zone, "load_sector should return a non-null value.")
	assert_is(zone, Spatial, "load_sector should return a Spatial node.")
	zone.free()


func test_zone_has_agent_container():
	var zone = sector_loader.load_sector("sector_elace")
	assert_not_null(zone)
	var agent_container = zone.find_node("AgentContainer", true, false)
	assert_not_null(agent_container, "Zone should have an AgentContainer node.")
	assert_is(agent_container, Spatial, "AgentContainer should be a Spatial.")
	zone.free()


func test_zone_has_starsphere():
	var zone = sector_loader.load_sector("sector_elace")
	assert_not_null(zone)
	var starsphere = zone.find_node("StarsphereSlot", true, false)
	assert_not_null(starsphere, "Zone should have a StarsphereSlot node.")
	zone.free()


func test_own_system_star_sprites_are_hidden():
	var zone = sector_loader.load_sector("sector_lywin")
	assert_not_null(zone)
	var stars = zone.find_node("SectorStars*", true, false)
	assert_not_null(stars, "The starsphere should hold the star sprites.")
	for sprite_name in ["Star Lywin Sprite", "Star Lywin B Sprite", "Star Lywin C Sprite", "Star Lywin D Sprite"]:
		assert_false(stars.get_node(sprite_name).visible, "Lywin's own stars are in the sector, not on the starsphere: " + sprite_name)
	assert_true(stars.get_node("Star Cob Sprite").visible, "Other systems' stars stay on the starsphere.")
	assert_true(stars.get_node("Star Elace Sprite").visible, "Other systems' stars stay on the starsphere.")
	zone.free()


func test_load_invalid_sector_returns_null():
	var zone = sector_loader.load_sector("nonexistent")
	assert_null(zone, "load_sector with invalid id should return null.")


func test_load_sector_with_invalid_scene_path_uses_procedural_fallback():
	var original_template = TemplateDatabase.locations["sector_elace"]
	var mutated_template = original_template.duplicate(true)
	mutated_template.sector_scene_path = "res://scenes/levels/sectors/missing_sector/missing_sector.tscn"
	TemplateDatabase.locations["sector_elace"] = mutated_template

	var zone = sector_loader.load_sector("sector_elace")
	assert_not_null(zone, "Missing handcrafted scene paths should fall back to a procedural zone.")
	assert_is(zone, Spatial, "Fallback sector should still return a Spatial node.")
	assert_not_null(
		zone.find_node("AgentContainer", true, false),
		"Procedural fallback should still include an AgentContainer."
	)
	zone.free()


func test_load_sector_without_scene_path_uses_procedural_fallback():
	_seed_procedural_sector()
	var zone = sector_loader.load_sector("procedural_1")
	assert_not_null(zone, "Sectors without a scene path should load through the generic procedural fallback.")
	assert_not_null(zone.find_node("AgentContainer", true, false), "Procedural fallback sectors should still contain an AgentContainer.")
	assert_not_null(zone.find_node("StarsphereSlot", true, false), "Procedural fallback sectors should still contain a StarsphereSlot.")
	zone.free()


# =============================================================================
# === HELPERS =================================================================
# =============================================================================

func _seed_template_database() -> void:
	var location_paths: Array = [
		"res://database/locations/sector_elace.tres",
		"res://database/locations/sector_cob.tres",
		"res://database/locations/sector_lywin.tres",
	]
	for path in location_paths:
		var res = load(path)
		if res != null:
			TemplateDatabase.locations[res.template_id] = res


func _seed_procedural_sector() -> void:
	var discovered_template = LocationTemplateScript.new()
	discovered_template.template_id = "procedural_1"
	discovered_template.location_name = "Amber Gate"
	discovered_template.global_position = Vector3(48000, 2000, 0)
	discovered_template.sector_scene_path = ""
	discovered_template.is_procedural = true
	discovered_template.procedural_type = "asteroid_field"
	TemplateDatabase.locations["procedural_1"] = discovered_template
