# Tests for the orbit camera: FoV overrides, orbit orientation and particle toggling.

extends GutTest

const OrbitCameraScene = preload("res://scenes/prefabs/camera/orbit_camera.tscn")
const OrbitCameraScript = preload("res://src/scenes/camera/orbit_camera.gd")


func test_temporary_fov_override_takes_priority_over_zoom_controller_fov():
	var camera = OrbitCameraScript.new()
	add_child_autofree(camera)

	camera.apply_zoom_controller_fov(65.0)
	assert_eq(camera.fov, 65.0, "Without an override, zoom-controller FoV should drive the live camera FoV.")

	camera.set_temporary_fov_override(170.0)
	camera.apply_zoom_controller_fov(72.0)
	assert_eq(camera.fov, 170.0, "Temporary jump-transition overrides should take priority over zoom-controller FoV updates.")
	assert_eq(camera.get_zoom_controller_fov(), 72.0, "The base FoV should continue tracking zoom-controller updates while the override is active.")

	camera.clear_temporary_fov_override()
	assert_eq(camera.fov, 72.0, "Clearing the temporary override should restore the latest zoom-controller FoV.")


func test_set_orbit_forward_direction_updates_orbit_orientation():
	var camera = OrbitCameraScript.new()
	add_child_autofree(camera)

	camera.set_orbit_forward_direction(Vector3(1, 0, 0))

	assert_true(
		camera.get_orbit_forward_direction().is_equal_approx(Vector3(1, 0, 0)),
		"Orbit-camera jump preparation should be able to aim the camera along the destination route before input locking begins."
	)


func test_restore_orbit_from_transition_view_snaps_camera_to_transition_facing():
	var camera = OrbitCameraScript.new()
	add_child_autofree(camera)

	var player = Spatial.new()
	add_child_autofree(player)
	player.global_transform = Transform(Basis(), Vector3(120.0, 0.0, -40.0))

	camera.restore_orbit_from_transition_view(player, Vector3(1, 0, 0))

	assert_true(
		camera.get_orbit_forward_direction().is_equal_approx(Vector3(1, 0, 0)),
		"Transition restore should keep the gameplay orbit camera aligned to the jump rig's final forward direction."
	)
	assert_true(
		(player.global_transform.origin - camera.global_transform.origin).normalized().is_equal_approx(Vector3(1, 0, 0)),
		"Transition restore should snap the gameplay orbit camera behind the newly spawned player instead of resuming from stale pre-jump coordinates."
	)


func test_set_local_scene_particles_active_toggles_group_visibility_and_clears_emitters():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)

	var local_particles = camera.get_node("LocalSceneParticles")

	camera.set_local_scene_particles_active(false, true)

	assert_false(local_particles.visible, "Disabling local-scene particles should hide the dedicated gameplay particle group during jump transition pause.")
	for emitter in local_particles.get_children():
		assert_false(emitter.visible, "Disabling local-scene particles should hide each gameplay-camera emitter.")
		assert_false(emitter.emitting, "Disabling local-scene particles with clear_existing should leave every gameplay-camera emitter cleared and idle.")

	camera.set_local_scene_particles_active(true, true)

	assert_true(local_particles.visible, "Re-enabling local-scene particles should restore the gameplay particle group after the transition ends.")
	for emitter in local_particles.get_children():
		assert_true(emitter.visible, "Re-enabling local-scene particles should restore each emitter's visibility under the gameplay camera.")


func _make_zoom_target(radius: float) -> Spatial:
	var script = GDScript.new()
	script.source_code = "extends Spatial\nvar radius = 12.0\nfunc get_apparent_radius():\n\treturn radius\n"
	script.reload()
	var target = Spatial.new()
	target.set_script(script)
	target.radius = radius
	add_child_autofree(target)
	return target


func test_zoom_scales_with_apparent_radius_and_never_crosses_near_plane():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	for radius in [12.0, 40.0]:
		camera.set_target_node(_make_zoom_target(radius))
		var zoom = camera._zoom_controller
		camera.set_zoom_level(0.0)
		assert_true(zoom.current_distance - radius >= camera.near, "Hull stays beyond the near plane at full zoom (radius %s)." % radius)
		camera.set_zoom_level(1.0)
		assert_almost_eq(zoom.current_distance, radius * camera.max_distance_multiplier, 0.01, "Max distance scales with radius.")


func test_zooming_past_closest_distance_narrows_fov_instead():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	camera.set_target_node(_make_zoom_target(12.0))
	var zoom = camera._zoom_controller
	camera.set_zoom_level(camera.telephoto_zoom_fraction)
	var closest: float = zoom.current_distance
	assert_almost_eq(camera.fov, camera.min_fov_deg, 0.01)
	camera.set_zoom_level(0.0)
	assert_almost_eq(zoom.current_distance, closest, 0.001, "Telephoto keeps the closest distance.")
	assert_almost_eq(camera.fov, camera.telephoto_min_fov_deg, 0.01, "Full zoom reaches the narrowest FoV.")
	camera.set_zoom_level(1.0)
	assert_almost_eq(camera.fov, camera.max_fov_deg, 0.01)


func test_tracking_elevation_keeps_hull_below_sight_line_and_in_frame():
	var PositionController = load("res://src/scenes/camera/components/camera_position_controller.gd")
	for case in [[12.0, 27.0, 6.0], [12.0, 27.0, 25.0], [12.0, 60.0, 100.0]]:
		var radius: float = case[0]
		var distance: float = case[1]
		var fov: float = deg2rad(case[2])
		var elevation: float = PositionController.get_tracking_elevation(radius, distance, fov)
		var hull_angle: float = asin(radius / distance)
		var top_edge_below_centre: float = elevation - hull_angle
		assert_gt(top_edge_below_centre, 0.0, "Hull top edge is below the line of sight to the target %s." % [case])
		assert_lt(top_edge_below_centre, fov * 0.5, "Hull top edge is inside the frame %s." % [case])


func test_tracking_solver_puts_flat_hull_top_just_below_sight_line():
	var PositionController = load("res://src/scenes/camera/components/camera_position_controller.gd")
	var flat_hull = AABB(Vector3(-10, -2, -8.5), Vector3(20, 4, 17))
	var corners: Array = []
	for i in range(8):
		corners.append(flat_hull.get_endpoint(i))
	var to_target = Vector3(0, 0, -900)
	for case in [[27.0, 6.0], [27.0, 25.0], [60.0, 100.0]]:
		var half_fov: float = deg2rad(case[1]) * 0.5
		var margin: float = half_fov * Constants.CAMERA_TRACKING_TOP_EDGE_SHARE
		var elevation: float = PositionController.solve_tracking_elevation(corners, to_target, Vector3.UP, case[0], margin)
		var offset_dir = Vector3(0, 0, 1) * cos(elevation) + Vector3.UP * sin(elevation)
		var top: float = PositionController.get_hull_top_angle(corners, to_target, offset_dir, case[0], Vector3.UP)
		assert_almost_eq(top, -margin, 0.002, "Hull top edge sits at the set share of the lower half-frame %s." % [case])


func test_tracking_telephoto_backs_off_to_keep_ship_size_on_screen():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	camera.set_target_node(_make_zoom_target(12.0))
	var zoom = camera._zoom_controller
	camera.set_zoom_level(camera.telephoto_zoom_fraction)
	var base_size: float = zoom.get_tracking_distance() * tan(deg2rad(camera.fov) * 0.5)
	camera.set_zoom_level(0.0)
	assert_gt(zoom.get_tracking_distance(), zoom.current_distance, "Telephoto pulls the tracking camera back.")
	assert_almost_eq(zoom.get_tracking_distance() * tan(deg2rad(camera.fov) * 0.5), base_size, 0.01, "Frame height at the ship stays the same.")



func test_zooming_in_past_the_default_slides_the_ship_down_the_chase_view():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	camera.set_target_node(_make_zoom_target(12.0))
	var zoom = camera._zoom_controller
	var default_level: float = zoom.get_default_level()
	assert_almost_eq(camera.get_zoom_level(), default_level, 0.0001, "A new target starts at the default zoom")
	assert_eq(zoom.get_chase_shift(), 0.0, "where the chase view is as before")
	camera.set_zoom_level(1.0)
	assert_eq(zoom.get_chase_shift(), 0.0, "and zooming out keeps it so.")
	camera.set_zoom_level(default_level * 0.5)
	assert_almost_eq(zoom.get_chase_shift(), 0.5, 0.0001, "Zooming in blends toward the tracking framing")
	camera.set_zoom_level(0.0)
	assert_eq(zoom.get_chase_shift(), 1.0, "all the way when fully in.")


func test_chase_lift_puts_the_hull_top_below_centre_like_tracking():
	var PositionController = load("res://src/scenes/camera/components/camera_position_controller.gd")
	var flat_hull = AABB(Vector3(-10, -2, -8.5), Vector3(20, 4, 17))
	var corners: Array = []
	for i in range(8):
		corners.append(flat_hull.get_endpoint(i))
	for case in [[27.0, 6.0], [27.0, 25.0], [60.0, 100.0]]:
		var half_fov: float = deg2rad(case[1]) * 0.5
		var lift: float = PositionController.get_chase_lift(corners, Vector3.UP, 12.0, case[0], half_fov)
		var top_below_centre: float = atan2(lift - 2.0, case[0])  # Hull top is 2 m up, the camera looks level
		assert_almost_eq(top_below_centre, half_fov * Constants.CAMERA_TRACKING_TOP_EDGE_SHARE, 0.002, "%s" % [case])


func test_leaving_target_tracking_resets_the_zoom():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	camera.set_target_node(_make_zoom_target(12.0))
	var default_level: float = camera._zoom_controller.get_default_level()
	camera.set_camera_mode(camera.CameraMode.TARGET_TRACKING)
	camera.set_zoom_level(0.05)
	camera.set_camera_mode(camera.CameraMode.ORBIT)
	assert_almost_eq(camera.get_zoom_level(), default_level, 0.0001)
	camera.set_zoom_level(0.9)
	camera.set_camera_mode(camera.CameraMode.ORBIT)
	assert_almost_eq(camera.get_zoom_level(), 0.9, 0.0001, "Already orbiting: the zoom stays.")


# The dynamic camera's leash: trails behind the ship by its speed, longer the faster up to its
# limit, slack at rest, and drawn between its last two physics steps.
func test_leash_trails_behind_by_speed():
	var PositionController = load("res://src/scenes/camera/components/camera_position_controller.gd")
	var distance := 50.0
	var longest: float = distance * Constants.CAMERA_LEASH_MAX_SHARE
	assert_eq(PositionController.get_leash_rest(Vector3.ZERO, distance), Vector3.ZERO, "At rest: slack")
	var slow: Vector3 = PositionController.get_leash_rest(Vector3(0, 0, -50.0), distance)
	var fast: Vector3 = PositionController.get_leash_rest(Vector3(0, 0, -500.0), distance)
	assert_true(slow.z > 0.0, "Behind the ship")
	assert_true(fast.z > slow.z, "Longer the faster")
	assert_true(fast.length() <= longest, "Never past its longest")
	var leash = PositionController.new()
	for _i in range(600):
		leash.step_leash(fast, 1.0 / 30.0, longest)
	assert_almost_eq(leash._leash.z, fast.z, 0.01, "Settles at its rest for a steady speed")
	leash.free()


func test_leash_steps_with_the_physics_not_the_frames():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	var script = GDScript.new()
	script.source_code = "extends Spatial\nvar linear_velocity = Vector3.ZERO\nfunc get_apparent_radius():\n\treturn 12.0\n"
	script.reload()
	var ship = Spatial.new()
	ship.set_script(script)
	add_child_autofree(ship)
	camera.set_target_node(ship)
	var controller = camera._position_controller
	controller.dynamic = true
	ship.linear_velocity = Vector3(0, 0, -300.0)
	controller.physics_step(1.0 / 30.0)
	var after_one: Vector3 = controller._leash
	assert_true(after_one.z > 0.0, "Speeding off: the camera starts to fall back")
	controller.physics_step(1.0 / 30.0)
	assert_eq(controller._leash_before, after_one, "Drawn from the step before")
	controller.dynamic = false
	assert_eq(controller.get_drawn_leash(), Vector3.ZERO, "Not dynamic: fixed to the ship")


# Letting go of a drag: the turn glides on and fades (CAMERA_ROTATION_GLIDE_DECAY); stop_rotation
# halts it at once.
func test_a_released_turn_glides_on_and_fades():
	var camera = OrbitCameraScene.instance()
	add_child_autofree(camera)
	var rotation = camera._rotation_controller
	rotation.set_rotation_input_active(true)
	rotation._current_yaw_speed = 2.0
	rotation.set_rotation_input_active(false)
	assert_eq(rotation._current_yaw_speed, 2.0, "Letting go keeps the turn's speed")
	var yaw_before: float = rotation.yaw
	rotation.physics_update(1.0 / 60.0)
	assert_true(rotation.yaw > yaw_before, "It turns on")
	assert_true(rotation._current_yaw_speed < 2.0, "... slowing")
	for _i in range(120):
		rotation.physics_update(1.0 / 60.0)
	assert_lt(abs(rotation._current_yaw_speed), 0.01, "Gone within two seconds")
	rotation._current_yaw_speed = 2.0
	camera.stop_rotation()
	assert_eq(rotation._current_yaw_speed, 0.0, "stop_rotation: at once")


func test_space_dust_keeps_constant_apparent_size_across_fov():
	var DustScript = load("res://src/scenes/camera/components/camera_particles_controller.gd")
	var cam := Camera.new()
	cam.fov = 70.0
	add_child_autofree(cam)
	var dust = DustScript.new()
	dust.scale_amount = 1.2
	cam.add_child(dust)
	var expected_apparent: float = 1.2 / tan(deg2rad(70.0) * 0.5)
	assert_almost_eq(dust.scale_amount, 1.2, 0.001, "Reference FoV keeps authored scale_amount")

	cam.fov = 20.0
	dust._sync_fov_scale()
	assert_lt(dust.scale_amount, 1.2, "Zoomed in: scale_amount shrinks")
	assert_almost_eq(dust.scale_amount / tan(deg2rad(cam.fov) * 0.5), expected_apparent, 0.001, "Zoomed in: apparent screen size stays constant")

	cam.fov = 100.0
	dust._sync_fov_scale()
	assert_gt(dust.scale_amount, 1.2, "Zoomed out: scale_amount grows")
	assert_almost_eq(dust.scale_amount / tan(deg2rad(cam.fov) * 0.5), expected_apparent, 0.001, "Zoomed out: apparent screen size stays constant")
