# Constants: every tuning value in one place, grouped by system. Look and feel of effects lives in
# their scenes (scenes/prefabs/effects/) and materials (assets/art/effects/); timing and gameplay
# numbers live here.

extends Node

const VERBOSE_RUNTIME_LOGS = false
const APP_VERSION: String = "v0.1"
const BUILD_TIMESTAMP: String = ""


# ==================================================================================================
# UPDATE CADENCES: how often periodic work runs (s), in one place
# ==================================================================================================
# Work that need not run every frame or physics step runs on its interval. Two rules keep it from
# piling into the same frame (a stutter every so often): each entity's timer starts at a random
# phase (ships, platforms, lances), and singletons use intervals that do not divide each other, so
# they drift apart. Each line names the longest interval the thing stands, past which it shows
# ("max"), and whether it is a game rule (evolution runs on it: change it with a new era) or only
# looks and HUD.
# - Every physics step, never on an interval: flight (navigation commands, the rotation PID,
#   engines), rounds in flight, lances, tethers. Every drawn frame: the camera, bracket positions.
# Game rules:
const AI_THINK_INTERVAL = 0.1  # An NPC's decisions and commands; its commands and tools run on in between. Max ~0.2 (reaction time shows in fights)
const AI_SCAN_INTERVAL = 1.0  # An NPC's look for targets and threats (inside a think). Max ~1.5
const AI_REPATH_INTERVAL = 0.5  # An NPC's route recheck. Max ~1
const NAV_AVOID_INTERVAL = 0.1  # A ship's obstacle avoidance check (the push holds in between). Max ~0.2 at top speed
const SHOT_HOLD_RECHECK = 0.1  # A weapon held by a rock or friend in its line looks again (ToolController._hold). Max ~0.2
const CHARGE_WATCH_INTERVAL = 0.25  # A charging ship's look for whom it is charging (their warning). Max ~0.5
const PLATFORM_SCAN_INTERVAL = 0.5  # A weapon platform's look for a target. Max ~1
const LANCE_SCOOP_INTERVAL = 0.25  # A loose lance's look for a ship to scoop it. Max ~0.5
const HAZARD_TICK = 0.5  # Hazard damage steps. Max ~1
const OFFSCREEN_CHECK_INTERVAL = 0.5  # Who is near and far (OffScreen). Max ~1
const OFFSCREEN_TICK = 1.0  # An off-screen ship's resolution step (each ship from its own phase)
const BEACON_UPDATE_INTERVAL = 2.0  # Beacon traffic and decay steps
# Looks and HUD only:
const HUD_CONTROLS_INTERVAL = 0.1  # HUD buttons and labels: tool fill bars, LANCE, AFTERBURN, APPROACH, DOCK, INTERACT. Max ~0.15 (bars step visibly past it)
const HUD_PARTNERS_INTERVAL = 1.0  # s between rechecks of the ships in an interaction with the player (MainHUD.refresh_partners; changes it makes itself show at once)
const HUD_BRACKET_APPEAR_DELAY = 0.15  # A bracket about to show waits this, already placed (no flash in the corner). Max ~0.3
const HUD_BRACKET_REFRESH_INTERVAL = 0.25  # Each target bracket's re-check (shown, cues, colours), a slice of them each frame (positions follow every frame). Max ~0.5
const HUD_AWARENESS_INTERVAL = 0.13  # The HUD's top strip (AwarenessZone). Max ~0.25
const HUD_BAR_FLASH_TIME = 0.8  # s the own hull bar takes to cool from red back to white after a hit (HudBar.flash_on_drop)
const THREAT_REFRESH_INTERVAL = 0.27  # The threat ring's recheck of who is hostile (its marks move every frame). Max ~0.5
const THREAT_WATCH_INTERVAL = 0.5  # ThreatWatch's looks (danger announcements). Max ~1
const HUD_FPS_OFFSET = Vector2(8, 112)  # px from ScreenControls' top left (inside its screen margin) to the FPS readout: under the top left buttons (y 0-100), clear of them
const HUD_SCALE_WIDTH = 1310.0  # px at UI scale 1.0 the HUD needs across: the two 375 px corner zones, the screen margins and the top strip's least width between them. UiScale holds the HUD's scale to what the screen's width fits of it (the lettering keeps the full UI scale)
const HUD_CORNER_GAP = 20.0  # px at UI scale 1.0 between buttons of a corner group, and between the flight row and the corner groups when it is fitted between them
const HUD_TOOL_BUTTON_WIDTH = 126.0  # px at UI scale 1.0 (-10% from 140)
const HUD_TOOL_BUTTON_HEIGHT = 70.0  # px at UI scale 1.0 (-30% from 100)
const HUD_TOOL_ROW_GAP = 20.0  # px between tool button rows at UI scale 1.0
const HUD_FPS_INTERVAL = 0.47  # The FPS readout (Settings show_fps). Max ~1
const HUD_DEBUG_INTERVAL = 0.5  # The debug readout's text (its frame figures are per-second averages). Max ~1
const VIEW_CHECK_INTERVAL = 0.29  # View band (detail level) checks per host (and at once when the field of view changes). Max ~0.5
const SMOULDER_CHECK_INTERVAL = 0.23  # Per smoulder spot: its ship's view band, the shown budget. Max ~0.5
const HULL_SCAR_REBUILD_INTERVAL = 0.1  # A ship's changed scars and slag are rebuilt at most this often. Max ~0.25
const SOUND_CARRIER_INTERVAL = 0.23  # Which ships and missiles carry loops (the nearest SOUND_LOOP_CARRIERS) is re-ranked this often; their loops follow every frame. Max ~0.5 (a loop coming in a quarter second late is not heard)


# ==================================================================================================
# PATHS, NODE NAMES, GAME START
# ==================================================================================================

const PLAYER_AGENT_SCENE_PATH = "res://scenes/prefabs/agents/player_agent.tscn"
const NPC_AGENT_SCENE_PATH = "res://scenes/prefabs/agents/npc_agent.tscn"
const PLAYER_DEFAULT_TEMPLATE_PATH = "res://database/agents/player_default.tres"
const NPC_BASE_TEMPLATE_PATH = "res://database/agents/npc_default.tres"  # Arena NPCs: their ship and fit come from their genome
const AGENTS_DIR = "res://database/agents/"
const COMMODITIES_DIR = "res://database/commodities/"
const GAME_STARTS_DIR = "res://database/game_starts/"
const LOCATIONS_DIR = "res://database/locations/"

const CURRENT_ZONE_CONTAINER_NAME = "CurrentZoneContainer"
const AGENT_CONTAINER_NAME = "AgentContainer"
const AGENT_BODY_NODE_NAME = "AgentBody"
const AI_CONTROLLER_NODE_NAME = "AIController"
const PLATFORM_CONTROLLER_NODE_NAME = "PlatformController"  # A weapon platform's (PlatformController), in place of an AIController
const PLAYER_INPUT_HANDLER_NAME = "PlayerInputHandler"

const INITIAL_SECTOR_ID: String = "sector_elace"  # Starting sector for a new game
# Losing the ship is not the end: the player watches the wreck for RESPAWN_DELAY s, the screen fades
# to black, and they wake docked at home in the start's ship (its default fit). Lost: the ship, its
# fit, cargo, loaded rounds and the bounties on it. Kept: the bank, station storage, standing and the world. The save is overwritten.
const RESPAWN_DELAY = 7.0  # s
const RESPAWN_FADE_DURATION = 2.0  # s, each way
const DEFAULT_GAME_START_ID = "start_default"
const FALLBACK_SHIP_TEMPLATE_ID = "preset_ship_archetype_basalt"  # If the game start names no ship


# ==================================================================================================
# FLIGHT PHYSICS
# ==================================================================================================

const LINEAR_DRAG = 0.5  # Velocity damping per second; top speed = thrust / (mass * LINEAR_DRAG)
const ANGULAR_DRAG = 2.0  # Angular velocity damping per second
const SAVE_SLOT_COUNT = 5  # The player's own save slots (GameStateManager), besides the autosave's
const AUTOLEVEL_TIME = 6.0  # s: the player's autolevel (Settings) rolls the ship level at about this pace (MovementSystem)
const AUTOLEVEL_TORQUE_SHARE = 0.05  # Of the ship's turning torque, at most: steering always wins
const AUTOLEVEL_MIN_LEVEL_SQ = 0.01  # Nose within ~6 degrees of straight up or down: no level to roll to
const VELOCITY_ALIGN_MIN_SPEED = 5.0  # m/s: slower than this, no nose-to-velocity torque
const VELOCITY_ALIGN_FULL_SPEED = 25.0  # m/s: full nose-to-velocity torque from here up
const VELOCITY_ALIGN_GAIN = 0.6  # 1/s: spin toward the velocity vector per radian off it
const VELOCITY_ALIGN_MAX_RATE = 0.6  # rad/s: fastest the weathervane turns the nose
const VELOCITY_ALIGN_RESPONSE = 0.4  # s: near-critically damped with VELOCITY_ALIGN_GAIN (4 * gain * response = 0.96)
const VELOCITY_ALIGN_TORQUE_SHARE = 0.08  # Of the ship's turning torque, at most: steering always wins

# Defaults when a ship template does not set its own.
const DEFAULT_LINEAR_THRUST = 5e6  # N
const DEFAULT_ANGULAR_THRUST = 5e6  # N*m
const DEFAULT_SHIP_MASS = 6e4  # kg
const DEFAULT_ALIGNMENT_ANGLE_THRESHOLD = 45.0  # Degrees

# How ships are flown (velocity and heading holds, from mass and inertia): MovementSystem, "How a
# ship is flown", and its constants.


# ==================================================================================================
# AUTOPILOT COMMANDS (approach, move, orbit)
# ==================================================================================================

const NAV_APPROACH_DISTANCE_MULTIPLIER = 1.3
const NAV_APPROACH_MIN_DISTANCE = 50.0  # m
const NAV_APPROACH_CLEARANCE_MIN = 15.0  # m: minimum hull-to-hull clearance on approach
const NAV_APPROACH_CLEARANCE_SCALE = 0.25  # Extra clearance as a share of target radius
const NAV_APPROACH_CLEARANCE_MAX = 120.0  # m: cap on extra clearance for huge bodies/stations
const NAV_ARRIVAL_DISTANCE_THRESHOLD = 20.0  # m
const NAV_APPROACH_WEAPON_SHARE = 0.9  # The player's APPROACH with weapons on the target holds at this share of their range
const NAV_APPROACH_RESUME_MARGIN = 30.0  # m past the hold distance before a holding approach closes in again
# Charging (command_charge): charges at the target's lead point, or beside it for a ship (lead time
# distance / closing speed, at least MIN_LEAD_SPEED, at most MAX_LEAD_TIME s), thrusting while the
# nose is within acos(THRUST_ALIGNMENT) of the heading; too close to reach strike speed (less the
# throw), it runs straight away until it has the room for that plus TURN_ROOM m to turn in.
const NAV_AIM_PID_GAIN = 2.0  # Rotation PID gain while a cannon holds the nose on its lead (MovementSystem.facing)
const NAV_CHARGE_TURN_ROOM = 150.0  # m
const NAV_CHARGE_STRIKE_RANGE = 2.0  # Times LANCE_RELEASE_RANGE (plus both hulls) from the target where a charge stops strafing and comes in head-on (command_charge)
const NAV_CHARGE_STRAFE_ANGLE = 25.0  # degrees off the line to the lead a charge's thrust strafes at, nose on the lead, under the target's guns
const NAV_CHARGE_STRAFE_EASE = 300.0  # m before the strike range over which the strafe eases out (smoothstep)
const NAV_CHARGE_STRAFE_REACH = 1.2  # Times the target's weapon reach within which a charge strafes (outside: straight in)
const NAV_CHARGE_BREAK_ANGLE = 45.0  # (see NAV_CHARGE_STRIKE_DRIFT_GAIN below)
const NAV_CHARGE_STRIKE_DRIFT_GAIN = 3.0  # How hard the strike's thrust leans against its sideways slip off the pass line: the strafe's must be gone by the throw (LanceController.firing_solution)  # degrees off straight away a break-off spirals out at, toward its passing side, nose on the target
const NAV_CHARGE_PASS_CLEARANCE = 10.0  # m between hulls a charge passes a ship by (it throws its lance on the way, LanceController)
const NAV_CHARGE_ROCK_STANDOFF = 40.0  # m off a rock's surface a charge on a rock stops its lance's tip, to throw from
const NAV_CHARGE_ROCK_BRAKE_SHARE = 0.35  # Of its thrust a rock charge counts on to brake (the drag helps): the margin
const NAV_CHARGE_MIN_LEAD_SPEED = 50.0  # m/s
const NAV_CHARGE_MAX_LEAD_TIME = 5.0  # s
const NAV_CHARGE_PID_GAIN = 3.0  # Times MovementSystem.POINT_GAIN at the target while charging (command_charge.aim_gain)
const NAV_CHARGE_PID_GAIN_FROM = 200.0  # m: the usual gain from here out
const NAV_CHARGE_PID_GAIN_FULL = 15.0  # m: the full gain from here in (smoothstep between)
const NAV_CHARGE_MAX_RUN_UP = 600.0  # m: a run-up never goes further
const NAV_CHARGE_MAX_RUN_UP_TIME = 8.0  # s: nor longer (a target that keeps up with it is charged anyway)
const NAV_CHARGE_PASS_DISTANCE = 150.0  # m: moving away from the target within this, it has passed it: run up
const NAV_CHARGE_STALL_DISTANCE = 40.0  # m: this close and short of strike speed, it has stalled: run up
const NAV_CHARGE_DRIFT_GAIN = 1.0  # How hard it leans against its sideways slip relative to the target
const NAV_ARRIVAL_SPEED_THRESHOLD = 5.0  # m/s
const NAV_CLOSE_ORBIT_DISTANCE_FACTOR = 1.5  # The orbit radius is at least the target's size times this
const NAV_ORBIT_SPEED_SHARE = 0.6  # Orbit speed as a share of top speed (less on tight orbits: turning limits it)
const NAV_ORBIT_RADIAL_GAIN = 0.2  # Per second: radius error (m) -> speed back toward the orbit radius (m/s)
const NAV_ORBIT_MAX_RADIAL_SHARE = 0.8  # Radial correction speed at most this share of top speed
const NAV_WATCH_BRAKE_SHARE = 0.3  # Watching a target (an NPC hesitating): eases off with this share of its thrust

# Obstacle avoidance (rocks, stations): the autopilot looks ahead along its velocity and pushes
# sideways off anything whose clearance sphere the path would cross. Manual flight is not steered.
const NAV_AVOID_LOOKAHEAD_TIME = 8.0  # s of travel checked ahead
const NAV_AVOID_CLEARANCE = 1.6  # Keep (obstacle radius + own radius) * this between path and centre
const NAV_AVOID_THRUST = 1.0  # Share of linear thrust used to sidestep at full urgency
const NAV_AVOID_INTENT_DOT = 0.9  # Thrust asked for further off the way it moves than this (cosine): checked too
const NAV_CONTACT_MARGIN = 30.0  # m from touching a planet or moon at which thrust into it is dropped
const NAV_AVOID_MIN_SPEED = 2.0  # m/s; slower than this, nothing to avoid
const NAV_AVOID_HYSTERESIS = 1.15  # Exit clearance multiplier for already-tracked threats (prevents tangent chatter)
const NAV_AVOID_BLEND_TIME = 2.0  # s of outer lookahead over which tangent deflection blends in smoothly
const NAV_AVOID_STEER_RATE = 2.5  # rad/s max slew rate for non-urgent avoidance heading transitions
# The look ahead's obstacles are kept in nested bins (NavigationSystem.get_obstacle_index), so a ship
# skips whole bins its path passes well clear of. Only speed: never what it steers round.
const NAV_OBSTACLE_CELL = 2000.0  # m: the smallest bins' cube
const NAV_OBSTACLE_REGION = 3.0  # Each level's bins are cubes this many times the size of the one below
const NAV_OBSTACLE_LEVELS = 3


# ==================================================================================================
# PLAYER INPUT
# ==================================================================================================

const PLAYER_KEY_THROTTLE_STEP = 0.05  # Throttle change per key press
const TARGETING_RAY_LENGTH = 1e7  # m; double-click "fly toward" ray

# Pointer (mouse / touch): see src/core/ui/pointer_router.gd for the ownership rules.
const POINTER_DRAG_THRESHOLD_PX = 10.0  # A press that moves further is a camera drag, not a click
const POINTER_DOUBLE_CLICK_MS = 400

# HUD target brackets.


# ==================================================================================================
# CAMERA
# ==================================================================================================

# Orbit and smoothing.
const CAMERA_START_DISTANCE = 55.0  # m
# Dynamic camera's leash (CameraPositionController): a damped spring, stepped with the physics in real
# time, that trails the camera behind the ship by its speed.
const CAMERA_LEASH_FREQUENCY = 1.2  # rad/s: lower is softer, slower to catch up
const CAMERA_LEASH_DAMPING = 0.55  # 1: no overshoot; less springs past and back
const CAMERA_LEASH_MAX_SHARE = 0.4  # Of the camera's distance: the longest the leash stretches
const CAMERA_LEASH_SPEED = 100.0  # m/s: the leash rests at 63% of its longest at this speed, 95% at three times
const CAMERA_LEASH_AIM_SHARE = 0.3  # Share of the leash the chase camera's aim follows (the ship drifts in frame by the rest)
const CAMERA_ROTATION_GLIDE_DECAY = 6.0  # 1/s: a drag's turn fades this fast once let go (it turns on by its speed / this)
const CAMERA_DYNAMIC_PID_KP = 6.0  # Orbit rotation's PID gain with the dynamic camera (CAMERA_PID_*_KP otherwise): turns glide on after a drag
const CAMERA_BOB_FREQUENCY = 0.1  # Hz
const CAMERA_BOB_AMPLITUDE = 0.2  # m

# Zoom: distances scale with the target's apparent radius (ShipTemplate.apparent_radius).
const CAMERA_ZOOM_SPEED = 0.5  # Wheel step = this * 0.1 of the zoom range
const CAMERA_MIN_DISTANCE_MULTIPLIER = 1.0
const CAMERA_MAX_DISTANCE_MULTIPLIER = 5.0
const CAMERA_DEFAULT_ZOOM_LEVEL = 0.5  # Middle of the zoom scale: where a new target starts and leaving tracking returns; zooming in past it slides the chase view toward the tracking framing
const CAMERA_MIN_DISTANCE = 1.0  # m, absolute floor
const CAMERA_MAX_DISTANCE = 500.0  # m, absolute ceiling
const CAMERA_NEAR_PLANE_MARGIN = 1.5  # Closest camera distance is radius + near plane * this
const CAMERA_DEFAULT_TARGET_RADIUS = 10.0  # m, for targets without an apparent radius

# Field of view. Zooming past the closest distance (telephoto) narrows the FoV instead.
const CAMERA_MIN_FOV_DEG = 25.0  # At the closest distance
const MAX_ORBIT_CAMERA_FOV: float = 100.0  # At the farthest distance
const CAMERA_TELEPHOTO_MIN_FOV_DEG = 6.0  # Narrowest FoV
const CAMERA_TELEPHOTO_ZOOM_FRACTION = 0.3  # Share of the zoom range spent narrowing the FoV

# Target lock: camera raised so the hull sits below the line of sight to the target.
const CAMERA_TRACKING_TOP_EDGE_SHARE = 0.3  # Hull top edge sits this share of half the FoV below centre
const CAMERA_TRACKING_MAX_ELEVATION = 1.4  # Radians

# Rotation (drag / free flight) and its PIDs.
const CAMERA_PITCH_MIN_DEG = -83.0
const CAMERA_PITCH_MAX_DEG = 83.0
const CAMERA_ROTATION_MAX_SPEED = 15.0
const CAMERA_ROTATION_INPUT_CURVE = 1.1
const CAMERA_PID_YAW_KP = 10.0
const CAMERA_PID_YAW_KI = 0.01
const CAMERA_PID_YAW_KD = 0.1
const CAMERA_PID_PITCH_KP = 10.0
const CAMERA_PID_PITCH_KI = 0.01
const CAMERA_PID_PITCH_KD = 0.1
const CAMERA_PID_INTEGRAL_LIMIT = 10.0
const CAMERA_PID_OUTPUT_LIMIT_MULTIPLIER = 100.0


# ==================================================================================================
# TOOLS, COMBAT AND SALVAGE
# ==================================================================================================

const TOOL_MAX_RANGE_FALLOFFS = 2.0  # A tool stops cycling beyond optimal range + falloff * this
const HIT_AIM_SPREAD = 0.3  # Shots aim at a random point within this central share of the hull bounds

# Harpoon tether.
const TETHER_CLEARANCE = 1.5  # Reels in to (both apparent radii) * this
const TETHER_PERIOD = 2.0  # s; cable stiffness for the pair's combined mass
const TETHER_DAMPING_RATIO = 0.9
const TETHER_SNAP_STRETCH = 500.0  # m beyond the cable's length: it snaps
const TETHER_SLACK_TAKEUP_SPEED = 20.0  # m/s the winch takes up slack when the ships close in (on top of reeling); closing faster shows a loose cable
# Cable looks (TetherRope, fx_tether_cable.gdshader): shape, strain cue.
# Simulated points follow the cable's length: one per TETHER_ROPE_SEGMENT_LENGTH, within the
# min/max below. Cost grows with points (~0.75 ms per cable per physics frame at 32, ~0.2 at 8);
# a short towing cable needs few. Drawn smoother still (TETHER_RENDER_SUBDIVISIONS).
const TETHER_ROPE_POINTS = 32  # At most
const TETHER_ROPE_MIN_POINTS = 8
const TETHER_ROPE_SEGMENT_LENGTH = 6.0  # m
const TETHER_ROPE_ITERATIONS = 12  # Spacing passes per step: more = stiffer, truer length (more points need more)
const TETHER_ROPE_HULL_PASSES = 3  # Of those, the last this many also keep the cable out of the hulls
const TETHER_ROPE_DAMPING = 0.97  # Share of a point's own motion (relative to the ships) kept per step
const TETHER_ROPE_BUCKLE_NUDGE = 0.05  # m of random nudge per step on a fully slack cable, so it buckles
const TETHER_RENDER_SUBDIVISIONS = 4  # Drawn segments per simulated one (a smooth curve through the points)
const TETHER_LAUNCH_REACH_FACTOR = 1.25  # A hook still flying this far past the harpoon's max range has missed: winched back
const TETHER_RETRACT_SPEED = 40.0  # m/s the winch pulls in a cable that has let go; the harpoon fires again once it is in
const TETHER_CABLE_WIDTH = 0.35  # m
const TETHER_STRAIN_FULL_STRETCH = 8.0  # m of stretch shown as full strain
const TETHER_STRAIN_THINNING = 0.35  # Share of the width lost at full strain
const TETHER_SHIVER_AMPLITUDE = 0.12  # m of sideways shiver at full strain
const TETHER_SHIVER_FREQUENCY = 40.0  # rad/s


# ==================================================================================================
# SIGNATURE AND DETECTION (one rule for everyone)
# ==================================================================================================

# A ship's signature is a distance: the hull's base (ShipTemplate.signature, plus modules) plus what
# it is doing. Another ship detects it within signature * its own sensor strength. Celestials follow
# the same rule: a star is detected anywhere; planets, moons, asteroids and stations within their
# radius times SIG_PER_METRE_OF_SIZE (a 1 km planet: 100 km, a 20 m rock: 2 km). A station with a
# beacon (the home station) is detected anywhere, like a star.
const SIG_ENGINE_FULL = 2500.0  # m added at full thrust, at top speed along it (Agent.get_engine_loudness)
const SIG_ENGINE_STANDSTILL_SHARE = 0.3  # As ENGINE_GLOW_STANDSTILL_SHARE (the exhaust's glow, defined further on). The engines' share at no speed along their push, as the exhaust's glow: a ship holding still or braking is quieter than one speeding up
const SIG_ENGINE_SMOOTHING = 0.5  # s; engine signature follows thrust this quickly
const SIG_TOOL_FIRING = 3000.0  # m added right after a tool cycle
const SIG_TOOL_DECAY = 4.0  # s for the firing signature to fade
const SIG_PER_LEAK = 800.0  # m per fuel leak at full pressure
const SIG_WRECK_FACTOR = 0.6  # A wreck's signature is this share of its hull's base (cold, but a big lump of metal)
const SIG_MIN = 200.0  # m; nothing is quieter than this
const SIG_REACTOR_SHARE = 0.4  # Share of a hull's signature that is its reactor's heat (ShipFit.reactor_signature_factor)
const SIG_REACTOR_MIN_FACTOR = 0.6
const SIG_PER_METRE_OF_SIZE = 50.0  # m of signature per metre of a celestial's or station's radius
const SIG_REPAIRER = 600.0  # m added while a Field Repairer is actively patching the hull
const SIG_SCANNER = 4500.0  # m added while an Active Scanner is pulsing

# The player reads these as cues, not numbers (NPCs use the numbers directly).
# Own signature meter: signature / hull base.
const SIG_LEVEL_ACTIVE = 1.15  # Above this ratio: ACTIVE (below: QUIET)
const SIG_LEVEL_LOUD = 2.0
const SIG_LEVEL_BLAZING = 3.5
# Target difficulty from the player's advantage (see CombatAssessment).
const DIFFICULTY_EASY_ADVANTAGE = 2.0
const DIFFICULTY_EVEN_ADVANTAGE = 0.8
const DIFFICULTY_HARD_ADVANTAGE = 0.3


# ==================================================================================================
# COLLISION HULLS (CollisionHull)
# ==================================================================================================

# Convex, from the lowest level of detail; shots land on them when a ship has no hit surface.
const COLLISION_HULL_MAX_POINTS = 48  # Points per hull: the extreme vertex in this many directions
const HIT_RAY_PASSES = 4  # A shot's ray skips this many other bodies before giving up on its target
# Hit surfaces (ships only): trimeshes of a lower level of detail, baked by tools/bake_hit_shapes.gd.
# Only shot rays look at them; nothing collides with them.
const HIT_SURFACE_LAYER = 1 << 19  # Collision layer 20
const HIT_SURFACE_LOD = 1  # Level of detail the trimesh is made from (0 = the model itself)
const CAMERA_STEP = 1.0 / 60.0  # s: a long frame's camera motion is worked out in steps no longer (OrbitCamera._process)
const CAMERA_MAX_STEPS = 8  # Most such steps a frame

# Slowing down on lag (Settings "slow_down_on_lag", FrameGovernor).
const LAG_REFERENCE_FPS = 60.0  # Target FPS when frame_cap is 0 (uncapped)
const LAG_TARGET_SHARE = 0.85  # Slowdown starts below this share of target FPS (~51 at 60, ~25.5 at 30)
const LAG_MIN_SPEED = 0.25  # Game speed it never goes below
const LAG_AVERAGE_FRAMES = 10.0  # Frames the frame time is averaged over
const LAG_RECOVERY = 0.03  # Share of the way back toward full speed each frame (falls at once)
const SHOT_BLOCK_MASK = 0x7FFFFFFF & ~HIT_SURFACE_LAYER  # What blocks a line of fire: every layer but the hit surfaces

# Hull scars (HullScars): every hit on a ship's plating leaves a glowing blob that cools to a dark
# lump, sunk into the plating. Sizes are in metres, not scaled with the ship (a beam is a beam).
# Scar and slag counts are for a ship of interaction radius HULL_SCAR_REFERENCE_RADIUS (the reference
# ship) and scale with it: a heavy of twice the radius carries twice as many.
const HULL_SCAR_REFERENCE_RADIUS = 15.0  # m
const HULL_SCAR_MAX_PER_SHIP = 256  # Derived 2:1 from HULL_SLAG_MAX / HULL_SLAG_PER_SCAR; oldest gives way beyond this
const HULL_SCAR_SIZE_BASE = 0.5  # m across for a 1-damage hit; scales gently via HULL_SCAR_DAMAGE_EXPONENT
const HULL_SCAR_DAMAGE_EXPONENT = 0.3  # Sub-square-root growth so heavy hits stay proportional
const HULL_SCAR_MIN_SIZE = 0.3  # m
const HULL_SCAR_MAX_SIZE = 1.3  # m
const HULL_SCAR_FLATNESS = 0.24  # Height as a share of the width
const HULL_SCAR_SINK = 0.30  # Share of the height the blob's centre sits below the plating
const HULL_SCAR_MIN_FACING = 0.5  # Cosine; glancing hits stretch along the beam up to 1/this
const HULL_SCAR_ROUND_STRETCH = 1.3  # Below this stretch a scar turns freely about its normal; above, it stays along the beam
const HULL_SCAR_COOL_TIME = 20.0  # s from the hit until the scar is cold char
const HULL_SCAR_LUMP = 0.12  # Bumps on a scar's dome, as a share of its size
const HULL_SCAR_CHUNK_BLOBS = 16  # Blobs merged into one chunk mesh (one draw call; a change rebuilds only its chunk)
# Slag (HullScars): lasting damage shows as small slag blobs on the scars that flare up again every
# few seconds, as if re-igniting (timings in hull_slag_material.tres). Scales with total scars.
const HULL_SLAG_MAX = 512  # Default per-ship slag cap (scaled with size_factor)
const HULL_SLAG_MAX_STEPS = [1024, 512, 256, 128]  # The Options button (Settings "max_hull_marks"; scars derive 2:1)
const HULL_SLAG_SCAR_FRACTION = 0.35  # Share of a ship's scars that carry flaring slag (damage-invariant)
const HULL_SLAG_PER_SCAR = 2  # At most this many slag blobs on one scar
const HULL_SLAG_LUMP = 0.25  # Bumps on a slag blob, as a share of its size
const HULL_SLAG_SIZE_SHARE = 0.38  # A slag blob's size as a share of its scar's
const HULL_SLAG_MIN_SIZE = 0.05  # m: smallest slag blob
const HULL_SLAG_MAX_SIZE = 0.25  # m: largest slag blob


# ==================================================================================================
# DAMAGE EFFECTS (looks: scenes/prefabs/effects/, assets/art/effects/)
# ==================================================================================================

# Engine exhausts (EngineExhaustSet): plume size relative to the exhaust cone models, by thrust,
# then scaled by speed (a share of the ship's top speed): short when slow, long and slim when fast,
# so a plume grows as a ship speeds up and shrinks as it slows down, even while braking hard.
const ENGINE_PLUME_BURN_LENGTH = 3.0  # A burning plume at least this long (scale of the exhaust scene), at the least thrust; its brightness tells how hard
const ENGINE_PLUME_MAX_LENGTH = 6.0
const ENGINE_PLUME_MIN_WIDTH = 0.5
const ENGINE_PLUME_MAX_WIDTH = 1.0
const ENGINE_PLUME_STANDSTILL_ALPHA = 0.3  # Plume brightness at no speed along its push, as a share of its brightness by thrust (never shorter: EngineExhaustSet)
const ENGINE_GLOW_STANDSTILL_SHARE = 0.3  # and its brightness above idle: a braking ship's exhaust fades as it stops
const ENGINE_PLUME_SPEED_STRETCH = 0.8  # At top speed the plume is this much longer (0.8: 1.8x)
const ENGINE_PLUME_SPEED_SLIM = 0.2  # and this much slimmer
const ENGINE_PLUME_SPEED_STEP = 0.02  # Speed share change that redraws the plume
const ENGINE_PLUME_AFTERBURNER_STRETCH = 0.6  # The afterburner lit: a full-thrust plume this much longer (0.6: 1.6x)
const ENGINE_GLOW_AFTERBURNER_BOOST = 0.3  # and this much brighter
const ENGINE_GLOW_IDLE = 0.12  # Exhaust brightness of an idle engine (1 = full burn)

# Laser hit flash and vapour.
# Every hit effect scales with absolute beam damage: a weak hit barely shows, a powerful one flashes
# hard and throws a big, fast vapour jet. Intensity = sqrt(damage / HIT_FX_REFERENCE_DAMAGE).
const HIT_FX_REFERENCE_DAMAGE = 6.0  # A hit of this damage shows at intensity 1
const HIT_FX_MAX_INTENSITY = 4.0
const HIT_FX_COOL_COLOR = Color(1.0, 0.45, 0.2)  # Flash colour of a weak hit
const HIT_FX_HOT_COLOR = Color(1.0, 0.95, 0.88)  # Flash colour at HIT_FX_HOT_INTENSITY and above
const HIT_FX_HOT_INTENSITY = 2.0
const HIT_FX_FLASH_DURATION = 0.15  # s
const HIT_FX_LIGHT_LIFT = 6.0  # m the light sits off the contact point toward the shooter, clear of the full-detail mesh
const HIT_FX_MAX_LIGHTS = 10  # Hits lighting their surroundings at once (GLES2: every light is another pass per object it touches)
const HIT_FX_LIFETIME = 1.5  # s
const HIT_FX_MAX_VAPOR_FACTOR = 1.5  # Vapour count and size grow with intensity up to this many times the authored ones
# Laser beams (LaserBeam): a faint line per shot from the shooter to where it landed, so it reads
# who is firing at whom (gameplay; lasers are otherwise invisible in vacuum). Hit-flash colour.
const LASER_BEAM_BRIGHTNESS = 0.5  # 0..1: visible gameplay cue
const LASER_BEAM_DURATION = 0.5  # s to fade out (a laser cycles about once a second)

# Fuel leaks: open where hits land.
const FUEL_LEAK_EVERY_DAMAGE = 20.0  # Hull damage that opens one more leak
const FUEL_LEAK_MAX_PER_SHIP = 3  # The oldest leak gives way beyond this
const FUEL_LEAK_DURATION = 25.0  # s until a leak has bled out
const FUEL_LEAK_THRUST = 400.0  # N at full pressure, opposite the jet, at the leak point (mostly turns the ship)

# Smoulder spots (HullSmoulder): every hit on a ship leaves one, sparking at first, then trailing
# embers until it goes out. Heat is the hit's intensity (sqrt(damage / HIT_FX_REFERENCE_DAMAGE)).
# Sizes and distances are for a fighter (apparent radius SMOULDER_REFERENCE_RADIUS) and scale with ship size.
const SMOULDER_REFERENCE_RADIUS = 12.0  # m
const SMOULDER_DURATION = 10.0  # s of smouldering per unit of heat after the last hit
const SMOULDER_MAX_HEAT = 2.5  # Reheats add up to this (so at most 25 s, 50 s on a wreck)
const SMOULDER_SPARK_TIME = 2.5  # s of sparks after each hit
const SMOULDER_MAX_PER_SHIP = 3  # The oldest spot gives way beyond this
const SMOULDER_MERGE_DISTANCE = 2.0  # m on a fighter (scaled with ship size); a hit this close to a spot reheats it instead of adding one
const EMBER_INSET_SHARE = 0.4  # Ember emitters (smoulder spots, damage trails) sit this share of the way from the hit point to the hull centre (hits land on the collision hull, outside the plating)
const SMOULDER_WRECK_FACTOR = 2.0  # Wrecks smoulder this much longer
const SMOULDER_MAX_SHOWN = 12  # Spots emitting at once
# Damage trails (DamageTrail): lasting, sparse ember trails on a hurt hull, one more per share of
# hull lost, until repaired. They start where the latest hit landed.
const DAMAGE_TRAIL_HULL_STEP = 0.25  # One trail per this share of hull lost (so 75% lost = 3)
const DAMAGE_TRAIL_MAX = 3  # Per ship
const DAMAGE_TRAIL_MAX_SHOWN = 12  # Trails emitting at once
# Rocks do not burn: a hit leaves a slow dust puff instead (RockDust).
const ROCK_DUST_MAX = 6  # Puffs at once

# Wreck explosion.
const EXPLOSION_REFERENCE_RADIUS = 12.0  # Apparent radius the explosion scene is authored for
const EXPLOSION_LIFETIME = 16.0  # s
const EXPLOSION_FLASH_DURATION = 0.6  # s
const EXPLOSION_MAX_LIGHTS = 1  # Explosions lighting their surroundings at once (GLES2: every light is another pass per object it touches)
# Dynamic lights (Settings "dynamic_lights", the Options button): how many hits and explosions may
# light their surroundings at once, [hits, explosions] by level. "all" is HIT_FX_MAX_LIGHTS and
# EXPLOSION_MAX_LIGHTS; fewer for slow devices (every light draws each object it touches again).
const DYNAMIC_LIGHTS_LEVELS = ["all", "few", "off"]
const DYNAMIC_LIGHTS_CAPS = {"all": [HIT_FX_MAX_LIGHTS, EXPLOSION_MAX_LIGHTS], "few": [3, 1], "off": [0, 0]}
const ENGINE_EXHAUST_MODES = ["all", "player", "off"]  # The Options button (Settings "engine_exhausts")
const HIT_EFFECTS_MODES = ["all", "player", "off"]  # The Options button (Settings "hit_effects")
const EXPLOSION_DRAG = 0.8  # Per second; the cloud centre slows a bit faster than a wreck (LINEAR_DRAG)
# Cloud puffs (spheres, fx_explosion_cloud.gdshader; colours in explosion_puff_material.tres), sizes
# for the authored ship radius: a fireball that swells fast, burns out to smoke, then thins away.
const EXPLOSION_PUFF_START_SIZE = 4.0  # Scale of the puff sphere (radius 1.25 m) at the start
const EXPLOSION_PUFF_END_SIZE = 36.0  # and by the end of EXPLOSION_LIFETIME
const EXPLOSION_PUFF_SPREAD = 12.0  # m the puffs drift apart from the centre
const EXPLOSION_PUFF_OPACITY = 0.95  # At the start
const EXPLOSION_PUFF_FADE_START = 0.1  # Share of the lifetime the smoke holds before it thins
const EXPLOSION_PUFF_MIN_OPACITY = 0.02  # A puff fainter than this is hidden (it still costs a full blended layer)
const EXPLOSION_PUFF_COOL_SHARE = 0.15  # Share of the lifetime over which the fire burns out to smoke


# ==================================================================================================
# VIEW DETAIL (ViewBand, ViewDetail; levels of detail: MeshLod, tools/generate_lods.py)
# ==================================================================================================

# One rule for everything that drops detail with distance: apparent size, in bands. An object's
# screen share is the part of the screen height its diameter covers, zoom included (a narrow field
# of view makes far objects large). Its band is the first whose share it reaches:
#   CLOSE >= 0.33, NEAR >= 0.12, MID >= 0.04, FAR >= 0.013, else DOT
# (about 245, 90, 30 and 10 px tall on a 743 px screen), with VIEW_BAND_HYSTERESIS so a band does
# not flicker at a threshold.
# - Hosts (ships, rocks) carry a ViewDetail that keeps their band. Everything on a host follows the
#   host's band: its levels of detail, scars, slag, smoulder, damage trails, hit lights, cables. So a
#   ship's model, scars and embers always change together.
# - Loose effects with no host to follow (rock dust) take a band from their own size (ViewBand.band_of).
# - Each *_MAX_BAND below is the last (most distant) band the thing still shows in.
const VIEW_CLOSE = 0
const VIEW_NEAR = 1
const VIEW_MID = 2
const VIEW_FAR = 3
const VIEW_DOT = 4
const VIEW_BAND_SHARES = [0.33, 0.12, 0.04, 0.006]  # Screen share to reach CLOSE, NEAR, MID, FAR
const VIEW_BAND_HYSTERESIS = 0.1  # Share of a threshold to pass beyond before switching back
# Levels of detail by band (CLOSE, NEAR, MID, FAR, DOT), clamped to the levels a model has.
const LOD_LEVEL_BY_BAND = [0, 0, 1, 2, 3]  # Low-poly models (ships): keep detail long
const LOD_LEVEL_BY_BAND_DENSE = [0, 1, 2, 3, 4]  # Dense meshes (rocks, tens of thousands of triangles): drop it early; a dot (under ~10 px) takes the LOD4 the dense rocks have (half of LOD3: 2.8k to 4.6k triangles)
const HULL_SCAR_MAX_BAND = VIEW_FAR  # Scars (1-3 m)
const HULL_SLAG_MAX_BAND = VIEW_FAR  # Slag stays visible wherever scars are visible
const SMOULDER_MAX_BAND = VIEW_FAR  # Smoulder spots emit
const DAMAGE_TRAIL_MAX_BAND = VIEW_FAR  # Damage trails emit
const HIT_FX_LIGHT_MAX_BAND = VIEW_FAR  # A hit lights its surroundings (the band of the body hit and of the light's own reach; still capped by HIT_FX_MAX_LIGHTS)
const TETHER_ROPE_SIM_MAX_BAND = VIEW_FAR  # A cable is simulated (band of the ship holding it); farther, drawn straight
const TETHER_ROPE_STYLES = ["complex", "simple"]  # The Options button (Settings "tether_rope"): complex simulates near cables (TetherRope); simple draws every cable as a straight line
const ROCK_DUST_MAX_BAND = VIEW_FAR  # A dust puff shows (its own size, ROCK_DUST_RADIUS)
const ROCK_DUST_RADIUS = 8.0  # m: a dust puff's rough extent, for its band


# ==================================================================================================
# AI AND NPC POPULATION
# ==================================================================================================

const AI_PATROL_RADIUS: float = 1000.0  # m
const AI_PATROL_ARRIVAL_DISTANCE = 50.0  # m
# Predator rule: desire = advantage * clamp(gain / AI_GAIN_REFERENCE, AI_GAIN_FACTOR_MIN, AI_GAIN_FACTOR_MAX),
# where advantage = (own time to die) / (time to kill the target) from current hulls and laser DPS,
# and gain = the target's salvage + cargo value. Engage at desire >= AI_ENGAGE_DESIRE, keep
# fighting while >= AI_DISENGAGE_DESIRE, otherwise break off and flee.
const AI_GAIN_REFERENCE = 200.0  # WP; a target worth this counts as gain factor 1
const AI_GAIN_FACTOR_MIN = 0.25
const AI_GAIN_FACTOR_MAX = 4.0
const AI_ENGAGE_DESIRE = 1.0
const AI_DISENGAGE_DESIRE = 0.8  # Below the engage level, so a fight does not flip-flop
const AI_FLEE_DISTANCE = 6000.0  # m from the threat at which a fleeing ship resumes patrol
# Runners (see ShipControllerAI): a ship moving away from its pursuer at over RUNNER_SPEED_SHARE of
# its top speed is running. The pursuer goes on only while (runner's time to safety) / (its own time
# to get the runner in reach) * PURSUIT >= 1, and lets one go that has not hit it for
# RETURN_FIRE_WINDOW s with chance MERCY; a ship let go is left alone for SPARE_TIME s unless it
# shoots. A runner shoots back with chance RETURN_FIRE (rolled per flight). Defaults for NPCs
# without behaviour genes (the evolving genes start from the same).
const AI_PURSUIT = 1.0
const AI_MERCY = 0.5
const AI_RETURN_FIRE = 0.5
const AI_RUNNER_SPEED_SHARE = 0.5
# Cruising: an NPC patrolling, or heading home in no hurry (hull above AI_CRUISE_MIN_HULL), flies at
# most a share of its top speed, its own between these (picked once a life); fights, flights,
# chases, salvage and escorting are flown flat out (NavigationSystem.cruise_speed, MOVE_TO).
const AI_CRUISE_SPEED_SHARE = [0.45, 0.65]
const AI_CRUISE_MIN_HULL = 0.5  # Share of its hull below which it heads home flat out
const AI_RETURN_FIRE_WINDOW = 4.0  # s
const AI_SPARE_TIME = 60.0  # s
# Desperation (Agent.get_desperation): 1 - wallet / (the ship's value * DESPERATION_COMFORT), 0..1.
# A broke pilot takes worse odds: engage and break-off levels * (1 - DESPERATION_NERVE * d); it
# spares less (mercy * (1 - d)), chases harder (pursuit * (1 + d)), shoots back more (return fire
# toward 1 by d) and runs home later (retreat hull * (1 - d)). NPCs that do not evolve start with a
# random wallet of up to WALLET_MAX_SHARE of their ship's value; evolving pilots, see EVO_PILOT_STAKE_SHARE.
const AI_DESPERATION_COMFORT = 1.0
const AI_HAUL_SHARE = 0.25  # An NPC goes home to sell once its hold is worth this share of its ship; a prospector once its hold is this share full (behaviour gene "haul")
const AI_DESPERATION_NERVE = 0.5
const AI_WALLET_MAX_SHARE = 2.0
# Charging (kinetic lance; ShipControllerAI, command_charge): a lance counts in a ship's damage per second
# as one throw at its top speed plus LANCE_LAUNCH_SPEED per CHARGE_PASS_TIME s (or per reload, if
# longer). An NPC charges while its top speed is at least LANCE_CATCH_SPEED and it has lances left.
const AI_CHARGE_PASS_TIME = 10.0  # s between strikes: run-up, turn and charge
# Whether a charge pays (Agent.charge_outlook; ShipControllerAI.charge_worth): the hull it can expect to
# lose on the way in (the damage per second that can bear: the target's, and that of its side within
# their reach of it, a ship busy with another counted at DISTRACTED_SHARE (CombatAssessment.fire_on);
# times HIT_SHARE for the angled approach (0.25: era 64's charges that threw lost 0.43 of the hull
# predicted at 0.5),
# over the time from the side's reach to release range, plus TURN_EXPOSURE s round for the next
# pass) against what its throws would do (less MISS_SHARE). An NPC charges only while that loss keeps
# it above its retreat level, or when a throw would finish the target (and not it); it weighs it
# again between passes, and may break off a charge until NO_RETURN m from the target. A lancer with
# no other weapon on the target hangs back, HOLD_OFF times the side's reach away.
const AI_CHARGE_HIT_SHARE = 0.18
const AI_CHARGE_TURN_EXPOSURE = 4.0  # s
const AI_CHARGE_MISS_SHARE = 0.2
const AI_CHARGE_BREAK_MARGIN = 1.5  # A charge under way is broken off once its loss is this many times what the ship can spare (no on-off at the line)
const AI_CHARGE_DISTRACTED_SHARE = 0.3  # Of a busy ship's fire (shooting another: a ward, its own fight), what counts against a charge
const AI_CHARGE_OUTRUN_WAIT = 8.0  # s a lancer holds off a ship that outran its charge, unless it turns to come at it
const AI_CHARGE_NO_RETURN = 300.0  # m
const AI_CHARGE_HOLD_OFF = 1.2
const AI_TEAM_RADIUS = 3000.0  # m: friends this near a ship count on its side of a fight (CombatAssessment.side_of)
const AI_ASSIST_RADIUS = 4000.0  # m: an NPC this near a friend under fire considers going to help
const AI_ENEMY_DESIRE_FACTOR = 1.5
# Seeing first (sensor boosters, quiet hulls): a target that cannot see this ship is a first
# strike, AI_UNSEEN_DESIRE_FACTOR times as tempting; an enemy it sees but that cannot see it, under
# AI_AVOID_SHARE of the fight it would take on, it keeps clear of while it can ("avoided").
const AI_UNSEEN_DESIRE_FACTOR = 1.3
const AI_AVOID_SHARE = 0.5
const AI_AFTERBURNER_RESERVE = 0.3  # Share of its power an NPC keeps for its weapons (it burns on past it only to run)
const AI_AFTERBURNER_CLOSE_FACTOR = 2.0  # Burns to close in from beyond this many times its fighting range
# Tactics the parts open up; every ship follows them, its fit decides how often they apply.
# Stalking: closing on a target that cannot see it, a ship throttles down by its quiet gene (no
# afterburner) until it is within its fighting range, so the first shot is its own.
# Running dark: a runner out of its pursuer's reach (AI_DARK_REACH_MARGIN times it) that would drop
# off the pursuer's sensors coasting quiet holds fire and throttles down by its quiet gene, the
# afterburner out; back in reach, it burns again. A pursuer that loses sight of a ship that shot it
# chases on for AI_LOST_CONTACT_GRACE s after the last hit, then gives up.
const AI_DARK_REACH_MARGIN = 1.1
const AI_LOST_CONTACT_GRACE = 10.0  # s
# Covering: a ship going to help a friend under fire whose hull is AI_COVER_HULL_RATIO times the
# friend's or more (hull plating) wants that fight its hull share more (at most AI_COVER_MAX times),
# and presses in to AI_COVER_RANGE_SHARE of its fighting range to draw the attacker's fire.
const AI_COVER_HULL_RATIO = 1.25
const AI_COVER_MAX = 2.0
const AI_COVER_RANGE_SHARE = 0.6
const AI_SALVAGE_SEARCH_RANGE = 6000.0  # m; wrecks further than this are not worth the trip
const AI_MINER_SALVAGE_RANGE = 1500.0  # m; a prospector strips only wrecks this near: it is out to mine, not to scavenge
const AI_MINE_SEARCH_RANGE = 6000.0  # m; rocks further than this are not worth the trip
const AI_MINE_HEAT_WEIGHT = 1.0  # A rock seems (1 + caution * this * beacon heat) times further (ShipControllerAI _rock_danger)
const AI_MINE_PICKET_PULL = 0.7  # and this times as far near its own faction's picket (era 57: prospectors died in 35% of lives)
const AI_MINE_GIVE_UP = 120.0  # s on one rock without a chunk before it tries another
const AI_SALVAGE_GIVE_UP = 90.0  # s on one wreck, chunk or loose lance without getting anything off it before it gives that up
const AI_DEPART_ARRIVAL_DISTANCE = 300.0  # m from its spawn point at which a hauler leaves the sector

# NPCs hesitate like people: a decision the rule calls for (engage, break off, answer being shot)
# is taken after a delay, then re-checked. Delay = lerp(SLOW, FAST, skill)
# * (1 + AMBIGUITY_WEIGHT * how close the call is) * random(1 +- RANDOMNESS).
const AI_DECISION_DELAY_SLOW = 3.0  # s for a novice (skill 0)
const AI_DECISION_DELAY_FAST = 0.3  # s for a veteran (skill 1)
const AI_DECISION_AMBIGUITY_WEIGHT = 1.0  # A coin-flip situation takes up to this much longer again
const AI_DECISION_RANDOMNESS = 0.4

# Pilot levels (PilotLevel): every NPC in play flies with one. A faction's havens spawn pilots first,
# by its pilot_shares (PILOT_LEVEL_SHARES if it has none), and their hulls after (FactionRoster):
# level i flies hulls up to PRESET_WEIGHT_CLASSES[i] (a rookie only light ones, an ace any), its own
# class PILOT_OWN_CLASS_SHARE of the time, a lighter one otherwise. The level sets how fast it decides
# (its skill, from PILOT_LEVEL_SKILL) and how often it reads an opponent right (PILOT_LEVEL_JUDGEMENT);
# otherwise it misreads that one for PILOT_MISREAD_TIME s, seeing it PILOT_MISREAD_FACTOR times weaker
# or stronger than it is: it picks a fight it loses, or runs from one it would win. Then it reads it
# again, by the same chance. Evolution's own runs fly no levels: every ship judges right there.
const PILOT_LEVELS = ["ROOKIE", "REGULAR", "VETERAN", "ACE"]
const PILOT_LEVEL_SHARES = [0.35, 0.35, 0.2, 0.1]  # A faction without pilot_shares
const PILOT_OWN_CLASS_SHARE = 0.7  # A pilot flies the heaviest class its level allows this often, a lighter one otherwise
const PILOT_LEVEL_SKILL = [[0.3, 0.45], [0.45, 0.6], [0.6, 0.75], [0.75, 0.9]]
const PILOT_LEVEL_JUDGEMENT = [0.55, 0.75, 0.9, 0.97]  # Chance of reading an opponent right
const PILOT_MISREAD_FACTOR = [1.6, 3.0]  # A misread opponent seems this many times (range) weaker or stronger
const PILOT_MISREAD_TIME = 120.0  # s before it reads that opponent again

# Factions: one FactionTemplate each in FACTIONS_DIR (who is at war with whom, standing, wages,
# looks, pilots and ship families), read as TemplateDatabase.factions.
const FACTIONS_DIR = "res://database/factions/"

# Standing (Standing): the player's name with each faction, -1 to 1, as in Freelancer.
const STANDING_HOSTILE = -0.6  # At or below: its ships attack the player on sight, its stations refuse docking
const STANDING_FRIENDLY = 0.6  # At or above: friendly (shown; prices are best)
const STANDING_ATTACK = 0.03  # Lost with a ship's faction the first time the player hits that ship
const STANDING_KILL = 0.12  # Lost with a ship's faction when the player kills it
const STANDING_KILL_ENEMY = 0.04  # Gained with each faction at war with the victim's (either side's enemies naming the other)
const STANDING_ATTACK_ENEMY = 0.01  # Gained with each of those the first time the player hits the ship
const STANDING_TRADE_MAX = 0.45  # Trade standing soft cap (below STANDING_FRIENDLY = 0.6)
const STANDING_TRADE_PER_1000_WP = 0.015  # Standing gained per 1000 WP of cargo sold at a faction's station
const STANDING_ESCORT_PER_1000_WP = 0.04  # Standing gained with ward's faction per 1000 WP escort payout
const STANDING_PATROL_PER_HOUR = 0.05  # Standing gained per hour of patrol wages collected
const STANDING_BOUNTY_PER_1000_WP = 0.03  # Standing gained with posting faction per 1000 WP bounty claimed (capped at 0.10/kill)

# Bounties (Bounty): shares of the ship's value (Agent.get_value).
const BOUNTY_WAR_SHARE = 0.35  # Paid by a faction for a ship of a faction it is at war with
const BOUNTY_POST_SHARE = 0.15  # Posted by a faction on whoever kills one of its ships, per kill
const BOUNTY_HUNT_SHARE = 0.25  # Ships go after a ship carrying a claimable posting worth this much of their own value
const BOUNTY_BROKER_FEE = 1.25  # Multiplier when paying off a bounty via an open-haven or grey-market broker
const BOUNTY_AMNESTY_STANDING = -0.55  # Standing floor restored when paying off a hostile faction's bounty (just above STANDING_HOSTILE)
const BOUNTY_INTEL_TTL = 300.0  # s before a faction's last-seen sighting of a wanted ship expires
const BOUNTY_STATION_SENSOR_STRENGTH = 1.5  # Passive sensor strength of a dockable station for bounty sightings
const CHOICE_BOUNTY_LEAD = 4.0  # BeaconNetwork interest bonus for a fresh faction-reported bounty sighting

# Fuel (Fuel): a jump burns ceil(ship mass / FUEL_MASS_PER_UNIT) units from the hold.
const FUEL_COMMODITY = "commodity_fuel"
const FUEL_MASS_PER_UNIT = 2500.0  # kg
const FUEL_STARTING_UNITS = 6  # In the hold of a new game's ship and of the ship given after a loss

# Mining (Asteroid, OreChunk, LanceController): a composite act. A lance thrown into a rock at strike
# speed breaks damage / MINING_DAMAGE_PER_UNIT units of its deposit (at most MINING_CHUNK_MAX, and
# what is left) off its face, in 1 to MINING_PIECES_MAX pieces; the lance stays in the rock (a
# LooseLance, harpooned out). Each piece is crusted: laser fire burns the crust off (MINING_CRUST_HP)
# and bares the ore, a metal lump unlike the rock, glowing hot, that cools in MINING_COOL_TIME s;
# cooled, a harpoon tows it and strips it like a wreck.
const MINING_DAMAGE_PER_UNIT = 9.0  # Lance damage per unit broken out (15 before the lance's damage went to 0.6x: the same ore per strike)
const MINING_CHUNK_MAX = 12  # Units broken out by one strike
const MINING_PIECES_MAX = 3
const MINING_PIECE_SPREAD = 30.0  # Degrees the pieces fan out off the face
const MINING_CRUST_HP = 40.0  # Laser damage to burn a piece's crust off
const MINING_COOL_TIME = 15.0  # s the bared slag glows before a harpoon can take it
const MINING_ORE_PER_METRE = 1.0  # A rock's deposit: units per metre of its radius
const MINING_REGROW_TIME = 14400.0  # s of world time in which a worked-out rock grows all its ore back (Asteroid.get_deposit): slow, so miners move on to other fields (was 1800)
const MINING_REGROW_TIME_DERELICT = 28800.0  # s: the same for a derelict's debris (Asteroid.chunk_derelict), slower still
const MINING_CHUNK_SPEED = 8.0  # m/s the chunk drifts off the rock's face
const MINING_CHUNK_BASE_MASS = 100.0  # kg of rock round the deposit in a chunk
const MINING_CHUNK_RADIUS = 0.75  # m for a one-unit chunk (grows as the cube root of its units)
const MINING_CHUNK_MODELS = [  # Low-poly rocks: the lightest rock models' last LOD (about 380 triangles; the content test holds them under MINING_CHUNK_TRIANGLES_MAX)
	"res://assets/models/rocks/lod/rock_02_3k_LOD3.glb", "res://assets/models/rocks/lod/rock_04_3k_LOD3.glb",
]
const MINING_CHUNK_TRIANGLES_MAX = 400
const ORE_CHUNK_MAX = 128  # Chunks adrift at once (each a body, a bracket and a draw call). A strike past it breaks fewer, bigger pieces; with none left to give, the oldest chunk no one holds goes (OreChunk.make_room)
const MINING_SLAG_COLOR = Color(1.0, 0.45, 0.15, 1.0)  # Hot slag's glow, fading as it cools
const MINING_DEPOSIT = "commodity_ore"  # What rocks hold

# Megastructures (Megastructure): clusters of remnants left by successive builders, one layer each,
# in plain geometric shapes for now (to judge scale by eye). Per layer: its material,
# how many pieces, their size (m, longest side), how far out from the cluster's
# middle (times the first layer's size; 0: at the middle), and whether its pieces are mined (for what,
# units per metre of radius).
const MEGASTRUCTURE_LAYERS = [
	{"name": "Ancient remnant", "material": "res://assets/art/materials_generic/mega_ancient.tres",
		"count": [1, 2], "size": [1500.0, 4000.0], "spread": [0.0, 0.3], "mineable": false},
	{"name": "Old structure", "material": "res://assets/art/materials_generic/mega_middle.tres",
		"count": [5, 9], "size": [150.0, 600.0], "spread": [0.4, 0.7], "mineable": false},
	{"name": "Derelict debris", "material": "res://assets/art/materials_generic/mega_recent.tres",
		"count": [14, 22], "size": [15.0, 80.0], "spread": [0.8, 1.6], "mineable": true,
		"deposit_id": "commodity_relic", "deposit_per_metre": 0.15},
]
const MEGASTRUCTURE_SHAPES = ["box", "cylinder", "sphere", "prism", "capsule"]

# Off-screen resolution (Offscreen): ships far from the player are not flown but resolved by rule.
const OFFSCREEN_RADIUS = 12000.0  # m from the player past which a ship is resolved off-screen
const OFFSCREEN_FULL_RADIUS = 10000.0  # m within which it is flown again (the gap stops flicker)
const OFFSCREEN_AVOID_GAIN = 2.0  # How hard an off-screen ship turns from the obstacle push (NavigationSystem.compute_avoidance)
const OFFSCREEN_SPEED_SHARE = 0.6  # Of its top speed it moves at (to be fitted to flown runs)
const OFFSCREEN_ENGAGE_RANGE = 1500.0  # m at which an off-screen fight is resolved
const OFFSCREEN_HIT_SHARE = 0.35  # Of its damage per second that lands (to be fitted to flown fights)
const OFFSCREEN_MINE_RANGE = 1000.0  # m off a rock's surface a prospector works from
const OFFSCREEN_ORE_PER_SECOND = 0.1  # Units a prospector gets off a rock (to be fitted to flown mining)
const OFFSCREEN_PATROL_RADIUS = 1500.0  # m from the middle of its patrol it keeps within

# Threat ring (HUD ThreatRing): arrows round the screen's middle toward hostile ships out of sight.
const THREAT_RANGE = 15000.0  # m; detected hostiles further than this are not shown
const THREAT_RING_RADIUS_SHARE = 0.25  # Ring radius, of the screen's shorter side
const THREAT_ARROW_SIZE = [28.0, 56.0]  # px, far to near
const THREAT_COLOR = Color(1.0, 0.36, 0.12, 1.0)  # Red-orange, as hostile brackets
const PARTNER_ARROW_SIZE = 22.0  # px: a ship in an interaction with the player (Interactions) off the screen, a smaller arrow in its side's colour
const PARTNER_ARROW_ALPHA = 0.55  # and dimmer, so it does not clutter the ring
# Damage indicator (HUD DamageIndicator): center-ring directional arc on hit, full-ring pulse on hazards.
const DAMAGE_INDICATOR_RADIUS_SHARE = 0.22  # Ring radius, of the screen's shorter side (just inside THREAT_RING_RADIUS_SHARE)
const DAMAGE_INDICATOR_FADE_TIME = 0.55  # s to fade from full intensity to 0
const DAMAGE_INDICATOR_MIN_INTENSITY = 0.35  # Minimum flash intensity so light hits stay readable
const DAMAGE_INDICATOR_SCALE = 4.0  # Damage/hull_max multiplier reaching full intensity (25% hull = 1.0)
const DAMAGE_INDICATOR_ARC_DEG = 56.0  # Angular sweep (deg) of a directional hit arc
const DAMAGE_INDICATOR_WIDTH = 10.0  # Base arc thickness (px) at full intensity
const DAMAGE_INDICATOR_COLOR = Color(1.0, 0.18, 0.12, 0.92)
const HUD_RADIO_LINES = 2  # Radio lines the top strip shows
const HUD_RADIO_ALPHA = 0.5  # The top strip's radio, dimmer than the rest
const HUD_RADIO_FADE = 20.0  # s a radio line stays on the top strip, fading over its last quarter
const HUD_MARK_DISTANCES = 3  # The nearest this many hostiles show their distance by their mark
const HUD_SIGNATURE_ALPHA = [0.4, 1.0]  # The top strip's signature: this opaque while quiet, to this at its loudest
const THREAT_NOTICE_COOLDOWN = 30.0  # s before the same ship is announced again (seen, or seeing the player)
const THREAT_COMBAT_HOLD = 12.0  # s the "combat" level (and its music) lasts after the last hostile that saw the player, or the last hit

# Traffic (Traffic): persistent NPCs travelling the sector graph, the population besides the evolving NPCs.
# Who travels: each faction's `traffic` (database/factions/).
const TRAFFIC_DWELL_TIME = [240.0, 720.0]  # s of world time a traveller stays in a sector
const TRAFFIC_TRANSIT_TIME = 60.0  # s between leaving a sector and arriving in the next
const TRAFFIC_REPLACE_TIME = 600.0  # s before a lost traveller's place is filled again
const TRAFFIC_FUEL_JUMPS = 4  # Fuel bought at hubs: this many jumps' worth
const TRAFFIC_START_BANK = 2000.0  # WP a new traveller has
const TRAFFIC_ARRIVAL_SCATTER = 3000.0  # m round its jump shell point a traveller comes in at: never on top of another
const TRAFFIC_ARRIVAL_GAP = 20.0  # s of world time between two travellers coming into the player's sector: a stream, not a pile
const TRAFFIC_WORK_SEARCH = 40000.0  # m from the entry point a prospector looks for something to mine
const TRAFFIC_HUB_WEIGHT = 1.5  # LocationTemplate.traffic_weight >= this: a hub where travellers sell cargo, refuel and repair
const TRAFFIC_HOTSPOT_HAVEN_CLEAR = 10000.0  # m past a field's edge: a territorial haven (a xenohive) this near makes it no traveller's hotspot
const SECTOR_SNAPSHOT_WRECK_TTL = 1800.0  # s of world time before a saved wreck decays away while the player is out of the sector
const SECTOR_SNAPSHOT_SCATTER_AFTER = 180.0  # s away before undocked haven ships are repositioned near patrol instead of frozen in place

# Prices (Market): physics value * (1 + the station's markup) * (1 -+ standing share).
const PRICE_MARKUP_MAX = 0.5  # A station's markup is rolled in 0..this
const PRICE_MARKUP_PERIOD = [1440.0, 2160.0]  # s of world time a markup holds before it is rolled again
const PRICE_STANDING_SHARE = 0.1  # Standing 1 buys this much cheaper and sells this much dearer; -1 the reverse
const PRICE_CARGO_SELL_SHARE = 0.8  # What a station pays for cargo, of what it charges (under (1-S)/(1+S): no round trip pays)
const PRICE_BUYBACK_SHARE = 0.7  # Fraction of station buy price offered when selling back a commodity the station sells (never profitable)
const PRICE_PART_SELL_SHARE = 0.5  # and for parts and a traded-in hull

# Wrecks pile up in a long fight: past this many, the oldest stripped ones are removed.
const WRECK_LOOTED_CAP: int = 6
const WRECK_MAX: int = 64  # Past this, the oldest are removed even with salvage left
const WRECK_LOD_LEVELS = [0, 1, 2, 3]


# ==================================================================================================
# SHIP AND PART LAWS (ShipLaws)
# ==================================================================================================

# Every ship and part stat follows from a few physical quantities (masses, a laser's shot energy)
# by power laws: amount = REF_AMOUNT * (quantity / REF_QUANTITY) ^ EXPONENT. Exponents under 1:
# returns diminish, so piling up one stat never pays and the best designs sit somewhere in the
# middle. The reference points are the reference ship and the Ablative Laser: their genes give
# their old numbers. A ship's own subsystems follow the same laws as the modules that add to them.
# Laws as [reference mass kg, amount at that mass, exponent].
const LAW_HULL = [3300.0, 120.0, 0.8]  # Structure or plating mass -> hull points
const LAW_THRUST = [1200.0, 450000.0, 0.9]  # Engine or thruster mass -> N
const LAW_REGEN = [600.0, 10.0, 0.9]  # Reactor or power cell mass -> power per second
const LAW_CAPACITY = [300.0, 100.0, 1.0]  # Capacitor mass -> power stored
const LAW_HOLD = [600.0, 20.0, 1.0]  # Hold mass -> cargo units

# Ships: size factor s = mass / LAW_SHIP_REF_MASS; length grows as s^(1/3), surface as s^(2/3).
# The mass splits into structure, engines, reactor, capacitor and hold by the ship's shares.
const LAW_SHIP_REF_MASS = 6000.0  # kg (the reference ship)
const LAW_SHIP_SIZE_MIN = 0.2
const LAW_SHIP_SIZE_MAX = 32.0  # 192 t: sub-capitals (PRESET_WEIGHT_CLASSES)
const LAW_SUPERHEAVY_SIZE_MAX = 6.0  # Size cap for families without sub-capitals (raider, scavenger)
const LAW_SHIP_SHARES = {"structure": 0.55, "engine": 0.2, "reactor": 0.1, "capacitor": 0.05, "hold": 0.1}  # The reference ship's
const LAW_SHIP_SHARE_MIN = {"structure": 0.2, "engine": 0.03, "reactor": 0.02, "capacitor": 0.01, "hold": 0.0}
const LAW_SHIP_RADIUS = 12.0  # m apparent radius at s = 1, times length
const LAW_SHIP_INTERACTION_RADIUS = 15.0  # m at s = 1, times length
const LAW_SHIP_SIGNATURE = 1500.0  # m at s = 1, times length (cross-section seen edge-on)
const LAW_TORQUE_PER_THRUST = 1.11  # N*m of turning torque per N of engine thrust at s = 1, times length (lever)
const LAW_TOOL_SLOTS = 2.0  # Hardpoints at s = 1, times surface (rounded, at least 1)
const LAW_MODULE_SLOTS = 2.0  # Module bays at s = 1, times s^(1/2) (rounded, at least LAW_MIN_MODULE_SLOTS)
const LAW_TOOL_SLOT_COST = 2.0  # Slot budget cost of one weapon hardpoint in module-slot units (1 weapon = 2 module bays)
const LAW_MIN_MODULE_SLOTS = 2  # Minimum module bays on any hull
const LAW_MAX_TOOL_SLOTS = 10  # Hardpoints per ship, at most
const LAW_MAX_MODULE_SLOTS = 10  # Module bays per ship, at most
const LAW_BASE_SENSOR_STRENGTH = 2.5  # Baseline sensor strength multiplier for all bare hulls
# A hull's hardpoints and module bays are all of one size, its weight class's (ShipLaws.weight_class):
# a part fits a slot of its size or larger. Parts are small, medium or large as they are light, medium
# or heavy (PartCatalog; a tool's mount size follows its mass, LAW_MOUNT_*_MASS, and the catalogue's
# masses are set so the two agree: test_part_catalog).
const LAW_SLOT_SIZES = {"light": "small", "medium": "medium", "heavy": "large", "superheavy": "large", "subcapital": "large"}
# Values: hulls and parts are priced (LAW_*_VALUE*) so that trading in Elace earns about a hull's
# value an hour, as patrol wages do (PATROL_WAGE_SHARE_PER_HOUR); commodities keep their own values.
# 8x the first laws' (2026-11-13: a hull paid for itself in minutes of trading).
const LAW_SHIP_VALUE_PER_KG = 8.0 / 6.0  # WP
const LAW_SCRAP_PER_KG = 1.0 / 180.0  # Salvage units of scrap in a wreck, per kg of ship
const LAW_TECH_PER_KG = 1.0 / 120.0  # and of tech, per kg of engines and reactor

# Lasers: shot energy E (power spent per cycle) and mass m (aperture, cooling).
#   damage = DAMAGE * (E/E0)^a, optimal = RANGE * (m/m0)^b * (E/E0)^c, tracking = TRACKING * (m/m0)^d,
#   cycle = CYCLE * (E/E0) / (m/m0)^k (the heat of a shot leaves through the cooling train).
const LAW_LASER_REF_MASS = 300.0  # kg
const LAW_LASER_REF_ENERGY = 5.0
const LAW_LASER_DAMAGE = [6.0, 0.8]  # [at E0, exponent of E]
const LAW_LASER_RANGE = [1000.0, 1.0 / 3.0, 0.25]  # [m at m0 and E0, exponent of m, of E]
const LAW_LASER_FALLOFF_SHARE = 0.25  # Falloff as a share of optimal range
const LAW_LASER_TRACKING = [0.1, -0.5]  # [rad/s at m0, exponent of m]: heavier turrets swing slower
const LAW_LASER_CYCLE = [1.0, 0.5]  # [s at m0 and E0, exponent k of m the cooling grows with]
const LAW_LASER_CYCLE_RANGE = [0.25, 8.0]  # s
const LAW_MOUNT_MEDIUM_MASS = 400.0  # kg from which a tool (a laser; a cannon with its magazine, a rack with its rounds) needs a medium hardpoint
const LAW_MOUNT_LARGE_MASS = 1000.0  # and a large one
const LAW_LASER_VALUE = [1.6, 64.0]  # WP per kg, per unit of shot energy
const LAW_PART_VALUE_PER_KG = 2.0  # WP for modules

# Gene bounds (the laws hold anywhere; these keep the search in sensible ranges).
const LAW_LASER_MASS_RANGE = [50.0, 4000.0]
const LAW_LASER_ENERGY_RANGE = [0.5, 60.0]
const LAW_MODULE_MASS_RANGE = [50.0, 5000.0]
# Modules that do more than add a stat (ShipLaws.module_stats, ShipFit, Agent):
# Sensor booster: sees farther (sensor strength, LAW_BASE_SENSOR_STRENGTH for a bare hull, multiplies every detection range).
const LAW_SENSOR = [250.0, 1.25, 0.5]  # Module mass -> sensor strength added (+50% at 250 kg against 2.5 baseline)
# Thermal shroud (stealth): cuts the ship's signature by a share that scales with shroud mass
# against the hull's mass: LAW_SHROUD_SHARE at LAW_SHROUD_REF_SHARE of the hull's mass, as the
# square root, at most LAW_SHROUD_MAX. Active: draws LAW_SHROUD_POWER_PER_KG power/s per kg.
const LAW_SHROUD_SHARE = 0.35
const LAW_SHROUD_REF_SHARE = 0.05
const LAW_SHROUD_MAX = 0.60
const LAW_SHROUD_POWER_PER_KG = 0.004
# RCS Thrusters: boosts angular thrust (turning torque).
const LAW_RCS = [200.0, 250000.0, 0.9]  # Module mass -> angular thrust N*m
# Fire Control: boosts laser & cannon optimal/max range, laser tracking, and cannon aim window.
const LAW_FIRE_CONTROL = [250.0, 0.25, 0.5]  # Module mass -> fire control bonus share (+25% at 250 kg)
# Field Repairer: consumes repair kits (rearm_utility) to patch hull and seal fuel leaks in flight.
const LAW_REPAIRER = [300.0, 5.0, 0.8]  # Module mass -> HP/s repaired
const LAW_REPAIRER_POWER_PER_HP = 0.8  # Power spent per HP repaired
const LAW_REPAIRER_KIT_MASS = 75.0  # kg per repair kit
const LAW_REPAIRER_HP_PER_KIT = 40.0  # Hull points repaired per kit
const LAW_REPAIRER_KIT_VALUE = 100  # WP per repair kit at a station
const REPAIRER_MIN_POWER_SHARE = 0.25  # Only repairs while capacitor is above this share of power_max
# Lance Accelerator (passive-powered): boosts lance throw speed and reload rate at continuous reactor draw.
const LAW_LANCE_ACCEL = [300.0, 0.5, 0.5]  # Module mass -> lance speed & reload bonus share
const LAW_LANCE_ACCEL_POWER_PER_KG = 0.005  # Continuous reactor draw per kg
const LAW_LANCE_ACCEL_RANGE_MULT = 3.0  # Multiplier on lance_accel for throw release range
# Passive Thruster module: stronger than hull engines and quieter burn.
const LAW_THRUSTER_MODULE_FACTOR = 1.35  # Linear thrust bonus over hull engine law
const LAW_THRUSTER_QUIET = [400.0, 0.25, 0.5]  # Module mass -> engine signature reduction share
const LAW_THRUSTER_QUIET_MAX = 0.45
# Point Defense Autocannon: automatically intercepts incoming missiles at short range using ammo.
const LAW_PD_DAMAGE = [250.0, 8.0, 0.8]  # Module mass -> damage per shot against missiles
const LAW_PD_AMMO_SHARE = 0.24  # Share of PD turret module mass devoted to magazine rounds
const LAW_PD_ROUND_MASS = 1.0  # kg per PD autocannon round
const LAW_PD_ROUND_VALUE = 2  # WP per PD autocannon round at a station
const PD_TURRET_RANGE = 600.0  # m
const PD_TURRET_CYCLE = 0.35  # s
const PD_TURRET_POWER = 3.0  # Power per shot
const PD_TURRET_TRACKING = 1.8  # rad/s angular velocity reference for PD hit quality
# Active Scanner (universal small tool).
const SCANNER_SENSOR_MULT = 2.5  # Sensor multiplier while Active Scanner is on
# Salvage Winch: boosts harpoon range, reel speed, and strip speed.
const LAW_WINCH = [250.0, 0.35, 0.5]  # Module mass -> winch bonus share (+35% at 250 kg)
const MODULE_STACK_DECAY = 0.6  # Each additional stacked utility module contributes this share of the previous one (1.0, 0.6, 0.36...)
const MODULE_STACK_PENALTY_STATS = ["sensor_strength", "shroud_mass", "fire_control", "winch_bonus", "lance_accel", "engine_quiet"]
# Decoy launcher: a charge per LAW_DECOY_CHARGE_MASS kg. A missile coming at the ship within
# DECOY_TRIGGER_TIME s of impact draws a decoy (one each); DECOY_SEDUCE_CHANCE of them take the missile
# off after the flare, which drifts off at DECOY_EJECT_SPEED and burns DECOY_LIFETIME s. Refilled at a
# base for LAW_DECOY_VALUE WP each.
const LAW_DECOY_CHARGE_MASS = 25.0
const LAW_DECOY_VALUE = 120
const DECOY_TRIGGER_TIME = 2.5
const DECOY_SEDUCE_CHANCE = 0.85  # 0.7 lagged (-0.39 fitness over era 45, against dominant missiles)
const DECOY_EJECT_SPEED = 80.0
const DECOY_LIFETIME = 5.0
const DECOY_BURST_DISTANCE = 25.0  # m: a missile this near its decoy bursts on it
const DECOY_COLOR = Color(1.0, 0.85, 0.5)
const DECOY_MODEL_RADIUS = 1.5  # m
# Afterburner: while lit, extra thrust LAW_AFTERBURNER_FACTOR times a thruster of its mass gives, at
# LAW_AFTERBURNER_POWER_PER_KN power a second per kN in use (none while coasting), and a hot plume
# (SIG_AFTERBURNER at full thrust). Goes out when power runs short.
const LAW_AFTERBURNER_FACTOR = 3.0
const LAW_AFTERBURNER_POWER_PER_KN = 0.03
const SIG_AFTERBURNER = 3000.0

# Kinetic lance (module "lance"): a seat that strikes like a hammer, and a quiver of lances (nails)
# fixed on the hull. An armed lance strikes a ship its tip meets at a closing speed along the lance
# of at least LANCE_MIN_SPEED, within LANCE_GLANCE_ANGLE of square-on; otherwise it glances off. A
# strike leaves the lance in the target; the next slides into the seat after the reload time.
# Genes: lance (nail) mass m and count n.
#   damage = DAMAGE * (m/m0)^a * (v / REF_SPEED)^SPEED_EXP, past the nose LENGTH * (m/m0)^(1/3) m,
#   reload RELOAD * (m/m0)^b s, module mass m * (n + SEAT_NAILS) (the seat weighs as much as that).
const LAW_LANCE_DAMAGE = [200.0, 108.0, 0.8]  # A 200 kg lance kills a reference ship at about 300 m/s: thrown (LANCE_LAUNCH_SPEED) at a typical 240 m/s closing, 85% of its hull, so a kill is two strikes or one and the guns
const LAW_LANCE_LENGTH = [200.0, 12.0, 1.0 / 3.0]
const LAW_LANCE_RELOAD = [200.0, 4.0, 0.5]
const LAW_LANCE_REF_SPEED = 300.0  # m/s
const LAW_LANCE_SPEED_EXP = 1.0
const LAW_LANCE_MIN_SPEED = 60.0  # m/s; slower, it glances off
const LAW_LANCE_GLANCE_ANGLE = 60.0  # degrees off square-on: the hit chance falls from 1 square-on to the slip chance here
const LAW_LANCE_GLANCE_EXP = 2.0  # The hit chance falls as (angle / GLANCE_ANGLE)^EXP: slowly near square-on, fast near the threshold
const LAW_LANCE_SLIP_CHANCE = 0.15  # Past the glance angle, the chance a 12 m lance slips between parts and goes in (times length / 12 m, fading to 0 side-on)
const LAW_LANCE_SLIP_MAX = 0.4
const LAW_LANCE_SEAT_NAILS = 2.0
const LAW_LANCE_PROW_SHARE = 0.5  # The module armours the bow: hull as plating of this share of its mass (a lancer must live through its approach)
const LAW_LANCE_NAIL_MASS_RANGE = [30.0, 1500.0]
const LAW_LANCE_COUNT_RANGE = [1.0, 12.0]

# Weapon archetypes. Lasers: turrets, no ammunition, drain power (sustained fire needs a big reactor
# or power cells). Lances: melee, recoverable, no power. Missiles: guided heavy hitters,
# one use each; more only from a base or a missile ship's wreck. Cannons (rail drives): fixed
# forward, the ship aims; rounds fly at a finite speed (lead the target), a magazine of them, little
# power. Laws below are [reference, value there, exponent], as LAW_HULL.
const LAW_LASER_POWER_PER_ENERGY = 1.5  # Power drawn per unit of shot energy: two reference lasers outdraw a reference ship's reactor

# Missiles (genes: round_mass kg, count). The rack holds count missiles, plus RACK_ROUNDS' mass of frame.
const LAW_MISSILE_REF_MASS = 100.0  # kg
const LAW_MISSILE_DAMAGE = [100.0, 50.0, 0.9]  # Round mass -> warhead damage: three reference missiles kill a reference ship
const LAW_MISSILE_SPEED = [100.0, 320.0, -0.1]  # -> top speed, m/s past the launcher's
const LAW_MISSILE_ACCEL = [100.0, 120.0, -0.2]  # -> m/s^2
const LAW_MISSILE_TURN = [100.0, 1.0, -0.25]  # -> rad/s: heavy missiles turn wide, so an agile ship can make them overshoot
const LAW_MISSILE_FLIGHT = [100.0, 12.0, 0.2]  # -> s of fuel
const LAW_MISSILE_CYCLE = [100.0, 3.0, 0.3]  # -> s between launches
const LAW_MISSILE_RANGE_SHARE = 0.85  # Launch range: this share of top speed times flight time
const LAW_MISSILE_HP = [100.0, 14.0, 0.8]  # -> laser damage that shoots it down
const LAW_MISSILE_RACK_ROUNDS = 1.0
const LAW_MISSILE_POWER = 2.0  # Per launch
const LAW_MISSILE_VALUE_PER_KG = 2.0  # WP per kg of missile (restock and salvage): as any part
const LAW_MISSILE_MASS_RANGE = [10.0, 1000.0]
const LAW_MISSILE_COUNT_RANGE = [1.0, 16.0]
# Cannons (genes: mass kg of the gun, round_mass kg, count rounds). Muzzle speed grows with the gun
# and falls with the round; damage with the round's mass and speed.
const LAW_CANNON_REF_MASS = 300.0  # kg of gun
const LAW_CANNON_REF_ROUND = 5.0  # kg
const LAW_CANNON_SPEED = [300.0, 900.0, 0.3]  # Gun mass -> muzzle speed m/s for the reference round, times (round/REF_ROUND)^ROUND_SPEED_EXP
const LAW_CANNON_ROUND_SPEED_EXP = -0.2
const LAW_CANNON_DAMAGE = [5.0, 12.0, 0.9]  # Round mass -> damage at the reference muzzle speed (times speed / 900)
const LAW_CANNON_CYCLE = [5.0, 1.2, 0.5]  # Round mass -> s between shots
const LAW_CANNON_POWER = [5.0, 1.0, 1.0]  # Round mass -> power per shot: a fifth of a laser's
const LAW_CANNON_FLIGHT = 4.0  # s a round flies
const LAW_CANNON_AIM_TIME = 2.0  # Optimal range: this many seconds of round flight (outside a reference laser's reach)
const LAW_CANNON_VALUE = [1.6, 1.6]  # WP per kg of gun, per kg of rounds
const LAW_CANNON_MASS_RANGE = [50.0, 4000.0]
const LAW_CANNON_ROUND_RANGE = [0.5, 100.0]
const LAW_CANNON_COUNT_RANGE = [5.0, 300.0]

# Projectiles in flight (Projectile, Missile, cannon shells).
const PROJECTILE_FUSE_MARGIN = 1.0  # m past a hull box at which a round meets it
const MISSILE_MODEL_LENGTH = 3.0  # m, for a reference missile (scaled by mass^(1/3))
const MISSILE_MODEL_RADIUS = 0.25
const MISSILE_MODEL_COLOR = Color(0.55, 0.57, 0.6)
const MISSILE_EXHAUST_SCALE = 0.35  # Of a ship's engine exhaust, for a reference missile
const MISSILE_LAUNCH_SPEED = 30.0  # m/s the rack throws a missile toward its target, before it burns
const MISSILE_BLAST_RADIUS = 3.0  # m: the warhead's explosion, as a ship's of this radius
const SHELL_MODEL_LENGTH = 12.0  # m: the tracer streak a cannon round draws (it covers 15 m a frame)
const SHELL_MODEL_RADIUS = 0.25
const SHELL_COLOR = Color(1.0, 0.85, 0.5)
const POINT_DEFENCE_RANGE_SHARE = 0.6  # Lasers fire at missiles coming at their ship within this share of their optimal range
# A ship holds a laser, missile or cannon shot while a ship of its own faction is near the line to
# its target and nearer than it: within its size plus SHOT_FRIEND_CLEARANCE m, plus SHOT_FRIEND_CONE
# of the distance along the line (rounds lead and missiles turn, so the line is only roughly theirs).
const SHOT_FRIEND_CLEARANCE = 12.0  # m (projectiles: cannon rounds & missiles)
const SHOT_FRIEND_CONE = 0.025
const SHOT_FRIEND_LASER_CLEARANCE = 4.0  # m (instant hitscan lasers: tight beam clearance, no cone)
const CANNON_AIM_SHARE = 0.6  # Fires when the round, aimed as the nose points, would pass within this share of the target's size
const AMMO_RECOVER_SHARE = 0.1  # Cannon rounds a harpoon strip takes out of a wreck: this share of a magazine (missiles: one)
const AMMO_RECOVER_MASS_TOLERANCE = 0.15  # A wreck's rounds fit a launcher whose round mass is within this share of theirs
const AI_MISSILE_FIGHT_TIME = 30.0  # s: missiles' damage counts as spread over this in a fight's odds
const AI_MISSILE_HIT_SHARE = 0.7  # Expected share of missiles that hit
const AI_CANNON_HIT_SHARE = 0.75  # and of cannon rounds (duels: 73-94%)
const LANCE_RADIUS = 0.15  # m at the lance's base, for a 200 kg lance (grows as mass^(1/3))
const LANCE_LAUNCH_SPEED = 150.0  # m/s a thrown lance gains on the ship's own speed (LanceController.fire)
const LANCE_RELEASE_RANGE = 110.0  # m from the tip to the target's hull (or a rock's surface) within which an armed lance is thrown
const LANCE_AIM_CONE = 60.0  # degrees off the nose the seat can throw it, to cancel the ship's drift past the target
const LANCE_SHOT_LIFE = 1.5  # s a thrown lance flies before it is lost
const LANCE_CATCH_SPEED = 20.0  # m/s a lancer must be able to gain on a runner to get within release range (Agent.outruns_charge)
const LANCE_TIP_MARGIN = 0.5  # m: a thrown lance strikes a ship it comes this close to (its hull box, LanceShot)
const LANCE_STUCK_CENTERING = 0.7  # A stuck lance turns this share of the way from its line toward the target's centre
const LANCE_TIP_SHARE = 0.6  # The tip's radius as a share of the base's
const LANCE_SEAT_DEPTH = 0.3  # Share of the nose's distance from the origin that the seated lance starts behind the nose
const LANCE_RECOVER_MASS_TOLERANCE = 0.15  # A salvaged lance fits a seat for lances within this share of its mass
const AI_LANCE_SALVAGE_PRIORITY = 3.0  # A wreck with lances that fit its seat looks this many times nearer to a salvager short of lances
const LANCE_STUCK_MAX = 6  # Lances left in one hull; past this the oldest goes
const CHARGE_ALERT_DISTANCE = 500.0  # m: a lance charging from nearer than this is seen for what it is; its target turns hostile (2-3 s before it strikes)
const CHARGE_ALERT_ALIGNMENT = 0.9  # Nose . direction to the target at least this (about 25 degrees)
const CHARGE_ALERT_MISS = 60.0  # m past the target's size its line may pass and still count as a charge at it
const CHARGE_ALERT_COOLDOWN = 10.0  # s before the same ship is warned of the same charger again
const LANCE_STUCK_DEPTH = 0.5  # Share of a struck lance's length inside the hull
# A lance that glances off or misses drifts on as a LooseLance, a harpoon's to recover: off a face
# at LANCE_GLANCE_KEEP of its speed against it, mirrored; a miss at its own speed. It slows by
# LANCE_LOOSE_DAMP (a share of its speed a second); past LANCE_LOOSE_MAX loose lances the oldest go.
const LANCE_GLANCE_KEEP = 0.3
const LANCE_LOOSE_DAMP = 0.5
const LANCE_LOOSE_MAX = 16
# A ship with a launcher it fits scoops a loose lance up without a harpoon: within LANCE_SCOOP_RANGE
# of it (past NAV_APPROACH_MIN_DISTANCE: an approach does it) at LANCE_SCOOP_SPEED or less relative to
# it, checked every LANCE_SCOOP_INTERVAL.
const LANCE_SCOOP_RANGE = 60.0  # m, centre to centre
const LANCE_SCOOP_SPEED = 20.0  # m/s
const DEV_SPEED_FACTOR = 5.0  # The DEV page's MAXIMUM SPEED X5: the player's engines push this many times harder
const LANCE_SHOW_ON_HULL = true  # Seated lance drawn on the hull at its Lance hardpoint; quiver is internal

# Ship types and part types (lineages 1-3): seeds evolution starts from.
const SHIP_TYPE_SEEDS = {
	1: {"size": 0.5, "shares": {"structure": 0.45, "engine": 0.3, "reactor": 0.1, "capacitor": 0.05, "hold": 0.1}},
	2: {"size": 1.0, "shares": {"structure": 0.55, "engine": 0.2, "reactor": 0.1, "capacitor": 0.05, "hold": 0.1}},
	3: {"size": 2.5, "shares": {"structure": 0.65, "engine": 0.15, "reactor": 0.1, "capacitor": 0.04, "hold": 0.06}},
	4: {"size": 6.0, "shares": {"structure": 0.6, "engine": 0.15, "reactor": 0.12, "capacitor": 0.05, "hold": 0.08}},
}
# The xenohive's forms (XenoForm): rings of petals, spikes and glowing cells round a spindle, at odd
# counts, leaning `lean` degrees off the tail-ward axis (over 90: forward) and twisted `twist` about
# their own. `size`, `z` (along the axis, + aft) and `out` (from it) are shares of the form's length.
const XENO_FORMS = {
	"vessel": {"girth": 0.13, "rings": [
		{"shape": "petal", "count": 3, "lean": 55.0, "twist": 25.0, "size": 0.45, "z": 0.05, "out": 0.1},
		{"shape": "spike", "count": 3, "lean": 115.0, "twist": 10.0, "size": 0.3, "z": -0.1, "out": 0.08},
	]},
	"hive": {"girth": 0.16, "rings": [
		{"shape": "petal", "count": 5, "lean": 40.0, "twist": 30.0, "size": 0.5, "z": 0.1, "out": 0.12},
		{"shape": "cell", "count": 7, "lean": 90.0, "twist": 0.0, "size": 0.12, "z": -0.05, "out": 0.2},
		{"shape": "spike", "count": 5, "lean": 130.0, "twist": 15.0, "size": 0.35, "z": -0.25, "out": 0.08},
		{"shape": "petal", "count": 3, "lean": 70.0, "twist": -20.0, "size": 0.4, "z": 0.3, "out": 0.05},
	]},
}
const XENO_VESSEL_SEED = 5
const XENO_VESSEL_NOZZLE_DEPTH = 0.85  # Its nozzles, this share of the way from its middle to each face of its bounds
const XENO_VESSEL_NOZZLE_SCALE = 0.7  # Sizes its exhausts
const XENO_HIVE_LENGTH = 240.0  # m
const XENO_HIVE_SEED = 13
# Placeholder hulls (PlaceholderHull, PrimitiveForm: the part fields are described there), one
# silhouette per preset family: fighter a swept dart, prospector a round hull with claws, raider a
# flat wedge with prongs, scavenger a box frame with a crane, trader a spine of cargo pods behind a
# cab (more pods by weight). Positions are shares of the length (nose -Z, top +Y), the girth applied
# across; one off the centre line gets a twin across (ShipModel has the rules):
#   engines   the main nozzles, a set facing each way (a ship flies at top speed in any direction):
#             "rear", "front", "top", "bottom", and "sides" (x > 0: a right nozzle there, a left one
#             across)
#   tools     tool hardpoints, fixed, facing forward
#   modules   module hardpoints (only parts that are not internal take one)
#   lances    dedicated lance hardpoints, fixed, facing forward (for the seated lance)
# Ship models (ShipModel) are this long nose to tail at model scale 1 (tools/import_model.sh scales a
# model made at any size to it); a ship's model_scale stretches it.
const SHIP_MODEL_LENGTH = 17.0  # m
const SHIP_MODEL_LENGTH_TOLERANCE = 0.2  # The content test lets a model be this share longer or shorter (imported models fit exactly; the squat scavenger placeholder is 0.18 short)
const PLACEHOLDER_HULLS_DIR = "res://scenes/prefabs/ships/placeholders/"  # <family>_<weight>.tscn
const HULL_FORM_GIRTH = {"light": 0.85, "medium": 1.0, "heavy": 1.25, "superheavy": 1.5, "subcapital": 1.85}  # Across, by weight class
const HULL_FORM_EXHAUST_SCALE = 0.7  # A placeholder's nozzles (every direction), times its girth: sizes the exhausts
const HULL_FORM_HARDPOINT_SCALE = 1.0  # A placeholder's hardpoint markers, times its girth: sizes the parts shown there
# Parts at hardpoints (ShipModel.mount_parts): a PrimitiveForm per part kind (a tool's tool_type, a
# module's module_kind; "default" for any other), facing forward (-Z), centred on the hardpoint, in
# shares of PART_FORM_LENGTH for the hull's mount size (m, at model scale 1: a ship is 17 m).
# Internal parts (their `internal`) take no hardpoint and show nowhere.
const PART_FORM_LENGTH = {"small": 1.6, "medium": 2.2, "large": 3.0}
const PART_FORMS = {
	"laser": [
		{"shape": "box", "size": Vector3(0.35, 0.25, 0.4), "at": Vector3(0, 0, 0.25)},
		{"shape": "cylinder", "size": Vector3(0.12, 0.12, 0.9), "at": Vector3(0, 0, -0.2)},
		{"shape": "sphere", "size": Vector3(0.14, 0.14, 0.14), "at": Vector3(0, 0, -0.66), "look": "glow"},
	],
	"cannon": [
		{"shape": "box", "size": Vector3(0.42, 0.3, 0.45), "at": Vector3(0, 0, 0.25)},
		{"shape": "cylinder", "size": Vector3(0.22, 0.22, 0.85), "at": Vector3(0, 0, -0.25)},
		{"shape": "cylinder", "size": Vector3(0.28, 0.28, 0.12), "at": Vector3(0, 0, -0.62)},
	],
	"missile": [
		{"shape": "box", "size": Vector3(0.55, 0.36, 0.8), "at": Vector3(0, 0, 0), "look": "paint"},
		{"shape": "cylinder", "size": Vector3(0.18, 0.18, 0.06), "at": Vector3(0.13, 0.06, -0.41), "mirror": true, "look": "glow"},
		{"shape": "cylinder", "size": Vector3(0.18, 0.18, 0.06), "at": Vector3(0.13, -0.08, -0.41), "mirror": true},
	],
	"harpoon": [
		{"shape": "cylinder", "size": Vector3(0.2, 0.2, 0.6), "at": Vector3(0, 0, 0.1)},
		{"shape": "cone", "size": Vector3(0.32, 0.32, 0.35), "at": Vector3(0, 0, -0.38), "look": "paint"},
	],
	"sensor": [
		{"shape": "cylinder", "size": Vector3(0.08, 0.08, 0.4), "at": Vector3(0, 0.2, 0), "turn": Vector3(90, 0, 0)},
		{"shape": "sphere", "size": Vector3(0.7, 0.14, 0.7), "at": Vector3(0, 0.42, 0), "turn": Vector3(-20, 0, 0), "look": "paint"},
		{"shape": "sphere", "size": Vector3(0.1, 0.1, 0.1), "at": Vector3(0, 0.5, -0.05), "look": "glow"},
	],
	"decoy": [
		{"shape": "box", "size": Vector3(0.4, 0.25, 0.5), "at": Vector3(0, 0, 0.05)},
		{"shape": "cylinder", "size": Vector3(0.12, 0.12, 0.25), "at": Vector3(0.1, 0.1, -0.2), "turn": Vector3(-35, 0, 0), "mirror": true, "look": "paint"},
	],
	"default": [
		{"shape": "box", "size": Vector3(0.35, 0.3, 0.4), "at": Vector3(0, 0, 0)},
	],
}
# Part kinds built internal (ShipLaws: the catalogue's templates carry it as `internal`, which the
# dev tool edits): inside the hull, they take no hardpoint. Lances draw their own seated lance at
# dedicated Lance hardpoints (their quiver is internal).
const PART_INTERNAL_KINDS = ["plating", "thruster", "power_cell", "lance", "thermal_shroud", "afterburner", "cargo_pod", "rcs", "fire_control", "repairer", "winch", "lance_accel", "pd_turret"]
const HULL_FORMS = {
	"fighter": {"engines": {
		"rear": [Vector3(0.07, 0, 0.47)], "front": [Vector3(0.08, 0, -0.03)], "top": [Vector3(0, 0.045, 0.1)],
		"bottom": [Vector3(0, -0.045, 0.1)], "sides": [Vector3(0.34, 0, 0.22)]},
	"tools": [Vector3(0.12, -0.015, 0.0), Vector3(0.22, -0.015, 0.06), Vector3(0.06, -0.04, -0.15), Vector3(0.3, 0, 0.12)],
	"modules": [Vector3(0.05, 0.045, 0.18), Vector3(0.05, -0.045, 0.2)],
	"lances": [Vector3(0, -0.02, -0.35), Vector3(0.08, -0.02, -0.25)],
	"parts": [
		{"shape": "box", "size": Vector3(0.12, 0.08, 0.6), "at": Vector3(0, 0, 0.05), "look": "paint"},
		{"shape": "cone", "size": Vector3(0.12, 0.08, 0.3), "at": Vector3(0, 0, -0.4), "look": "paint"},
		{"shape": "sphere", "size": Vector3(0.07, 0.05, 0.16), "at": Vector3(0, 0.05, -0.18), "look": "glow"},
		{"shape": "box", "size": Vector3(0.34, 0.015, 0.22), "at": Vector3(0.19, 0, 0.14), "turn": Vector3(0, -25, 0), "look": "paint", "mirror": true},
		{"shape": "box", "size": Vector3(0.012, 0.12, 0.15), "at": Vector3(0, 0.08, 0.28), "turn": Vector3(-20, 0, 0)},
		{"shape": "cylinder", "size": Vector3(0.07, 0.07, 0.16), "at": Vector3(0.07, 0, 0.38), "mirror": true},
		{"shape": "box", "size": Vector3(0.24, 0.015, 0.14), "at": Vector3(0.14, -0.05, 0.26), "turn": Vector3(0, -30, 10), "mirror": true, "from": "medium"},
		{"shape": "cylinder", "size": Vector3(0.04, 0.04, 0.32), "at": Vector3(0.33, 0, 0.08), "mirror": true, "from": "heavy"},
		{"shape": "box", "size": Vector3(0.16, 0.06, 0.3), "at": Vector3(0, -0.07, 0.1), "look": "paint", "from": "superheavy"},
	]},
	"prospector": {"engines": {
		"rear": [Vector3(0, 0, 0.43)], "front": [Vector3(0.1, -0.06, -0.16)], "top": [Vector3(0, 0.12, 0.12)],
		"bottom": [Vector3(0, -0.12, 0.05)], "sides": [Vector3(0.16, 0, 0.08)]},
	"tools": [Vector3(0.12, 0.06, -0.1), Vector3(0.14, -0.04, -0.06), Vector3(0.06, -0.1, -0.12), Vector3(0.15, 0.02, 0.15)],
	"modules": [Vector3(0.07, 0.11, 0.12), Vector3(0.08, -0.11, 0.15)],
	"lances": [Vector3(0, -0.02, -0.22), Vector3(0.09, -0.04, -0.22)],
	"parts": [
		{"shape": "sphere", "size": Vector3(0.32, 0.24, 0.5), "at": Vector3(0, 0, 0.05), "look": "paint"},
		{"shape": "box", "size": Vector3(0.14, 0.1, 0.18), "at": Vector3(0, 0.1, -0.14)},
		{"shape": "sphere", "size": Vector3(0.1, 0.05, 0.06), "at": Vector3(0, 0.12, -0.23), "look": "glow"},
		{"shape": "box", "size": Vector3(0.04, 0.04, 0.3), "at": Vector3(0.09, -0.04, -0.3), "turn": Vector3(0, 12, 0), "mirror": true},
		{"shape": "cylinder", "size": Vector3(0.1, 0.1, 0.12), "at": Vector3(0, 0, 0.35)},
		{"shape": "box", "size": Vector3(0.12, 0.12, 0.2), "at": Vector3(0.2, 0, 0.15), "look": "paint", "mirror": true, "from": "medium"},
		{"shape": "box", "size": Vector3(0.2, 0.1, 0.3), "at": Vector3(0, -0.14, 0.1), "from": "heavy"},
		{"shape": "cylinder", "size": Vector3(0.16, 0.16, 0.3), "at": Vector3(0, 0.16, 0.12), "look": "paint", "from": "superheavy"},
	]},
	"trader": {"engines": {
		"rear": [Vector3(0.08, 0, 0.44)], "front": [Vector3(0.105, -0.03, -0.235)], "top": [Vector3(0, 0.04, 0.25)],
		"bottom": [Vector3(0, -0.04, 0.25)], "sides": [Vector3(0.17, 0, -0.14)]},
	"tools": [Vector3(0.08, 0.05, -0.38), Vector3(0.17, 0.04, -0.2), Vector3(0.17, -0.04, -0.08), Vector3(0.04, -0.04, 0.3)],
	"modules": [Vector3(0.04, 0.04, 0.32), Vector3(0.1, 0.065, -0.14)],
	"lances": [Vector3(0, -0.03, -0.4), Vector3(0.09, -0.03, -0.35)],
	"parts": [
		{"shape": "box", "size": Vector3(0.08, 0.08, 0.76), "at": Vector3(0, 0, 0)},
		{"shape": "box", "size": Vector3(0.16, 0.11, 0.14), "at": Vector3(0, 0.02, -0.38), "look": "paint"},
		{"shape": "sphere", "size": Vector3(0.12, 0.04, 0.04), "at": Vector3(0, 0.05, -0.45), "look": "glow"},
		{"shape": "box", "size": Vector3(0.13, 0.13, 0.18), "at": Vector3(0.105, 0, -0.14), "look": "paint", "mirror": true},
		{"shape": "cylinder", "size": Vector3(0.07, 0.07, 0.12), "at": Vector3(0.08, 0, 0.38), "mirror": true},
		{"shape": "box", "size": Vector3(0.13, 0.13, 0.18), "at": Vector3(0.105, 0, 0.08), "look": "paint", "mirror": true, "from": "medium"},
		{"shape": "box", "size": Vector3(0.13, 0.13, 0.4), "at": Vector3(0, 0.105, -0.03), "from": "heavy"},
		{"shape": "box", "size": Vector3(0.13, 0.13, 0.4), "at": Vector3(0, -0.105, -0.03), "look": "paint", "from": "superheavy"},
	]},
}
# A frozen world (Evolution.frozen, the game; the arena sim evolves): each faction's havens fly the
# archetypes its pilots and archetype shares pick (FactionRoster).
const EVO_WORLD_FROZEN = true
const COMPILED_DIR = "res://database/compiled/"
const ARCHETYPES_DIR = "res://database/compiled/archetypes/"
const ARCHETYPE_AGENTS_DIR = "res://database/compiled/archetypes/agents/"
const ARCHETYPE_SHIPS_DIR = "res://database/compiled/archetypes/ships/"
const SHIP_DESIGNS_DIR = "res://tools/data/ship_designs/"  # Each archetype's ShipDesign: what its compiled files are built from (refit_archetypes); the game does not read them
const PART_DESIGNS_DIR = "res://tools/data/part_designs/"  # Each catalogue part's PartDesign: what database/compiled/parts/ is built from (apply_laws); the game does not read them
const DRAFTS_DIR = "res://tools/data/drafts/"  # Evolution's exported drafts, never read by the game
# Placeholder stations (PlaceholderStation, scenes/prefabs/station/placeholders/<form>.tscn: a
# HavenMarker's `model`), PrimitiveForms like the hulls: a haven a hub in a ring,
# a post a rock with silos, a refinery a spine of tanks and stacks, a den a spiked rock.
# A weapon platform's form (PlaceholderHull "platform_heavy"): a squat hub, three barrels forward
# (laser, missile pod, cannon), radiator fins, its hardpoints round the front; no engines.
const PLATFORM_FORM = {"engines": {}, "tools": [Vector3(0, 0.06, -0.36), Vector3(0.2, 0, -0.32), Vector3(0.2, 0.12, -0.2), Vector3(0.1, -0.12, -0.25)], "modules": [Vector3(0.12, 0.17, 0.1)], "parts": [
	{"shape": "sphere", "size": Vector3(0.5, 0.36, 0.5), "at": Vector3(0, 0, 0.05), "look": "paint"},
	{"shape": "cylinder", "size": Vector3(0.62, 0.62, 0.06), "at": Vector3(0, -0.16, 0.05), "turn": Vector3(90, 0, 0)},
	{"shape": "cylinder", "size": Vector3(0.05, 0.05, 0.5), "at": Vector3(0, 0.06, -0.38)},
	{"shape": "box", "size": Vector3(0.12, 0.1, 0.22), "at": Vector3(0.2, 0, -0.2), "look": "paint"},
	{"shape": "cylinder", "size": Vector3(0.08, 0.08, 0.4), "at": Vector3(-0.2, 0, -0.3)},
	{"shape": "sphere", "size": Vector3(0.08, 0.06, 0.08), "at": Vector3(0, 0.18, -0.1), "look": "glow"},
	{"shape": "box", "size": Vector3(0.3, 0.015, 0.16), "at": Vector3(0.36, 0.05, 0.2), "turn": Vector3(0, 0, 15), "mirror": true},
]}
const STATION_FORMS = {
	"haven": {"length": 220.0, "parts": [
		{"shape": "cylinder", "size": Vector3(0.14, 0.14, 0.5), "at": Vector3(0, 0, 0), "turn": Vector3(90, 0, 0), "look": "paint"},
		{"shape": "box", "size": Vector3(0.3, 0.05, 0.07), "at": Vector3(0, 0, 0.4), "around": 8, "look": "paint"},
		{"shape": "box", "size": Vector3(0.025, 0.025, 0.36), "at": Vector3(0, 0, 0.2), "around": 4},
		{"shape": "sphere", "size": Vector3(0.05, 0.05, 0.05), "at": Vector3(0, 0, 0.44), "around": 4, "look": "glow"},
		{"shape": "cone", "size": Vector3(0.03, 0.03, 0.15), "at": Vector3(0, 0.32, 0), "turn": Vector3(90, 0, 0)},
	]},
	"post": {"length": 160.0, "parts": [
		{"shape": "sphere", "size": Vector3(0.4, 0.32, 0.4), "at": Vector3(0, 0, 0)},
		{"shape": "cylinder", "size": Vector3(0.1, 0.1, 0.28), "at": Vector3(0, 0.05, 0.22), "turn": Vector3(90, 0, 0), "around": 3, "look": "paint"},
		{"shape": "box", "size": Vector3(0.05, 0.05, 0.3), "at": Vector3(0, 0, -0.32)},
		{"shape": "sphere", "size": Vector3(0.05, 0.05, 0.05), "at": Vector3(0, 0, -0.48), "look": "glow"},
	]},
	"refinery": {"length": 260.0, "parts": [
		{"shape": "box", "size": Vector3(0.07, 0.07, 0.9), "at": Vector3(0, 0, 0)},
		{"shape": "sphere", "size": Vector3(0.18, 0.18, 0.18), "at": Vector3(0.13, 0, -0.25), "look": "paint", "mirror": true},
		{"shape": "sphere", "size": Vector3(0.18, 0.18, 0.18), "at": Vector3(0.13, 0, 0.0), "look": "paint", "mirror": true},
		{"shape": "cylinder", "size": Vector3(0.06, 0.06, 0.22), "at": Vector3(0, 0.12, 0.25), "turn": Vector3(90, 0, 0)},
		{"shape": "cylinder", "size": Vector3(0.05, 0.05, 0.18), "at": Vector3(0.08, 0.1, 0.32), "turn": Vector3(90, 0, 0), "mirror": true},
		{"shape": "sphere", "size": Vector3(0.12, 0.08, 0.12), "at": Vector3(0, -0.05, 0.38), "look": "glow"},
	]},
	"den": {"length": 200.0, "parts": [
		{"shape": "sphere", "size": Vector3(0.42, 0.3, 0.42), "at": Vector3(0, 0, 0)},
		{"shape": "cone", "size": Vector3(0.07, 0.07, 0.3), "at": Vector3(0, 0, -0.3), "turn": Vector3(-20, 0, 0), "around": 7, "look": "paint"},
		{"shape": "box", "size": Vector3(0.2, 0.06, 0.12), "at": Vector3(0, 0.14, 0), "look": "paint"},
		{"shape": "sphere", "size": Vector3(0.06, 0.04, 0.06), "at": Vector3(0, 0.05, -0.2), "look": "glow"},
	]},
}
const SHIP_DEFAULT_SCENE = "res://scenes/prefabs/ships/placeholders/fighter_medium.tscn"  # Hull of a ship built from genes before it gets its own
const STATION_DEFAULT_MODEL = "res://scenes/prefabs/station/placeholders/haven.tscn"  # A haven with no model of its own
# Parts (PartCatalog): three of every kind, light, medium and heavy (type 1, 2, 3), one harpoon; each
# a preset in PARTS_DIR, its law_genes the part's genes. Names are plain: "<name> <PART_MARK>-<weight>".
const PARTS_DIR = "res://database/compiled/parts/"
const PART_NAMES = {"laser": "Laser", "cannon": "Cannon", "missile": "Missile Rack", "lance": "Lance", "harpoon": "Harpoon", "scanner": "Active Scanner", "plating": "Plating", "thruster": "Thruster", "power_cell": "Power Cell", "sensor": "Sensor", "thermal_shroud": "Thermal Shroud", "decoy": "Decoy Launcher", "afterburner": "Afterburner", "cargo_pod": "Cargo Pod", "rcs": "RCS Thrusters", "fire_control": "Fire Control", "repairer": "Field Repairer", "winch": "Salvage Winch", "lance_accel": "Lance Accelerator", "pd_turret": "Point Defense"}
const PART_MARK = "Mk I"  # The generation every part and archetype hull is (a later balance pass: Mk II)
const HARPOON_TEMPLATE_ID = "preset_harpoon"  # Not evolved: the same harpoon for everyone
const SCANNER_TEMPLATE_ID = "preset_scanner"


# ==================================================================================================
# SECTOR LAYOUT, HAVENS, BEACONS AND HAZARDS (SectorLayout, Havens, Beacon, BeaconNetwork, Hazard)
# ==================================================================================================

# A sector's layout is its layout scene, SECTORS_SCENES_DIR/<sector id>/<sector id>_layout.tscn:
# haven, beacon and hazard markers placed among the planets (instanced in the sector scene under
# its SectorLayout; src/scenes/game_world/sector_layout/markers/), read as
# TemplateDatabase.sector_layouts and built on load by SectorLayout.
const SECTORS_SCENES_DIR = "res://scenes/levels/sectors/"
const SECTOR_LAYOUT_SUFFIX = "_layout.tscn"
# Radio (Radio): NPCs say what they do and mean to on a common frequency, heard within RADIO_RANGE
# m of the speaker; one ship speaks at most every RADIO_SPEAKER_COOLDOWN s (a mayday always goes
# out). Silent factions (FactionTemplate.silent) say nothing.
const RADIO_RANGE = 20000.0  # m
const RADIO_SPEAKER_COOLDOWN = 15.0  # s
const RADIO_LOG_LINES = 8  # Lines the debug overlay keeps
const RADIO_LOG_MAX = 50  # Lines kept in the map window radio log history
const HAZARD_RADIATION_DPS = 12.0  # Hull a second at a star's surface (a reference ship has 120)
const HAZARD_AVOID_MARGIN = 300.0  # m extra clearance outside a hazard's radius for NavigationSystem
# Beacons (BeaconNetwork) remember what goes on round them: heat (hull lost to enemy fire within
# BEACON_HEAT_RADIUS, as shares of the victims' hulls, a kill counting BEACON_HEAT_PER_KILL more) and
# traffic (ships passing within BEACON_TRAFFIC_RADIUS), each halving every *_HALF_LIFE s; and when
# each faction's ships were last there. Fields know the ore left in them.
const BEACON_HEAT_RADIUS = 6000.0  # m
const BEACON_HEAT_PER_KILL = 1.0
const BEACON_HEAT_HALF_LIFE = 300.0  # s
const BEACON_TRAFFIC_RADIUS = 3000.0  # m
const BEACON_TRAFFIC_EXIT_RADIUS = 3300.0  # m: hysteresis exit radius so border crossing does not spam patrol announcements
const BEACON_TRAFFIC_HALF_LIFE = 600.0  # s
const BEACON_FIELD_VALUE_INTERVAL = 10.0  # s between recounts of a field's ore
const BEACON_LOITER_RADIUS = 1500.0  # m round a beacon a ship picks points to go to while there
const BEACON_LOITER_TIME = [30.0, 90.0]  # s a ship stays at a beacon before choosing again
# Words for the player (target info), as heat and traffic pass these.
const BEACON_HEAT_WORDS = [[0.3, "CALM"], [1.5, "TENSE"], [INF, "HOT"]]
const BEACON_TRAFFIC_WORDS = [[1.0, "QUIET"], [4.0, "BUSY"], [INF, "CROWDED"]]
# Routes (BeaconNetwork.route): every beacon is linked to every other, and the start and the goal
# to all of them (no distance cut-off: a missed overlap would cut a place off, and complex
# geography would need beacons only to bridge gaps). A link costs its flying time plus, for a ship
# of caution c (relative to the default, AI_AVOID_SHARE), c * (ROUTE_HEAT_COST s per unit of heat at
# its ends, ROUTE_DAMAGE_COST s per share of the hull a hazard would take on the way). So a clear
# straight line always wins, and a way through beacons only when it goes round a hazard or a hot
# spot: fearless ships go straight, careful ones go round.
const ROUTE_SOLID_MARGIN = 1.1  # A route leg keeps this many radii from a planet's or moon's centre
const ROUTE_HEAT_COST = 60.0  # s
const ROUTE_DAMAGE_COST = 600.0  # s per whole hull
const ROUTE_HAZARD_LETHAL_SHARE = 0.5  # Straight route legs costing >= this share of hull in hazard damage are blocked (INF)
const ROUTE_SAMPLES = 16  # Points a link is sampled at for hazards
const ROUTE_WAYPOINT_REACHED = 1500.0  # m from a waypoint at which the next is flown to
# Where an NPC goes (BeaconNetwork.choose): interest / (route time + ROUTE_TIME_FLOOR), by its job.
# Patrol (armed faction ships): its own patrol beacons, fields and landmarks (CHOICE_* interest),
# times 1 + time since its faction was there / CHOICE_STALE_TIME, times 1 + heat (trouble draws it);
# enemy patrol beacons too, as much as it is keen to fight (a raid). Hunt (raiders): traffic, less
# where its enemies are there now. Scavenge (unarmed): heat. Mine (prospectors): a field's ore over
# CHOICE_FIELD_VALUE, less where it is hot (e^(-c * heat)).
const ROUTE_TIME_FLOOR = 60.0  # s
const AI_MARKET_FILL_TIME = 600.0  # s a hold takes to fill again: weighed with the round trip when choosing where to sell
const CHOICE_OWN_PATROL = 1.0
const CHOICE_FIELD = 0.5
const CHOICE_LANDMARK = 0.2
const CHOICE_RAID = 0.4  # Enemy patrol beacons, times how keen it is to fight
const CHOICE_STALE_TIME = 300.0  # s
const CHOICE_FIELD_VALUE = 100.0  # Units of ore
const CHOICE_HUNT_FLOOR = 0.2  # Traffic it reckons even a quiet beacon has
# Distress (BeaconNetwork.call_distress): a ship of a faction with "distress" (FactionTemplate.distress) that runs
# from a fight calls a mayday; a beacon of kind "distress" marks the spot for DISTRESS_TIME s (one
# within DISTRESS_MERGE m is renewed instead). Its faction's patrols weigh it at CHOICE_DISTRESS, as
# keen as they are to fight, fading as it ages; patrolling ships choose again when one is called.
const DISTRESS_TIME = 120.0  # s
const DISTRESS_MERGE = 3000.0  # m
const DISTRESS_COOLDOWN = 60.0  # s between one ship's calls
const CHOICE_DISTRESS = 3.0
const CHOICE_SCAVENGE_DISTRESS = 2.0  # Fresh distress beacon draw for scavengers (potential wrecks)
const DISCOVERY_BEACON_TIME = 300.0  # s a scanner-discovered POI beacon lasts
const DISCOVERY_BEACON_MERGE = 4000.0  # m within which a new discovery renews an existing beacon
const DISCOVERY_BEACON_MAX = 4  # Maximum concurrent discovery beacons per sector
const DISCOVERY_BEACON_COOLDOWN = 60.0  # s sector-wide cooldown between new NPC discovery beacons
const AI_SCANNER_PULSE_DURATION = 4.5  # s an NPC pulses its Active Scanner per ping
const AI_SCANNER_COOLDOWN_MIN = 45.0  # s minimum wait between NPC scanner pings
const AI_SCANNER_COOLDOWN_MAX = 90.0  # s maximum wait between NPC scanner pings
const CHOICE_DISCOVERY = 2.5  # Scavenger draw toward scanner-discovered wreck beacons
const HAVEN_RESPAWN_DELAY = 8.0  # s between a loss and its replacement undocking
# Weapon platforms (PlatformController; HavenMarker.platforms): stationary ships round a station that
# turn to aim, built by the ship laws from PLATFORM_SEED (a heavy hull: its engine share turns it,
# it never moves), with every weapon kind but the lance. They fire on their faction's enemies and on
# whoever opens fire near them (a neutral station's: only those). Rounds come back on a timer; a
# platform lost is rebuilt after PLATFORM_RESPAWN_DELAY. Not prey: no ship sets out to hunt one
# (ShipControllerAI.scan_for_target), and none carries or pays a bounty (Bounty).
const PLATFORM_SCENE_PATH = "res://scenes/prefabs/agents/platform_agent.tscn"
const PLATFORM_HULL_SCENE = "res://scenes/prefabs/ships/platform.tscn"
const PLATFORM_SEED = {"type": 3, "size": 2.5, "tool_share": 0.55,
	"shares": {"structure": 0.62, "engine": 0.05, "reactor": 0.2, "capacitor": 0.13, "hold": 0.0},
	"tools": [["laser", 3], ["missile", 3], ["cannon", 3]], "modules": [["plating", 3], ["plating", 3], ["power_cell", 3], ["fire_control", 3]]}
const PLATFORM_RING_RADIUS = 700.0  # m from its station's centre, spread evenly round it
const PLATFORM_GUARD_RADIUS = 4000.0  # m from the platform: a ship opening fire on another within it is fired upon
const PLATFORM_CLEAR_SHOT = 80.0  # m (plus the ship's size) from its line of fire a ship not its foe holds its fire
const PLATFORM_REARM_INTERVAL = 120.0  # s for its magazines and racks to fill again
const PLATFORM_RESPAWN_DELAY = 600.0  # s of game time before a lost platform is rebuilt
const HAVEN_DOCK_TIME = 10.0  # s an NPC stays docked (selling, repairs) before undocking
const HAVEN_UNDOCK_CLEAR_RADIUS = 3500.0  # m: with an enemy this near its undock point (past a heavy laser's reach), a docked NPC waits
const HAVEN_DOCK_MAX_WAIT = 90.0  # s, at most, past its dock time (upkeep runs on meanwhile)
const STATION_UNDOCK_CLEARANCE = 40.0  # m over a placeholder haven's top (its dock point), and past its far corner where ships come out (DockableStation.get_undock_slot)
const STATION_UNDOCK_RING_HEIGHT = 0.25  # The undock ring's points lie up to this share of its radius above or below the station's level
const HAVEN_SPAWN_UNDOCK_SPREAD = 30.0  # s: an NPC spawned docked stays HAVEN_DOCK_TIME plus up to this, so a haven's ships leave one by one
const HAVEN_DOCK_DISTANCE = 250.0  # m from a station's undock point at which an NPC docks
const HAVEN_BEACON_RADIUS = 3000.0  # m: a haven's beacon
# Rock fields (SectorLayout), the same on every load: rocks of FIELD_ROCK_SCALE m, some big
# (FIELD_ROCK_BIG_CHANCE), within FIELD_ROCK_HEIGHT of the plane, clear of havens and each other.
const FIELD_ROCK_HEIGHT = 600.0  # m above and below the field's plane
const FIELD_ROCK_CLEARANCE = 600.0  # m kept clear round each station
const FIELD_ROCK_SCALE = [30.0, 70.0]
const FIELD_ROCK_BIG_SCALE = [120.0, 200.0]
const FIELD_ROCK_BIG_CHANCE = 0.2
const FIELD_ROCK_MODELS = [
	"res://assets/models/rocks/rock_01_6k.glb", "res://assets/models/rocks/rock_02_3k.glb",
	"res://assets/models/rocks/rock_03_4k.glb", "res://assets/models/rocks/rock_04_3k.glb",
	"res://assets/models/rocks/rock_05_4k.glb",
]
const FIELD_ROCK_SCENE = "res://scenes/prefabs/celestial/asteroid.tscn"
const EVO_SECTOR_ID = "sector_arena"  # Evolution's sector: Elace as it was (symmetric), apart (no one jumps there); its havens hold the evolving NPCs
const EVO_GAME_START_ID = "start_evolution"  # Evolution's run starts here (docked in EVO_SECTOR_ID); the game's at DEFAULT_GAME_START_ID
const EVO_FACTIONS = ["verdant", "violet", "freeport", "scavengers", "raiders", "syndicate", "xenohive"]  # Each keeps a gene pool
# The xenohive's drones grow with what they bring home: one more per XENOHIVE_MASS_PER_DRONE kg of cargo
# delivered (all time), up to XENOHIVE_DRONES_MAX extra. A fixed spawner for now; the hive does not grow.
const XENOHIVE_MASS_PER_DRONE = 5000.0  # kg
const XENOHIVE_DRONES_MAX = 3
const PRESET_WEIGHT_CLASSES = [["light", -0.5], ["medium", 0.5], ["heavy", 1.5], ["superheavy", 2.5], ["subcapital", INF]]  # Hull weight classes: niche size class (half-octaves of size) up to this; s under 0.84, 1.68, 3.36, 6.72, then up to LAW_SHIP_SIZE_MAX
const SUBCAPITAL_WEIGHT_CLASS = "subcapital"
const SUBCAPITAL_FAMILIES = ["fighter", "prospector", "trader"]  # Pirate (raider) and scavenger have no sub-capitals
const SUBCAPITAL_RESPAWN_DELAY = 300.0  # s between sub-capital respawns per faction
const SUBCAPITAL_WING_RADIUS = 1200.0  # m around a same-faction sub-capital for role-matched wingmen
const SUBCAPITAL_SKILL = 0.85  # AI skill for unranked sub-capital crews
# Wages (Wages): escorts take ESCORT_SHARE of their ward's sales; factions that pay patrol wages pay
# armed ships PATROL_WAGE_SHARE_PER_HOUR of their value an hour spent at their pickets, up to
# PATROL_WAGE_MAX_TIME between dockings.
const ESCORT_SHARE = 0.2  # Share of an NPC worker's cargo sales split among its escorts
const ESCORT_PAY_RANGE = 3000.0  # m from the ward, when it sells, to be paid
const ESCORT_RADIUS = 600.0  # m an escort orbits its ward at
const ESCORT_PICK_RANGE = 4000.0  # m within which an NPC takes a ward
const ESCORTS_PER_WARD = 1  # NPC escorts a ward takes (the player escorts besides)
const PLAYER_WING_MAX = 3  # NPCs that keep by the player at once in its wing (Interactions)
const AI_ESCORT_MIN_TEAMWORK = 0.8  # Teamwork gene from which an armed NPC takes wards
const AI_ESCORT_GUARD_FACTOR = 2.0  # Times its desire to take on whoever attacks its ward
const PATROL_WAGE_SHARE_PER_HOUR = 0.6
const PATROL_WAGE_MAX_TIME = 3600.0  # s
const NPC_MAX_LIFETIME = 900.0  # s; after this an NPC retires at its next dock (its record is kept)
# Times NPC_MAX_LIFETIME by weight class (ShipLaws.weight_class): a heavy hull is slow, and a life of
# the same length was a trip or two for it against many for a light one (era 57: superheavy traders).
const NPC_LIFETIME_BY_WEIGHT = {"light": 1.0, "medium": 1.15, "heavy": 1.35, "superheavy": 1.6, "subcapital": 2.2}
# Rank (Evolution): a faction's ships living from one haven are a group, ranked by renown, what they have
# won in this life (RENOWN_PER_KILL a kill, RENOWN_PER_ASSIST going to help a friend, RENOWN_PER_DAMAGE
# per hull point dealt). The first, with RENOWN_LEADER_MIN and a group to lead, is its leader: the
# others patrol near it (AI_FOLLOW_RADIUS) and join its fights. Renown can also put off retiring: the
# lifetime grows by NPC_LIFETIME_PER_RENOWN of itself per point, at most NPC_LIFETIME_MAX_FACTOR
# times (a ship that dies still dies).
const RENOWN_PER_KILL = 10.0
const RENOWN_PER_ASSIST = 2.0
const RENOWN_PER_DAMAGE = 0.02  # 500 hull dealt: as much as a kill
const RENOWN_LEADER_MIN = 10.0
const NPC_LIFETIME_PER_RENOWN = 0.05  # A kill: half as long again
const NPC_LIFETIME_MAX_FACTOR = 1.0  # Off (1): long lives slowed the turnover by a quarter; templates are the point
const AI_FOLLOW_RADIUS = 1000.0  # m round its leader a follower patrols
const AI_FOLLOW_MIN_TEAMWORK = 0.5  # A loner (teamwork gene under this) patrols on its own

# Evolution: each faction keeps its own gene pool, so the two drift apart. A genome is a ship
# (type, size, mass shares), its parts per slot, and (later) behaviour. Fitness is return on cost:
# (WP banked from salvage + kill bounties - repairs - upkeep) / (ship and parts value), minus 1 if
# the ship died. Repairs and upkeep make sitting docked a slow loss, not a free pass.
# The pool is an archive of niches (MAP-Elites): size class x role x laser range. Each niche keeps its
# best genome; a spawn picks a niche (softly by fitness, so near-equal ones all carry on), then
# re-flies its genome or a mutant. Fitness is noisy, so it is shrunk toward 0 by EVO_PRIOR_LIVES.
const EVO_WEAPON_ODDS = {"laser": 0.5, "missile": 0.25, "cannon": 0.25}  # A new weapon is of this kind this often
const EVO_REPAIR_COST_SHARE = 0.35  # A full repair costs this share of the hull's value (less for less)
const EVO_UPKEEP_PER_HOUR = 0.4  # Running costs: this share of the ship's value per hour alive (0.5 to era 57: most designs lost money)
# Combat niches (fighters, raiders, lancers: Genome.is_combat_role) are judged on the exchange: the
# value of enemy ships they destroyed counts toward fitness at this weight, next to what they earned
# and lost. Each hit is worth its share of the victim's hull times the victim's cost, credited only
# when the victim dies (and to attackers still flying): damage on a ship that gets away counts nothing.
const EVO_COMBAT_EXCHANGE_WEIGHT = 1.0
const EVO_MUTATION_LAYER_WEIGHTS = {"hull": 0.30, "loadout": 0.40, "behavior": 0.30}  # Isolated mutation layer per child
const EVO_PRIOR_LIVES = 2.0  # Fitness mean = sum / (lives + this)
# Archive places, proving and export rank a genome by a cautious estimate (PresetExporter.ranked): its
# shrunk mean less EVO_RANK_SE_WEIGHT standard errors, its lives' spread taken with EVO_PRIOR_LIVES lives
# of EVO_PRIOR_SD (one life's fitness spreads about 1.1 either way), so a lucky few lives do not take a niche.
const EVO_PRIOR_SD = 1.1
const EVO_RANK_SE_WEIGHT = 1.0
const EVO_SELECTION_TEMPERATURE = 0.2  # Niche pick weight = exp(fitness / this)
const EVO_REFLY_CHANCE = 0.25  # A spawn flies a niche's genome unchanged (to measure it again)
const EVO_IMMIGRANT_CHANCE = 0.05  # A spawn is a fresh random genome
const EVO_PROVING = true  # Proving mode: most spawns re-fly the archetypes' leading genomes until they have EVO_PROVE_LIVES lives (presets need the evidence)
const EVO_PROVE_REFLY_CHANCE = 0.7  # In proving mode: a spawn re-flies a leading genome short of its lives (a mutant otherwise; no immigrants)
const EVO_PROVE_LIVES = 10  # Lives that make a genome proven (tools/export_presets.gd --min-lives)
const EVO_PROVE_PER_ARCHETYPE = 3  # The fittest this many niche bests of each archetype (PresetExporter.archetype, both factions) are proved
const EVO_MUTATION_SIGMA = 0.08  # Log-normal step on each mutated gene
const EVO_SLOT_SHARE_SIGMA = 0.1  # Step on a hull's tool_share (how its slots split; ShipLaws.slot_counts)
const EVO_GENE_MUTATION_CHANCE = 0.4  # Per gene
const EVO_MACRO_MUTATION_CHANCE = 0.03  # A mutation with 5x the step
const EVO_PART_SWAP_CHANCE = 0.08  # Per slot: a different part (another kind or type, or empty)
const EVO_PILOT_STAKE_SHARE = 1.0  # An evolving pilot's wallet: this share of its ship's cost, plus its life's net takings (comfortable at first; losses make it desperate)
const EVO_EMPTY_SLOT_CHANCE = 0.15  # When a slot's part is picked anew, the chance it is left empty
const EVO_HARPOON_CHANCE = 0.15  # and that a tool slot gets a harpoon (a weapon otherwise)
const EVO_EXTRA_HARPOON_CHANCE = 0.05  # on a ship that has a harpoon already
const EVO_BEHAVIOR_START_LIVES = 150  # Behaviour genes start mutating once a faction has logged this many lives
const EVO_BEHAVIOR_RANGES = {  # Gene -> [min, max, default]
	"engage": [0.3, 4.0, 1.0],  # Desire at which it starts a fight (AI_ENGAGE_DESIRE)
	"disengage": [0.1, 3.0, 0.8],  # below which it breaks off (AI_DISENGAGE_DESIRE)
	"range": [0.3, 1.5, 1.0],  # Orbit distance as a share of its laser's optimal range
	"retreat_hull": [0.0, 0.8, 0.0],  # Hull share at which it runs home whatever the odds
	"pursuit": [0.0, 3.0, 1.0],  # Chases a runner while it would catch it within this share of its time to safety (AI_PURSUIT)
	"mercy": [0.0, 1.0, 0.5],  # Chance of letting a runner go that is not shooting back (AI_MERCY)
	"return_fire": [0.0, 1.0, 0.5],  # Chance, per flight, of shooting back while running (AI_RETURN_FIRE)
	"teamwork": [0.0, 2.0, 1.0],  # Times its desire to help a friend or join its leader; under AI_FOLLOW_MIN_TEAMWORK it trails no leader
	"caution": [0.0, 1.0, 0.5],  # Keeps clear of unseen enemies under this share of its engage desire (AI_AVOID_SHARE)
	"burn": [0.0, 0.8, 0.3],  # Share of its power kept from the afterburner for its weapons (AI_AFTERBURNER_RESERVE)
	"prospect": [0.0, 1.0, 0.0],  # At 0.5 or more, with a laser, a lance and a harpoon, it mines when it has nothing else to do
	"haul": [0.05, 1.0, 0.25],  # Goes home to sell once its hold is worth this share of its ship; a prospector once it is this share full (AI_HAUL_SHARE)
	"quiet": [0.0, 0.9, 0.3],  # Share of its thrust it cuts while keeping clear of an enemy that has not seen it (a lower signature)
	"trade": [0.0, 1.0, 0.0],  # At 0.5 or more, with no harpoon and no lance, it trades: buys where a station sells, sells where one buys (a trader)
}
# A trader seed's hull (ShipLaws shares): mostly hold.
const ESCORT_TRADER_PULL = 0.25  # An escort weighs a trader's distance by this when choosing its ward (ShipControllerAI _take_ward; 0.5 in era 58: traders died in 31% of lives)
const ESCORTS_PER_TRADER = 3  # NPC escorts a trader takes (ESCORTS_PER_WARD for other workers); 2 in era 59
const ESCORT_GUARD_DELAY_FACTOR = 0.4  # An escort decides this much sooner to turn on its ward's attacker, even mid-fight (ShipControllerAI _guard; era 59: traders died in 35% of lives, two thirds at the rival's hands)
const CARAVAN_RANGE = 3000.0  # m: traders of a faction bound for the same station this near travel as a caravan, at the slowest one's pace
const CARAVAN_CHECK = 2.0  # s between looks for caravan mates
const CARAVAN_WAIT = 120.0  # s a loaded trader musters outside its station for company, times half its teamwork gene (ShipControllerAI.start_muster; docked in era 59)
const CARAVAN_MUSTER_OFFSET = 400.0  # m out from the undock point where a trader musters
const CARAVAN_HURRY_DOCK = 2.0  # s a trader docked where its faction's caravan musters still takes before it comes out
const EVO_TRADER_SHARES = {"structure": 0.25, "engine": 0.2, "hold": 0.45, "reactor": 0.05, "capacitor": 0.05}
# Starting designs, guessed, planted in each pool's empty niches (Evolution.plant_seeds; Genome.seed_genome):
# prospectors and escorts for the factions, raiders, and the xenohive's drones, gatherers and wardens.
const EVO_FACTION_SEEDS = [
	{"type": 2, "size": 1.0, "tools": ["laser", "harpoon"], "modules": ["lance", "plating"], "behavior": {"prospect": 1.0, "engage": 2.0, "retreat_hull": 0.4}},
	{"type": 1, "size": 0.7, "tools": ["laser", "harpoon"], "modules": ["lance", "thruster"], "behavior": {"prospect": 1.0, "engage": 2.5, "retreat_hull": 0.5}},
	{"type": 2, "size": 1.2, "tools": [["laser", 2], ["laser", 2]], "modules": [["plating", 2], "sensor"], "behavior": {"teamwork": 2.0, "engage": 0.8}},
	# Super-heavies (PRESET_WEIGHT_CLASSES): a gun line, a big prospector, a salvage tug
	{"type": 4, "size": 6.0, "tools": [["laser", 3], ["laser", 3], ["missile", 3], ["laser", 2]], "modules": [["plating", 3], ["power_cell", 3]], "behavior": {"teamwork": 1.5, "engage": 0.8}},
	{"type": 4, "size": 5.0, "tools": [["laser", 3], "harpoon", ["laser", 2]], "modules": [["lance", 3], ["plating", 3]], "behavior": {"prospect": 1.0, "engage": 2.0, "retreat_hull": 0.4}},
	{"type": 4, "size": 4.0, "tools": ["harpoon", "harpoon"], "modules": [["plating", 3], ["thruster", 3]], "behavior": {"engage": 0.5, "haul": 0.5}},
	# Traders (haulers: the trade gene, big holds), one per weight class
	{"type": 1, "size": 0.6, "shares": EVO_TRADER_SHARES, "tools": [], "modules": ["thruster"], "behavior": {"trade": 1.0, "engage": 3.0, "retreat_hull": 0.6}},
	{"type": 2, "size": 1.2, "shares": EVO_TRADER_SHARES, "tools": [], "modules": [["plating", 2]], "behavior": {"trade": 1.0, "engage": 3.0, "retreat_hull": 0.5}},
	{"type": 3, "size": 2.4, "shares": EVO_TRADER_SHARES, "tools": [["laser", 2]], "modules": [["plating", 3]], "behavior": {"trade": 1.0, "engage": 2.5, "retreat_hull": 0.5}},
	{"type": 4, "size": 6.0, "shares": EVO_TRADER_SHARES, "tools": [["laser", 3]], "modules": [["plating", 3], ["thruster", 3]], "behavior": {"trade": 1.0, "engage": 2.5, "retreat_hull": 0.4}},
	# Sub-capitals: combat flagship, heavy prospector, bulk freighter (verdant/violet only; not raiders)
	{"type": 4, "size": 14.0, "tools": [["laser", 3], ["laser", 3], ["cannon", 3], ["missile", 3], ["missile", 3]], "modules": [["plating", 3], ["power_cell", 3], ["sensor", 3]], "behavior": {"teamwork": 1.5, "engage": 0.8}},
	{"type": 4, "size": 12.0, "tools": [["laser", 3], ["laser", 3], "harpoon", "harpoon"], "modules": [["lance", 3], ["lance", 3], ["plating", 3], ["thruster", 3]], "behavior": {"prospect": 1.0, "engage": 2.0, "retreat_hull": 0.4}},
	{"type": 4, "size": 14.0, "shares": EVO_TRADER_SHARES, "tools": [["laser", 3], ["laser", 3], ["missile", 3]], "modules": [["plating", 3], ["thruster", 3]], "behavior": {"trade": 1.0, "engage": 2.5, "retreat_hull": 0.4}},
]
const EVO_SEEDS = {
	"verdant": EVO_FACTION_SEEDS,
	"violet": EVO_FACTION_SEEDS,
	"raiders": [
		{"type": 1, "size": 0.7, "tools": ["laser", "harpoon"], "modules": ["afterburner", "plating"], "behavior": {"engage": 0.7, "mercy": 0.1, "pursuit": 2.0}},
		{"type": 2, "size": 1.0, "tools": ["laser", "harpoon"], "modules": [["lance", 2], "afterburner"], "behavior": {"engage": 0.8, "mercy": 0.2}},
		{"type": 2, "size": 1.3, "tools": [["cannon", 2], "harpoon"], "modules": [["plating", 2], ["afterburner", 2]], "behavior": {"engage": 0.8}},
		{"type": 4, "size": 5.0, "tools": [["cannon", 3], "harpoon", ["cannon", 3], ["laser", 2]], "modules": [["plating", 3], ["afterburner", 3]], "behavior": {"engage": 0.8}},
	],
	"xenohive": [
		{"type": 1, "size": 0.5, "tools": ["laser"], "modules": ["thruster"], "behavior": {"teamwork": 2.0, "engage": 0.6}},
		{"type": 1, "size": 0.7, "tools": ["harpoon", "laser"], "modules": ["plating", "thruster"], "behavior": {"engage": 2.5, "retreat_hull": 0.5}},
		{"type": 2, "size": 1.5, "tools": [["laser", 2], "laser"], "modules": ["lance", ["plating", 2]], "behavior": {"engage": 0.6, "teamwork": 1.5}},
		{"type": 4, "size": 6.0, "tools": [["laser", 3], ["laser", 3], ["laser", 3]], "modules": [["lance", 3], ["plating", 3]], "behavior": {"engage": 0.6, "teamwork": 1.5}},
	],
}
const EVO_GENOME_MEMORY = 3000  # Genomes whose records are kept (elites and live ones always are)
const EVO_REPORT_INTERVAL = 300.0  # s of game time between console reports
const EVO_LOG_LEVEL = 2  # Console: 0 nothing, 1 deaths and reports, 2 every birth, dock, sale and kill
# Evolution mode's data, all of it under EVOLUTION_DIR and nothing of it anywhere else: its save
# (GameStateManager, mode "evolution"), backups, life logs and the status the debug overlay reads.
# The game (mode "play") saves to GameStateManager.PLAY_SAVE_DIR and never reads any of it.
const EVOLUTION_DIR = "user://evolution/"
const EVOLUTION_BACKUPS_DIR = "user://evolution/backups/"
const EVOLUTION_STATUS_FILE = "user://evolution/status.json"  # Written by tools/evolution_sim.gd as it runs
const EVOLUTION_STOP_FILE = "user://evolution/stop"  # Its presence asks the run to save and end (the overlay's STOP)
const EVOLUTION_SIM_SCRIPT = "res://tools/evolution_sim.gd"
const EVOLUTION_SIM_SPEED = 8.0  # Time scale the overlay runs it at
const EVOLUTION_STOP_WAIT = 60.0  # s the overlay waits for a stopped run to save and end before killing it
const EVO_LOG_DIR = "user://evolution/logs/"  # One .jsonl per evolution run: every life, in full


# ==================================================================================================
# SECTORS, DOCKING AND JUMPS
# ==================================================================================================

# Jumps between sectors: the player jumps (fuel, routes on the HUD); NPCs do not (each sector has its
# own havens' population; travellers come in to any connected sector with traffic_weight > 0). Off, the HUD shows no
# routes or jump toggle and a jump request is refused; the debug overlay's JUMP page still works. A
# var so tests can exercise both (pre-run hook).
var jumps_enabled: bool = true

const DOCKING_PROMPT_RADIUS: float = 500.0  # m; the dock prompt appears
const DOCKING_ACTION_RADIUS: float = 300.0  # m; dock / jump works
const SECTOR_JUMP_ARRIVAL_RADIUS: float = 50000.0  # m; arrival shell for route jumps
const JUMP_ARRIVAL_SCATTER: float = 0.3  # Arrivals land on the side facing the source system, scattered this much
const REFERENCE_ORIGIN: Vector3 = Vector3(0, 0, 0)  # Elace system global_position (nebula reference)

const JUMP_ALIGNMENT_MAX_DEVIATION_DEG = 5.0  # Heading error allowed before jumping
const JUMP_ALIGNMENT_FULL_THRUST_SCALE = 1.0

# Jump transition.
const JUMP_ACCEL_DURATION: float = 3.0  # s
const JUMP_FADE_DURATION: float = 3.0  # s
const JUMP_TRANSITION_RIG_NODE_NAME: String = "JumpTransitionRig"
const JUMP_TRANSITION_DEFAULT_DIRECTION: Vector3 = Vector3(0, 0, -1)
const JUMP_TRANSITION_LOAD_TIMEOUT_SEC: float = 1.5

# Travel time by the pair of sector types. A sector is a whole star system (star, planets, moons,
# companion stars) or a patch of deep space; bodies inside a system are flown to, not jumped to.
const JUMP_TRAVEL_DURATION: float = 20.0  # Any other pair
const JUMP_DURATION_SYSTEM_SYSTEM: float = 30.0
const JUMP_DURATION_ANY_DEEP_SPACE: float = 15.0

# Starsphere sprites of stars this close (galactic units) to the current system's global_position
# are hidden: those stars are in the sector itself (Lywin's companions).
const STARSPHERE_OWN_SYSTEM_RADIUS: float = 100000.0


func get_jump_travel_duration(type_a: String, type_b: String) -> float:
	var a = type_a.to_lower()
	var b = type_b.to_lower()
	if a == "deep_space" or b == "deep_space":
		return JUMP_DURATION_ANY_DEEP_SPACE
	if a == "system" and b == "system":
		return JUMP_DURATION_SYSTEM_SYSTEM
	return JUMP_TRAVEL_DURATION


func get_reference_origin_offset(world_position: Vector3) -> Vector3:
	return REFERENCE_ORIGIN - world_position


# ==================================================================================================
# SOUND
# ==================================================================================================

const MUSIC_AMBIENT_VOLUME_DB = -8.0  # Space ambient soundtrack (AmbientMusic)
const MUSIC_AMBIENT_FADE_IN = 6.0  # s
const MUSIC_SILENT_DB = -60.0
const MUSIC_CROSSFADE = 4.0  # s from one of the sector's tracks to the next (AmbientMusic: calm, danger, combat)

# Sound effects (SoundEffects plays the slots of database/sounds/sound_bank.tres). World sounds are
# heard from the player's ship (the camera's when there is none), turned the camera's way.
const SOUND_EFFECTS_VOLUME_DB = -6.0  # Every effect, on top of its file's own loudness
const SOUND_AMBIENT_FADE = 2.0  # s an "ambient" slot (SoundBank: the jump's travel) fades in and out
const SOUND_UNIT_SIZE = 80.0  # m within which a world sound plays at full loudness
const SOUND_MAX_DISTANCE = 3000.0  # m beyond which a world sound is not played at all
const SOUND_MAX_VOICES = 24  # World sounds at once; more are dropped
const SOUND_REPEAT_GAP = 0.06  # s: the same slot from the same source plays at most this often
const SOUND_ENGINE_MAX_GAIN = 0.85  # The engine loop's loudness at top speed (linear, of the file's own); in proportion to speed, silent standing still
const SOUND_ENGINE_OTHERS_SHARE = 0.5  # Other ships' engines play at this share of the player's loudness
const SOUND_AFTERBURNER_PITCH = 1.35  # The engine's pitch while the afterburner burns
const SOUND_AFTERBURNER_PITCH_TIME = 0.4  # s to pitch up (and back down)
const SOUND_LASER_HUM_GAIN = 0.3  # A laser's hum while on (linear, of the file's own): low
const SOUND_REEL_GAIN = 0.6  # The harpoon winch while it turns
const SOUND_LOOP_FADE = 0.3  # s for a carried loop (laser hum, winch, leak) to come up or die away
const SOUND_LEAK_GAIN = 0.5  # A ship's fuel leaks hissing (linear, of the file's own)
const SOUND_LOOP_CARRIERS = 8  # Ships and missiles whose loops play at once, the nearest (within SOUND_MAX_DISTANCE); the rest are stopped
const SOUND_LOOP_SILENT = 0.002  # A loop quieter than this (linear) is stopped rather than played unheard
const SOUND_ALERT_GAP = 1.0  # s: a notice with no source (hostile detected, hostile aware) plays at most this often
const SOUND_HULL_CRITICAL_SHARE = 0.25  # The player's hull at or below this share of full: the hull_critical alarm, once each time it drops there
const MSAA_LEVELS = ["off", "2x", "4x", "8x"]  # Settings "msaa" (WorldRendering)
const MSAA_MODES = {"off": Viewport.MSAA_DISABLED, "2x": Viewport.MSAA_2X, "4x": Viewport.MSAA_4X, "8x": Viewport.MSAA_8X}
const SHADOW_RANGE_LEVELS = ["off", "low", "medium", "high"]  # Settings "shadows" (WorldRendering / SectorShadowLight)
const SHADOW_RANGE_DISTANCES = {
	"off": 0.0,
	"low": 150.0,
	"medium": 250.0,
	"high": 350.0,
}
const SHADOW_QUALITY_LEVELS = ["low", "medium", "high"]  # Settings "shadow_quality" (WorldRendering / SectorShadowLight)
const SHADOW_QUALITY_PRESETS = {
	"low": {"mode": DirectionalLight.SHADOW_ORTHOGONAL, "bias": 0.005, "normal_bias": 0.03, "split_1": 0.30, "split_2": 0.52, "split_3": 0.75},
	"medium": {"mode": DirectionalLight.SHADOW_PARALLEL_2_SPLITS, "bias": 0.005, "normal_bias": 0.03, "split_1": 0.30, "split_2": 0.52, "split_3": 0.75},
	"high": {"mode": DirectionalLight.SHADOW_PARALLEL_4_SPLITS, "bias": 0.005, "normal_bias": 0.03, "split_1": 0.15, "split_2": 0.35, "split_3": 0.65},
}
const FRAME_CAP_STEPS = [0, 60, 30]  # Settings "frame_cap": Engine.target_fps (0: none)
const VOLUME_STEPS = [1.0, 0.75, 0.5, 0.25, 0.0]  # The music and effects volume buttons (Options) cycle through these (0: off)


# ==================================================================================================
# UI COLOURS
# ==================================================================================================

const UI_SCALE_STEPS = [1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 0.5, 0.6, 0.7, 0.8, 0.9]  # The UI SCALE option (UiScale) cycles through these: 1.0 for a 12" 1366x768, more for denser screens (phones), less for large desktop monitors
const UI_SCALE_MIN = 0.5  # UiScale holds the factor between these
const UI_SCALE_MAX = 1.5
const UI_SCALE_BASE_HEIGHT_IN = 5.88  # Inches tall the 12" 1366x768 screen the UI is drawn for is (UiScale.auto_factor)
const UI_SCALE_AUTO_MAX = 1.5  # The most a phone's first UI scale is (UiScale.auto_factor): a full match (about 2.2 on a 6" phone) crowds the HUD
const RENDER_SCALE_STEPS = [1.0, 0.75, 0.5, 0.25]  # Render resolution shares the HUD's render scale button cycles through

# HUD announcements (Announcements): fading labels stacked up from ANNOUNCE_ANCHOR (share of the
# screen height, from the top), newest at the bottom.
const ANNOUNCE_COLORS = {"info": Color(0.75, 1.0, 0.8), "warning": Color(1.0, 0.8, 0.35), "danger": Color(1.0, 0.35, 0.3)}
const ANNOUNCE_HOLD = 2.5  # s at full strength
const ANNOUNCE_FADE = 1.5  # s fading out
const ANNOUNCE_MAX = 5  # Shown at once; the oldest goes first
const ANNOUNCE_ANCHOR = 0.62  # The newest's bottom edge, as a share of the screen height
const ANNOUNCE_GAP = 4.0  # px between two
const ANNOUNCE_SLIDE_RATE = 12.0  # How fast pushed ones slide up to their places (1/s)
# Selected-target bracket.
const UI_SWITCH_ON_MODULATE = Color8(255, 230, 89, 255)  # An ON/OFF switch that is on: its words yellow (HUD, options, map filters, interactions)
const UI_SWITCH_OFF_MODULATE = Color8(140, 140, 140, 255)  # and off: grey
const COLOR_UI_TARGET_SELECTED = Color(1.0, 0.9, 0.35, 1.0)  # Yellow: the selected target, anything not hostile, wrecks included
# Unselected targets' marks and labels. Ships and stations by their side to the player only, not
# their factions' colours: green allied (standing friendly), white-grey neutral, red hostile
# (attacking it on sight, a refused dock). The xenohive's ships and hives are always purple,
# whatever their mood. Everything else by its kind.
const COLOR_UI_TARGET_HOSTILE = Color(1.0, 0.22, 0.12, 1.0)  # Red
const COLOR_UI_TARGET_ALLIED = Color(0.35, 1.0, 0.45, 1.0)  # Green
const COLOR_UI_WING = Color(1.0, 0.84, 0.25, 1.0)  # Gold: player's wingmen (filled diamonds, arrows, map icons)
const COLOR_UI_TARGET_SIDE_NEUTRAL = Color(0.88, 0.9, 0.92, 1.0)  # White-grey
const COLOR_UI_XENOHIVE = Color(0.72, 0.38, 1.0, 1.0)  # Purple: the xenohive (XENOHIVE_FACTION)
const XENOHIVE_FACTION = "xenohive"
const COLOR_UI_BEACON = Color(1.0, 0.75, 0.3, 1.0)  # Amber: beacons (SectorLayout); a faction's patrol beacon takes its side's colour instead
const COLOR_UI_DISCOVERY = Color(0.25, 0.92, 0.95, 1.0)  # Cyan: temporary Active Scanner discovery beacons
const COLOR_UI_DISTRESS = Color(1.0, 0.12, 0.08, 1.0)  # Red: a mayday's beacon, its mark filled
const UI_DISTRESS_FILL_ALPHA = 1.0
const HUD_SHIP_MARK_SCALE_BY_WEIGHT = {"light": 1.0, "medium": 1.25, "heavy": 1.5, "superheavy": 1.75, "subcapital": 2.0}
const HUD_PLATFORM_MARK_SCALE = 0.5  # Fraction of station rectangle size for weapon platforms
const COLOR_UI_BODY = Color(0.95, 0.92, 0.8, 1.0)  # Pale sand: stars, planets, moons
const COLOR_UI_ROCK = Color(0.8, 0.65, 0.5, 1.0)  # Tan: rocks
const COLOR_UI_PICKUP = Color(1.0, 0.5, 0.9, 1.0)  # Pink: ore chunks and loose lances
const COLOR_UI_TARGET_NEUTRAL = Color(0.85, 0.85, 0.85, 0.95)  # Light grey: anything else
const COLOR_UI_WRECK = Color(0.55, 0.55, 0.55, 0.9)  # Grey: wrecks
const UI_UNAWARE_DIM = 0.55  # A live ship that has not detected the player shows its colour this bright
const UI_UNAWARE_ALPHA = 0.85  # and this opaque (its mark only: labels stay readable)
const UI_CELESTIAL_ALPHA = 0.45  # Marks on rocks, planets and the like are this faint
const UI_WORKED_OUT_ALPHA = 0.35  # A worked-out rock's mark, fainter still (times UI_CELESTIAL_ALPHA): no ore to lance
# The HUD's looks (the HUD LOOK button, Settings "hud_preset"): `tint` multiplies the HUD's own
# parts, not its windows nor prompts (grey: less contrast against space), `saturation` grades the marks' colours (1 as they are, 0 grey).
const HUD_PRESETS = {
	"standard": {"tint": Color(1, 1, 1), "saturation": 1.0, "alpha": 1.0},
	"soft": {"tint": Color(0.62, 0.62, 0.64), "saturation": 0.45, "alpha": 1.0},
	"dim": {"tint": Color(0.36, 0.36, 0.38), "saturation": 0.3, "alpha": 0.6},  # Barely there: for watching the scene
}
const HUD_PRESET_ORDER = ["standard", "soft", "dim"]
# Groups a piece of scenery under a sector's AmbientVisuals leaves: what the HUD targets, the
# autopilot avoids, sensors and tools look for.
const AMBIENT_STRIPPED_GROUPS = ["agent_body", "Agents", "asteroid", "beacon", "celestial", "dockable_station", "faction_station",
	"hazard", "jump_point", "megastructure", "mineable", "obstacle", "ore_chunk", "loose_lance", "wreck"]


static func hud_preset(name: String) -> Dictionary:
	return HUD_PRESETS.get(name, HUD_PRESETS.standard)


# Unselected marks fade with distance from the player, never out of sight.
const HUD_MARK_FADE_NEAR = 3000.0  # m: full strength within
const HUD_MARK_FADE_FAR = 40000.0  # m: HUD_MARK_FADE_MIN beyond
const HUD_MARK_FADE_MIN = 0.35

# Jump route brackets, by sector type.
const COLOR_UI_JUMP_ROUTE = Color(0.0, 0.7, 1.0, 1.0)  # Fallback
const COLOR_UI_JUMP_SYSTEM = Color(0.95, 0.65, 0.15, 1.0)  # Warm gold
const COLOR_UI_JUMP_DEEP_SPACE = Color(0.5, 0.5, 0.9, 1.0)  # Slate blue


func get_jump_type_color(sector_type: String) -> Color:
	match sector_type.to_lower():
		"system":
			return COLOR_UI_JUMP_SYSTEM
		"deep_space", "hazard_zone":
			return COLOR_UI_JUMP_DEEP_SPACE
		_:
			return COLOR_UI_JUMP_ROUTE
