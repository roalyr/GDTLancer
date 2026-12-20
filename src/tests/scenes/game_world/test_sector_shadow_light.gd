extends GutTest

const SectorShadowLight = preload("res://src/scenes/game_world/sector_shadow_light.gd")


func after_each() -> void:
	GlobalRefs.current_zone = null
	GlobalRefs.player_agent_body = null
	GlobalRefs.main_camera = null
	Settings.reset_to_defaults()


func test_apply_settings_range_and_quality() -> void:
	var light := SectorShadowLight.new()
	add_child_autofree(light)

	light.apply_settings("off", "medium")
	assert_false(light.shadow_enabled)
	assert_false(light.visible)
	assert_false(light.directional_shadow_blend_splits)

	light.apply_settings("low", "low")
	assert_true(light.shadow_enabled)
	assert_true(light.visible)
	assert_almost_eq(light.directional_shadow_max_distance, 150.0, 0.001)
	assert_eq(light.directional_shadow_mode, DirectionalLight.SHADOW_ORTHOGONAL)
	assert_false(light.directional_shadow_blend_splits)

	light.apply_settings("medium", "medium")
	assert_true(light.shadow_enabled)
	assert_almost_eq(light.directional_shadow_max_distance, 250.0, 0.001)
	assert_eq(light.directional_shadow_mode, DirectionalLight.SHADOW_PARALLEL_2_SPLITS)
	assert_false(light.directional_shadow_blend_splits)

	light.apply_settings("high", "high")
	assert_true(light.shadow_enabled)
	assert_almost_eq(light.directional_shadow_max_distance, 350.0, 0.001)
	assert_eq(light.directional_shadow_mode, DirectionalLight.SHADOW_PARALLEL_4_SPLITS)
	assert_false(light.directional_shadow_blend_splits)
	assert_true(light.shadow_reverse_cull_face)
	assert_almost_eq(light.directional_shadow_bias_split_scale, 0.25, 0.001)
	assert_almost_eq(light.directional_shadow_split_1, float(Constants.SHADOW_QUALITY_PRESETS["high"].split_1), 0.001)
	assert_almost_eq(light.directional_shadow_split_2, float(Constants.SHADOW_QUALITY_PRESETS["high"].split_2), 0.001)
	assert_almost_eq(light.directional_shadow_split_3, float(Constants.SHADOW_QUALITY_PRESETS["high"].split_3), 0.001)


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
	light.apply_settings("low", "low")
	light._process(0.1)

	assert_eq(star_mesh.cast_shadow, GeometryInstance.SHADOW_CASTING_SETTING_OFF)
	assert_eq(sphere_mesh.cast_shadow, GeometryInstance.SHADOW_CASTING_SETTING_OFF)
	assert_eq(planet.cast_shadow, GeometryInstance.SHADOW_CASTING_SETTING_ON)
	assert_almost_eq(star_light.light_energy, 0.0, 0.001)
	assert_almost_eq(light.light_energy, 1.5, 0.01)

	light.apply_settings("off", "low")
	assert_almost_eq(star_light.light_energy, 1.5, 0.001)


func test_direction_hysteresis_locks_light_transform() -> void:
	var zone := Spatial.new()
	add_child_autofree(zone)

	var star_light := OmniLight.new()
	star_light.omni_range = 300000.0
	star_light.light_energy = 1.5
	zone.add_child(star_light)

	var focus := Spatial.new()
	zone.add_child(focus)
	focus.global_transform.origin = Vector3(10000.0, 0.0, 0.0)

	GlobalRefs.current_zone = zone
	GlobalRefs.player_agent_body = focus

	var light := SectorShadowLight.new()
	add_child_autofree(light)
	light.apply_settings("medium", "medium")
	light._process(0.1)

	var initial_xform: Transform = light.global_transform
	assert_eq(initial_xform.origin, Vector3.ZERO)
	assert_almost_eq((-initial_xform.basis.z).dot(Vector3(1.0, 0.0, 0.0)), 1.0, 0.001)

	# Small drift (< 0.5 deg at 10 km -> < ~87 m): transform stays locked
	focus.global_transform.origin = Vector3(10000.0, 0.0, 40.0)
	light._process(0.1)
	assert_eq(light.global_transform, initial_xform)

	# Larger move (> 0.5 deg at 10 km -> ~500 m): transform updates to new star direction
	focus.global_transform.origin = Vector3(10000.0, 0.0, 500.0)
	light._process(0.1)
	var expected_dir: Vector3 = Vector3(10000.0, 0.0, 500.0).normalized()
	assert_ne(light.global_transform, initial_xform)
	assert_almost_eq((-light.global_transform.basis.z).dot(expected_dir), 1.0, 0.001)
