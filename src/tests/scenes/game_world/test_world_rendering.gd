# Tests for WorldRendering (the 3D world in its own viewport at a share of the window's
# resolution) and ScreenSpace (HUD coordinates <-> that viewport's camera).

extends GutTest

const WorldRenderingScript = preload("res://src/scenes/game_world/world_rendering.gd")
const ScreenSpace = preload("res://src/core/ui/screen_space.gd")

var world_rendering: Node = null
var container: ViewportContainer = null
var viewport: Viewport = null
var _saved_vsync: bool = false
var _saved_target_fps: int = 0
var _saved_glow: bool = false


func before_each():
	_saved_vsync = OS.vsync_enabled
	_saved_target_fps = Engine.target_fps
	_saved_glow = WorldRenderingScript.GlobalEnvironment.glow_enabled
	var scene = Node.new()
	add_child_autofree(scene)
	container = ViewportContainer.new()
	container.name = "WorldViewContainer"
	container.stretch = true
	container.rect_size = Vector2(1600, 900)
	scene.add_child(container)
	viewport = Viewport.new()
	viewport.name = "WorldViewport"
	container.add_child(viewport)
	world_rendering = WorldRenderingScript.new()
	scene.add_child(world_rendering)


func after_each():
	OS.vsync_enabled = _saved_vsync
	Engine.target_fps = _saved_target_fps
	WorldRenderingScript.GlobalEnvironment.glow_enabled = _saved_glow
	Settings.reset_to_defaults()


func test_cycles_full_three_quarters_half_quarter_and_back():
	assert_eq(world_rendering.cycle_downscale_factor(), 0.75)
	assert_eq(world_rendering.cycle_downscale_factor(), 0.5)
	assert_eq(world_rendering.cycle_downscale_factor(), 0.25)
	assert_eq(world_rendering.cycle_downscale_factor(), 1.0)


func test_world_renders_at_that_share_of_the_window_and_the_window_does_not():
	var window_size: Vector2 = get_viewport().size
	world_rendering.set_downscale_factor(0.5)
	assert_eq(viewport.size, (OS.window_size * 0.5).floor())
	assert_eq(get_viewport().size, window_size, "The window (and the HUD in it) keeps its full resolution.")
	viewport.size = Vector2(100, 100)  # What the container does when resized
	world_rendering._process(0.016)
	assert_eq(viewport.size, (OS.window_size * 0.5).floor(), "Put back after a resize.")


func test_screen_points_map_through_the_reduced_viewport_and_back():
	if viewport.is_connected("size_changed", world_rendering, "_apply_downscale"):
		viewport.disconnect("size_changed", world_rendering, "_apply_downscale")
	viewport.size = Vector2(400, 225)  # A quarter of the container's 1600 x 900
	var camera = Camera.new()
	viewport.add_child(camera)
	camera.current = true
	var point := Vector3(3, 2, -20)
	var screen: Vector2 = ScreenSpace.world_to_screen(camera, point)
	assert_almost_eq(screen, camera.unproject_position(point) * 4.0, Vector2(0.01, 0.01), "Viewport pixels scale up to the screen.")
	var origin: Vector3 = ScreenSpace.ray_origin(camera, screen)
	var direction: Vector3 = ScreenSpace.ray_normal(camera, screen)
	var along: float = (point - origin).dot(direction)
	assert_almost_eq((origin + direction * along).distance_to(point), 0.0, 0.05, "A click there points back at the same spot.")


# The tests run as a tool (godot -s gut_cmdln.gd): the player's vsync and frame cap stay off, as
# evolution's islands need them (a hidden window's vsync held them to a quarter of their pace).
func test_a_tool_run_keeps_vsync_off_and_frames_uncapped():
	assert_true(WorldRenderingScript.tool_run(get_tree()), "GUT's main loop is a script")
	var vsync_before: bool = OS.vsync_enabled
	var cap_before: int = Engine.target_fps
	OS.vsync_enabled = false
	Engine.target_fps = 0
	world_rendering._apply_option("vsync", true)
	world_rendering._apply_option("frame_cap", 30)
	assert_false(OS.vsync_enabled)
	assert_eq(Engine.target_fps, 0)
	world_rendering._apply_option("fxaa", true)
	assert_true(world_rendering.viewport_fxaa, "Other picture options still apply")
	OS.vsync_enabled = vsync_before
	Engine.target_fps = cap_before


func test_the_game_is_no_tool_run():
	var tree := SceneTree.new()
	assert_false(WorldRenderingScript.tool_run(tree), "A plain SceneTree, as the game's")
	tree.free()


func test_glow_option_toggles_global_environment_glow():
	world_rendering._apply_option("glow", true)
	assert_true(WorldRenderingScript.GlobalEnvironment.glow_enabled)
	world_rendering._apply_option("glow", false)
	assert_false(WorldRenderingScript.GlobalEnvironment.glow_enabled)
	world_rendering._apply_option("glow", Settings.DEFAULTS.glow)
