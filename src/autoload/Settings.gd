# Settings: the player's options (the Options window), kept in user://settings.cfg between runs.
# Each option is a key of DEFAULTS; set_option() keeps it, saves the file and emits "changed".
# Whoever an option concerns applies it on "changed" and on its own start:
#   "particles"    (bool)  WorldRendering.set_particles_enabled
#   "space_dust"   (bool)  CameraParticlesController: space dust particles attached to the camera
#   "render_scale" (float) WorldRendering.set_downscale_factor (one of Constants.RENDER_SCALE_STEPS)
#   "hit_effects"  (String) Agent: hull scars and slag, and the hit surface shots land on ("all",
#                          "player", "off": Constants.HIT_EFFECTS_MODES; off: the convex hull,
#                          cheaper); ships made after a change take it in full
#   "max_hull_marks" (int) HullScars: per-ship slag cap (Constants.HULL_SLAG_MAX_STEPS; scars derive 2:1)
#   "hud_preset"   (String) MainHUD.apply_hud_preset (Constants.HUD_PRESETS)
#   "music"        (float) AudioBuses: the Music bus's loudness, one of Constants.VOLUME_STEPS
#                          (0: off, AmbientMusic fades every track out and none plays)
#   "effects"      (float) AudioBuses: the Effects bus's loudness (0: no sound effects)
#   "slow_down_on_lag" (bool) FrameGovernor: the game slows down rather than its frame rate falling
#   "show_fps"     (bool)  MainHUD: frames a second in the top left corner
#   "dynamic_camera" (bool) OrbitCamera: a springy leash the ship's acceleration stretches; off,
#                          fixed to the ship
#   "autosave_on_dock" (bool) PlayerControllerShip: the game saves each time the player docks
#   "engine_exhausts" (String) EngineExhaustSet: ships' plumes and nozzle glow ("all", "player", "off":
#                          Constants.ENGINE_EXHAUST_MODES; off/other ships hide and skip thrust); missiles keep theirs
#   "dynamic_lights" (String) LaserHitEffect, WreckExplosionEffect: how many hits and explosions
#                          light their surroundings at once (Constants.DYNAMIC_LIGHTS_LEVELS, _CAPS)
#   "shadows"      (String) WorldRendering / SectorShadowLight: shadow range for local star-tracking
#                          directional shadows ("off", "low", "medium", "high": Constants.SHADOW_RANGE_LEVELS, SHADOW_RANGE_DISTANCES)
#   "shadow_quality" (String) WorldRendering / SectorShadowLight: cascade splits & sharpness
#                          ("low", "medium", "high": Constants.SHADOW_QUALITY_LEVELS, SHADOW_QUALITY_PRESETS)
#   "autolevel"    (bool)  MovementSystem: the player's ship slowly rolls about its nose until its up is
#                          as near the world's up as the heading allows
#   "ui_scale"     (float) UiScale: menus, windows, buttons and general UI lettering this many
#                          times their size (Constants.UI_SCALE_STEPS, x0.5-x1.5; 1.0 for a 12"
#                          1366x768, more for denser screens, less for large monitors)
#   "hud_scale"    (float) UiScale: the flight HUD's layout and lettering this many times their size
#                          (Constants.UI_SCALE_STEPS, x0.5-x1.5), independent of "ui_scale"
#   "language"     (String) Strings: the language every text is in (Strings.LANGUAGES)
#   "pixel_smoothing" (bool) WorldRendering: smooths the 3D picture when a render scale below 1.0
#                          stretches it (off: crisp pixels)
#   "msaa"         (String) WorldRendering: the 3D picture's multisampling (Constants.MSAA_LEVELS)
#   "fxaa"         (bool)  WorldRendering: FXAA on the 3D picture (cheap, softens edges)
#   "glow"         (bool)  WorldRendering: bloom around bright lights, stars, and engine plumes (global_environment.tres)
#   "vsync"        (bool)  WorldRendering: OS.vsync_enabled
#   "frame_cap"    (int)   WorldRendering: Engine.target_fps (0: no cap; Constants.FRAME_CAP_STEPS)
#   "fullscreen"   (bool)  WorldRendering: OS.window_fullscreen (desktop; a phone is always full)
#   "jump_animation" (bool) JumpOrchestrator (WorldRendering.jump_transition_enabled): the jump's
#                          flight through the tunnel; off, a jump is a cut
#   "bracket_fade" (bool)  MainHUD (WorldRendering.projected_target_center_fade_enabled): brackets
#                          fade toward the screen's edges, so the eye stays near its centre
#   "tether_rope"  (String) Tether: "complex" simulates near cables, "simple" draws a straight line
#                          (Constants.TETHER_ROPE_STYLES)
# The file is read only by load_file() (the main scene's start), and written only after it: tests
# and tools run on the defaults, whatever the player chose, and never touch the file.

extends Node

signal changed(key, value)
signal loaded  # load_file() read the player's options (UiScale takes its factor from them)

const PATH = "user://settings.cfg"
const SECTION = "options"
const DEFAULTS = {
	"particles": true,
	"space_dust": true,
	"render_scale": 1.0,
	"hit_effects": "all",
	"hud_preset": "standard",
	"music": 1.0,  # Was on/off: a saved bool is not kept
	"effects": 1.0,
	"slow_down_on_lag": false,
	"show_fps": false,
	"dynamic_camera": true,  # Was "camera_dynamic", off while it jittered: its saved "off" is not kept
	"autosave_on_dock": true,
	"engine_exhausts": "all",
	"tether_rope": "complex",
	"dynamic_lights": "all",
	"shadows": "low",
	"shadow_quality": "medium",
	"autolevel": true,
	"ui_scale": 1.0,
	"hud_scale": 1.0,
	"language": "en",
	"pixel_smoothing": false,
	"msaa": "off",
	"fxaa": false,
	"glow": false,
	"vsync": true,
	"frame_cap": 0,
	"fullscreen": false,
	"jump_animation": true,
	"bracket_fade": true,
	"wreck_lod": 0,
	"max_hull_marks": Constants.HULL_SLAG_MAX,
}


# [hits, explosions] that may light their surroundings at once (Settings "dynamic_lights").
func light_caps() -> Array:
	return Constants.DYNAMIC_LIGHTS_CAPS.get(get_option("dynamic_lights"), Constants.DYNAMIC_LIGHTS_CAPS.all)


# Whether `agent`'s engine exhausts are shown and worked out (Settings "engine_exhausts").
# Missiles (hosts without get_engine_thrust) keep their plumes in every mode.
func exhausts_shown_for(agent) -> bool:
	if not (is_instance_valid(agent) and agent.has_method("get_engine_thrust")):
		return true
	match str(get_option("engine_exhausts")):
		"off":
			return false
		"player":
			return agent.has_method("is_player") and agent.is_player()
	return true


# Whether `agent`'s hull scars, slag, and detailed hit surface are enabled (Settings "hit_effects").
func hit_effects_shown_for(agent) -> bool:
	match str(get_option("hit_effects")):
		"off":
			return false
		"player":
			return is_instance_valid(agent) and agent.has_method("is_player") and agent.is_player()
	return true


static func migrate_value(key: String, value):
	if (key == "engine_exhausts" or key == "hit_effects") and typeof(value) == TYPE_BOOL:
		return "all" if value else "off"
	return value

var _values: Dictionary = DEFAULTS.duplicate()
var _persist: bool = false  # Set by load_file()
var _saved: Dictionary = {}  # Keys the file had when load_file() read it
var use_file: bool = true  # False (the tests): load_file() reads and keeps nothing


func get_option(key: String):
	return _values.get(key, DEFAULTS.get(key))


func set_option(key: String, value) -> void:
	if not DEFAULTS.has(key):
		push_error("Settings: no option '%s'" % key)
		return
	if typeof(value) != typeof(DEFAULTS[key]):
		value = float(value) if typeof(DEFAULTS[key]) == TYPE_REAL else value
	_values[key] = value
	save_file()
	emit_signal("changed", key, value)


func load_file() -> void:
	if not use_file:
		return
	_persist = true
	var config := ConfigFile.new()
	if config.load(PATH) == OK:
		for key in DEFAULTS:
			if not config.has_section_key(SECTION, key):
				continue
			var value = migrate_value(key, config.get_value(SECTION, key))
			if typeof(value) == typeof(DEFAULTS[key]) or (typeof(DEFAULTS[key]) == TYPE_REAL and typeof(value) == TYPE_INT):
				_values[key] = value
				_saved[key] = true
	emit_signal("loaded")


# Whether the player's file had this option (else it is at its default, never chosen).
func is_saved(key: String) -> bool:
	return _saved.has(key)


func save_file() -> void:
	if not _persist:
		return
	var config := ConfigFile.new()
	for key in _values:
		config.set_value(SECTION, key, _values[key])
	config.save(PATH)


func reset_to_defaults() -> void:
	_values = DEFAULTS.duplicate()


# Applies maximum-performance in-memory settings for headless evolution runs without touching
# user://settings.cfg, while preserving Constants.WRECK_MAX so scavengers have wrecks to work on.
func apply_headless_profile() -> void:
	_persist = false
	var overrides := {
		"slow_down_on_lag": false,
		"vsync": false,
		"frame_cap": 0,
		"particles": false,
		"hit_effects": "off",
		"engine_exhausts": "off",
		"dynamic_lights": "off",
		"shadows": "off",
		"tether_rope": "simple",
		"render_scale": 0.25,
		"pixel_smoothing": false,
		"msaa": "off",
		"fxaa": false,
		"glow": false,
		"bracket_fade": false,
		"jump_animation": false,
		"dynamic_camera": false,
		"show_fps": false,
		"music": 0.0,
		"effects": 0.0,
		"wreck_lod": Constants.WRECK_LOD_LEVELS.back(),
		"max_hull_marks": Constants.HULL_SLAG_MAX_STEPS.back(),
	}
	for key in overrides:
		_values[key] = overrides[key]
		emit_signal("changed", key, overrides[key])
