extends GutTest

const SectorShadowLight = preload("res://src/scenes/game_world/sector_shadow_light.gd")


func after_each() -> void:
	GlobalRefs.current_zone = null
	GlobalRefs.player_agent_body = null
	GlobalRefs.main_camera = null
	Settings.reset_to_defaults()


func test_apply_quality_levels() -> void:
	var light := SectorShadowLight.new()
	add_child_autofree(light)

	light.apply_quality("off")
	assert_false(light.shadow_enabled)
	assert_false(light.visible)

	light.apply_quality("low")
	assert_true(light.shadow_enabled)
	assert_true(light.visible)
	assert_eq(light.directional_shadow_mode, DirectionalLight.SHADOW_ORTHOGONAL)

	light.apply_quality("medium")
	assert_true(light.shadow_enabled)
	assert_eq(light.directional_shadow_mode, DirectionalLight.SHADOW_PARALLEL_2_SPLITS)

	light.apply_quality("high")
	assert_true(light.shadow_enabled)
	assert_eq(light.directional_shadow_mode, DirectionalLight.SHADOW_PARALLEL_4_SPLITS)
	assert_true(light.shadow_reverse_cull_face)
	assert_almost_eq(light.directional_shadow_bias_split_scale, 0.25, 0.001)
	assert_almost_eq(light.directional_shadow_split_1, float(Constants.SHADOW_PRESETS["high"].split_1), 0.001)
	assert_almost_eq(light.directional_shadow_split_2, float(Constants.SHADOW_PRESETS["high"].split_2), 0.001)
	assert_almost_eq(light.directional_shadow_split_3, float(Constants.SHADOW_PRESETS["high"].split_3), 0.001)


func test_disables_star_and_starsphere_shadows_and_hands_off_energy() -> void:
	var zone := Spatial.new()
	add_child_autofree(zone)

	var star_root := Spatial.new()
	star_root.name = "StarTest"
	zone.add_child(star_root)
	var star_mesh := MeshInstance.new()
	star_root.add_child(star_mesh)
	var star_light := OmniLight.new()
	star_light.omni_range = 300000.0
	star_light.light_energy = 1.5
	star_light.light_color = Color(1.0, 0.9, 0.7)
	star_root.add_child(star_light)

	var starsphere := Spatial.new()
	starsphere.name = "StarsphereSlot"
	zone.add_child(starsphere)
	var sphere_mesh := MeshInstance.new()
	starsphere.add_child(sphere_mesh)

	var planet := MeshInstance.new()
	planet.name = "Planet"
	zone.add_child(planet)

	GlobalRefs.current_zone = zone

	var light := SectorShadowLight.new()
	add_child_autofree(light)
	light.apply_quality("low")
	light._process(0.1)

	assert_eq(star_mesh.cast_shadow, GeometryInstance.SHADOW_CASTING_SETTING_OFF)
	assert_eq(sphere_mesh.cast_shadow, GeometryInstance.SHADOW_CASTING_SETTING_OFF)
	assert_eq(planet.cast_shadow, GeometryInstance.SHADOW_CASTING_SETTING_ON)
	assert_almost_eq(star_light.light_energy, 0.0, 0.001)
	assert_almost_eq(light.light_energy, 1.5, 0.01)

	light.apply_quality("off")
	assert_almost_eq(star_light.light_energy, 1.5, 0.001)
