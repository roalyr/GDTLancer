# Agent: a physical space vessel (RigidBody, 6DOF thrust flight) driven by a player or AI controller.

extends RigidBody
const Interp = preload("res://src/core/utils/interp.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const StepCache = preload("res://src/core/utils/step_cache.gd")

signal decoy_launched(decoy)  # A decoy flare thrown at an incoming missile (SoundEffects)

# --- Core State & Identity ---
var agent_type: String = ""
var template_id: String = ""
var agent_uid = -1
var interaction_radius: float = 150.0
var faction: String = ""  # TemplateDatabase.factions id; the player's is "player"
var _grudges: Dictionary = {}  # Instance ids of ships that shot this one: enemies whatever their faction
var _hit_by_player: bool = false  # The player has hit it (its faction's standing paid for that once)
var _provoked_player: bool = false  # True if the player's first hit was self-defense against this ship
var bounties: Dictionary = {}  # Bounty postings on this ship: faction -> WP (the player's are in GameState)
var bounty_paid: float = 0.0  # A wreck: what its killer was paid for it (Bounty.on_kill)
var _last_hit_by = null  # weakref to the ship that hit it last: the killer, when it becomes a wreck
var ship_template = null  # ShipTemplate this agent flies
var evo_uid: String = ""  # Arena NPCs: their life in Evolution
var ship_variant: String = ""  # Variant tag from faction roster (e.g. "raider", "stealth")
var pilot_level: int = -1  # PilotLevel (Constants PILOT_LEVELS), -1 for none (the player, platforms, evolution's runs)
var is_platform: bool = false  # A weapon platform (PlatformController): turns, never moves; no one's prey
var weight_class: String = ""  # Cached ShipLaws.weight_class(ship_template.mass / LAW_SHIP_REF_MASS)
var wallet: float = 0.0  # WP a non-evolving NPC has (random at spawn; see get_funds)
var cargo_cost: float = 0.0  # Purchase cost of trade cargo carried (NPCs; escorts share the margin)
var _fit_override: Dictionary = {}  # A fit given at spawn (evolving NPCs' genomes); otherwise random

# --- Hull & Power ---
var hull: float = 0.0
var hull_max: float = 0.0
var power: float = 0.0
var power_max: float = 0.0
var power_regen: float = 0.0
var is_docked: bool = false  # Inside a station: out of the world (unseen, no collision, undetected)
var _undocked_collision: Array = []  # [layer, mask] to restore on undocking
var is_wreck: bool = false  # Hull reached zero: no thrust or AI; drifts until stripped and cleared away (Constants WRECK_*).
var wreck_time_ms: int = 0  # When it became a wreck

# Bounds of the ship's visual model in body space; used to place hit effects on the hull.
var hull_bounds: AABB = AABB(Vector3(-5, -5, -5), Vector3(10, 10, 10))

# --- Cargo & Salvage ---
var cargo: Dictionary = {}  # Commodity or part id -> units in the hold
var cargo_ammo: Dictionary = {}  # Part id -> [rounds left per unit] (PartAmmo)
var cargo_capacity: int = 0  # Units
var salvage: Dictionary = {}  # Wrecks only: commodity id -> units left to strip

const CollisionHull = preload("res://src/core/agents/components/collision_hull.gd")
const LanceController = preload("res://src/core/agents/components/lance_controller.gd")
const MeshLod = preload("res://src/core/agents/components/mesh_lod.gd")
const ModelLooks = preload("res://src/scenes/game_world/models/model_looks.gd")
const ShipModel = preload("res://src/scenes/game_world/models/ship_model.gd")
const ViewDetail = preload("res://src/core/agents/components/view_detail.gd")
const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const PartAmmo = preload("res://src/core/systems/part_ammo.gd")
const Standing = preload("res://src/core/systems/standing.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const CombatAssessment = preload("res://src/core/systems/combat_assessment.gd")

# --- Fit ---
var fit: Dictionary = {}  # ShipFit fit: parts per slot. The player's lives in GameState.player_fit.
var fit_stats: Dictionary = {}  # ShipFit.compute_stats(): hull, power, cargo, thrust and mass with the fit
const FuelLeakScene = preload("res://scenes/prefabs/effects/fuel_leak.tscn")
const HullSmoulderScene = preload("res://scenes/prefabs/effects/hull_smoulder.tscn")
const HullScars = preload("res://src/core/agents/effects/hull_scars.gd")
const DamageTrailScene = preload("res://scenes/prefabs/effects/damage_trail.tscn")
const LaserHitEffect = preload("res://src/core/agents/effects/laser_hit_effect.gd")
const WreckExplosionScene = preload("res://scenes/prefabs/effects/wreck_explosion.tscn")
var _damage_toward_leak := 0.0
var _engine_activity := 0.0  # Smoothed engine thrust fraction, 0..1 (a missile's exhaust; the AI's coasting estimate)
var _engine_loudness := 0.0  # Smoothed engine signature share, 0..1: thrust by speed along it (get_engine_loudness)
var _engine_thrust := Vector3.ZERO  # Smoothed engine thrust in ship space (nose -Z), length 0..1: which nozzles burn
const DecoyScript = preload("res://src/core/agents/components/decoy.gd")
const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
const Partnership = preload("res://src/core/systems/partnership.gd")
const Relation = preload("res://src/core/systems/relation.gd")
const WorldRendering = preload("res://src/scenes/game_world/world_rendering.gd")
var decoys: int = 0  # Decoy launcher charges left (fit_stats decoy_charges when full)
var decoys_enabled: bool = true  # Decoy launcher toggle (HUD ButtonDecoy)
var repair_kits: int = 0  # Field Repairer charges left (fit_stats repair_kits when full)
var pd_ammo: int = 0  # Point Defense autocannon rounds left (fit_stats pd_ammo when full)
var pd_enabled: bool = true  # Point Defense autocannon toggle (HUD ButtonPD)
var _repair_buffer: float = 0.0  # Remaining HP from the currently active repair kit
var _despawning: bool = false
var afterburner_lit: bool = false  # Afterburner on: extra thrust, power drain, a hot plume
var repairer_active: bool = false  # Field repairer actively patching the hull
var _decoy_watch := 0.0  # s to the next look for missiles coming in
var _leaks: Array = []
var _smoulders: Array = []  # HullSmoulder spots, oldest first
var _hull_scars = null  # HullScars under the visual root
var _mesh_lods: Array = []  # MeshLod nodes attached to the ship's model
var _pending_hull: CollisionShape = null  # The collision shape until it is added (deferred); freed with the body if it never was
var _interp_prev: Transform = Transform.IDENTITY
var _interp_curr: Transform = Transform.IDENTITY
var _interp_ready: bool = false
var _damage_trails: Array = []  # DamageTrail nodes: one per Constants.DAMAGE_TRAIL_HULL_STEP of hull lost
var _last_hit: Array = []  # [world point, outward] of the latest hit: where a new damage trail starts

func is_player() -> bool:
	return agent_type == "player"

# --- Component References ---
var movement_system: Node = null
var navigation_system: Node = null


# --- Initialization ---
# Called externally (e.g., by WorldManager) after instancing and adding to tree
func initialize(template: AgentTemplate, overrides: Dictionary = {}, p_agent_uid: int = -1):
	if not template is AgentTemplate:
		printerr("AgentBody Initialize Error: Invalid template for ", self.name)
		return

	self.template_id = overrides.get("template_id")
	self.agent_type = overrides.get("agent_type")
	self.agent_uid = p_agent_uid
	self.faction = "player" if is_player() else str(overrides.get("faction", template.faction))
	var ship_template_id: String = str(overrides.get("ship_template_id", template.ship_template_id))
	self.evo_uid = str(overrides.get("evo_uid", ""))
	self.ship_variant = str(overrides.get("ship_variant", ""))
	self.pilot_level = int(overrides.get("pilot_level", -1))
	self.is_platform = bool(overrides.get("platform", false))
	_fit_override = overrides.get("fit", {})

	movement_system = get_node_or_null("MovementSystem")
	navigation_system = get_node_or_null("NavigationSystem")

	if not is_instance_valid(movement_system) or not is_instance_valid(navigation_system):
		printerr(
			"AgentBody Initialize Error: Failed to get required component nodes for '",
			self.name,
			"'."
		)
		return

	var move_params = _get_movement_params_from_ship(ship_template_id)
	var nav_params = {
		"orbit_kp": overrides.get("orbit_kp", 3.0),
		"orbit_ki": overrides.get("orbit_ki", 0.1),
		"orbit_kd": overrides.get("orbit_kd", 0.5)
	}

	_init_fit()
	if not is_player():
		wallet = float(overrides.get("wallet", randf() * Constants.AI_WALLET_MAX_SHARE * get_value()))
	_init_hull_and_power()

	movement_system.initialize_movement_params(move_params)
	_apply_fit_to_movement()  # Movement params set the bare hull's thrust and mass; use the fitted ones.
	navigation_system.initialize_navigation(nav_params, movement_system)
	
	# Instance the ship visual scene if defined in the template
	if is_instance_valid(ship_template):
		weight_class = ShipLaws.weight_class(float(ship_template.mass) / Constants.LAW_SHIP_REF_MASS)
		if weight_class == Constants.SUBCAPITAL_WEIGHT_CLASS and not is_in_group("subcapital"):
			add_to_group("subcapital")
		if ship_template.ship_scene != null:
			var ship_visual = ship_template.ship_scene.instance()
			var model_node = get_node_or_null("Model")
			if model_node:
				model_node.scale = Vector3.ONE * ship_template.model_scale  # Before the collision hull, which takes the scale
				var paint_path: String = TemplateDatabase.factions.get(faction, {}).get("hull_material", "")
				ModelLooks.dress(ship_visual, load(paint_path) if paint_path != "" else null)  # The faction's paint; before MeshLod, whose levels copy it
				model_node.add_child(ship_visual)
				if ship_visual is Spatial:
					ship_visual.visible = true
				_add_collision_hull(ship_visual, model_node.transform * ship_visual.transform)
				_measure_hull_bounds(ship_visual)
				_view_band = Constants.VIEW_CLOSE if is_player() else Constants.VIEW_FAR
				var detail = ViewDetail.attach(self, get_apparent_radius())
				detail.connect("band_changed", self, "_on_view_band_changed")
				_mesh_lods = MeshLod.attach(ship_visual, detail)  # One view band for the model, scars and effects
				var hit_fx_on: bool = Settings.hit_effects_shown_for(self)
				if hit_fx_on:  # Off (Options): shots land on the convex hull, no scars
					CollisionHull.add_hit_surface(self, ship_visual)  # Where shots land: the plating, not the hull round it
					_set_hit_surface_enabled(_should_enable_hit_surface())
				_mount_parts()  # After the collision hull and hit surface: fitted parts are looks, not hull
				_place_lances()  # Place lance controllers on the model's dedicated Lance hardpoints now that the model is in
				_hull_scars = HullScars.new(interaction_radius / Constants.HULL_SCAR_REFERENCE_RADIUS, int(Settings.get_option("max_hull_marks")))
				_hull_scars.set_enabled(hit_fx_on)
				ship_visual.add_child(_hull_scars)
				if is_player():
					_hull_scars.import_scars(GameState.player_hull_scars)
					if _hull_scars.visible:
						_hull_scars.sync_slag_to_scars()
			else:
				printerr("AgentBody Error: 'Model' node not found!")
		else:
			printerr("AgentBody Error: ship_template.ship_scene is null for template_id: ", ship_template.template_id)
	else:
		printerr("AgentBody Error: ship_template is null! Cannot instance ship visual.")

	var ai_controller = get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	if is_instance_valid(ai_controller) and ai_controller.has_method("initialize"):
		ai_controller.initialize({
			"patrol_center": overrides.get("patrol_center", global_transform.origin),
			"home_point": overrides.get("home_point", global_transform.origin),
			"skill": float(overrides.get("skill", template.skill)),
			"judgement": PilotLevel.judgement_for(pilot_level),
			"havens": overrides.get("havens", {}),
			"behavior": overrides.get("behavior", template.behavior),
			"job_override": str(overrides.get("job_override", "")),
			"docked_at": overrides.get("docked_at", null),
		})

	if Constants.VERBOSE_RUNTIME_LOGS:
		print(
			"AgentBody '",
			self.name,
			"' initialized with ship '",
			ship_template_id,
			"' using template '",
			self.template_id,
			"'."
		)


# The body's collision shape: the convex hull of the ship's model (its lowest level of detail),
# placed by `to_body`. A CollisionShape the ship scene has is moved onto the body (its own shape kept
# if no hull can be built); a scene without one gets one.
func _add_collision_hull(ship_visual: Node, to_body: Transform) -> void:
	var holder: CollisionShape = null
	for child in ship_visual.get_children():
		if child is CollisionShape:
			holder = child
			ship_visual.remove_child(child)
			break
	var hull_shape = CollisionHull.shape_for(ship_visual, to_body)
	if holder == null:
		if hull_shape == null:
			printerr("AgentBody: no collision hull for ", ship_template.template_id)
			return
		holder = CollisionShape.new()
		holder.name = "CollisionShape"
	if hull_shape != null:
		holder.shape = hull_shape
		holder.transform = Transform.IDENTITY
	_pending_hull = holder
	call_deferred("_add_pending_hull")


func _add_pending_hull() -> void:
	if is_instance_valid(_pending_hull):
		add_child(_pending_hull)
	_pending_hull = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(_pending_hull) and _pending_hull.get_parent() == null:
		_pending_hull.free()  # Freed before the deferred add: it would be left over


# Resolves and caches the ship template, returning its movement parameters.
# Falls back to Constants defaults if the ship template is unavailable.
func _get_movement_params_from_ship(ship_template_id: String) -> Dictionary:
	ship_template = null
	if is_instance_valid(GlobalRefs.asset_system):
		ship_template = GlobalRefs.asset_system.get_ship_template(ship_template_id)

	if is_instance_valid(ship_template):
		interaction_radius = ship_template.interaction_radius
		return {
			"mass": ship_template.mass,
			"linear_thrust": ship_template.linear_thrust,
			"angular_thrust": ship_template.angular_thrust,
			"alignment_threshold_angle_deg": ship_template.alignment_threshold_angle_deg
		}
	else:
		if Constants.VERBOSE_RUNTIME_LOGS:
			print("AgentBody: No ship template '", ship_template_id, "', using defaults.")
		return {
			"mass": Constants.DEFAULT_SHIP_MASS,
			"linear_thrust": Constants.DEFAULT_LINEAR_THRUST,
			"angular_thrust": Constants.DEFAULT_ANGULAR_THRUST,
			"alignment_threshold_angle_deg": Constants.DEFAULT_ALIGNMENT_ANGLE_THRESHOLD
		}


func _measure_hull_bounds(visual_root: Node) -> void:
	var to_body: Transform = global_transform.affine_inverse()
	var found := false
	var stack: Array = [visual_root]
	while not stack.empty():
		var node = stack.pop_back()
		stack += node.get_children()
		if node is GeometryInstance and node.is_visible_in_tree():
			var box: AABB = (to_body * node.global_transform).xform(node.get_aabb())
			hull_bounds = box if not found else hull_bounds.merge(box)
			found = true


# Size the camera frames this ship by, from its ShipTemplate.
func get_apparent_radius() -> float:
	return ship_template.apparent_radius if is_instance_valid(ship_template) else get_hull_radius()


func get_hull_radius() -> float:
	return hull_bounds.size.length() * 0.5


# Point on the hull facing `from_global`: where the line to the hull centre enters the
# model's bounds, pulled in toward the centre so it sits on the hull rather than the box corner.
# The solid core of the hull, in body space: cable anchors sit on it and slack cable is kept out of it.
func get_hull_core_box() -> AABB:
	var center: Vector3 = hull_bounds.position + hull_bounds.size * 0.5
	return AABB(center - hull_bounds.size * 0.35, hull_bounds.size * 0.7)


func get_hull_point_facing(from_global: Vector3) -> Vector3:
	var inner: AABB = get_hull_core_box()
	var center: Vector3 = inner.position + inner.size * 0.5
	var from_local: Vector3 = to_local(from_global)
	if inner.has_point(from_local):
		return to_global(center)
	# Slab method: latest entry across the three axis-aligned slab pairs.
	var direction: Vector3 = center - from_local
	var t_enter := 0.0
	for axis in range(3):
		if abs(direction[axis]) > 0.000001:
			var t1: float = (inner.position[axis] - from_local[axis]) / direction[axis]
			var t2: float = (inner.end[axis] - from_local[axis]) / direction[axis]
			t_enter = max(t_enter, min(t1, t2))
	return to_global(from_local + direction * t_enter)


# The player keeps their fit in GameState (new runs start from the hull's default fit);
# NPCs fly the fit they spawn with (evolving NPCs' genomes) or a random one (ShipFit.random_fit).
func _init_fit() -> void:
	if not is_instance_valid(ship_template):
		fit = {"tools": [], "modules": []}
		fit_stats = {}
		return
	if is_player() and not GameState.player_fit.empty():
		fit = ShipFit.normalized(ship_template, GameState.player_fit)
	elif is_player():
		fit = ShipFit.default_fit(ship_template)
	elif not _fit_override.empty():
		fit = ShipFit.normalized(ship_template, _fit_override)
	else:
		fit = ShipFit.random_fit(ship_template)
	if is_player():
		GameState.player_fit = fit.duplicate(true)
	fit_stats = ShipFit.compute_stats(ship_template, fit)
	if is_player() and GameState.player_decoys >= 0:
		decoys = int(min(GameState.player_decoys, get_decoy_capacity()))
	else:
		decoys = get_decoy_capacity()
	if is_player():
		GameState.player_decoys = decoys
	if is_player() and GameState.player_repair_kits >= 0:
		repair_kits = int(min(GameState.player_repair_kits, get_repair_kit_capacity()))
	else:
		repair_kits = get_repair_kit_capacity()
	if is_player():
		GameState.player_repair_kits = repair_kits
	if is_player() and GameState.player_pd_ammo >= 0:
		pd_ammo = int(min(GameState.player_pd_ammo, get_pd_ammo_capacity()))
	else:
		pd_ammo = get_pd_ammo_capacity()
	if is_player():
		GameState.player_pd_ammo = pd_ammo
	_repair_buffer = 0.0
	_refresh_lance()


func _init_hull_and_power() -> void:
	_apply_fit_stats()
	hull = hull_max
	if is_player() and GameState.player_hull >= 0.0:
		hull = min(GameState.player_hull, hull_max)
		call_deferred("_update_damage_trails")  # A hurt hull from a save trails embers again (once the model is in)
	power = power_max
	cargo = GameState.player_cargo.duplicate() if is_player() else {}
	cargo_ammo = PartAmmo.sanitize_map(GameState.player_cargo_ammo) if is_player() else {}
	for item_id in cargo:
		if PartAmmo.has_ammo(str(item_id)):
			PartAmmo.sync_list(cargo_ammo, str(item_id), int(cargo[item_id]))
	for item_id in cargo_ammo.keys():
		if not cargo.has(item_id) or int(cargo[item_id]) <= 0:
			cargo_ammo.erase(item_id)
	if is_player():
		GameState.player_cargo_ammo = cargo_ammo.duplicate(true)
	_update_mass()


var _cached_value: float = -1.0
var _cached_cargo_value: float = -1.0
var _cached_dps: float = -1.0
var _cached_salvage_value: int = -1
var _cached_weapon_reach: float = -1.0
var _base_sensor_strength: float = -1.0
var _territory_radius: float = -1.0
var _territory_faction: String = ""


func _apply_fit_stats() -> void:
	_cached_value = -1.0
	_cached_dps = -1.0
	_cached_salvage_value = -1
	_cached_weapon_reach = -1.0
	_base_sensor_strength = -1.0
	hull_max = float(fit_stats.get("hull", 100.0))
	power_max = float(fit_stats.get("power_capacity", 100.0))
	power_regen = float(fit_stats.get("power_regen", 10.0))
	cargo_capacity = int(fit_stats.get("cargo_capacity", 0))


func _apply_fit_to_movement() -> void:
	if is_instance_valid(movement_system) and not fit_stats.empty():
		movement_system.linear_thrust = fit_stats.linear_thrust + (float(fit_stats.get("afterburner_thrust", 0.0)) if afterburner_lit else 0.0)
		movement_system.angular_thrust = fit_stats.angular_thrust
	_update_mass()


# Refit a live ship: new stats, thrust, mass and tools at once. Hull and power keep their
# current values, capped to the new maximums. Optional `ammo_hint` preserves exact ammo on fit/unfit:
#   {"added_kind": "tools"|"modules", "slot": int, "ammo": int}
#   {"unfit_kind": "tools"|"modules", "unfit_slot": int}
func apply_fit(new_fit: Dictionary, ammo_hint: Dictionary = {}) -> void:
	var prev_fit: Dictionary = fit.duplicate(true)
	fit = ShipFit.normalized(ship_template, new_fit)
	if is_player():
		GameState.player_fit = fit.duplicate(true)
	var prev_cap: int = get_decoy_capacity()
	var prev_kit_cap: int = get_repair_kit_capacity()
	var prev_pd_cap: int = get_pd_ammo_capacity()
	fit_stats = ShipFit.compute_stats(ship_template, fit)
	var added_kind: String = str(ammo_hint.get("added_kind", ""))
	var unfit_kind: String = str(ammo_hint.get("unfit_kind", ""))
	var added_ammo_kind: String = ""
	var added_ammo_val: int = int(ammo_hint.get("ammo", -1))
	if added_kind == "modules":
		var added_slot: int = int(ammo_hint.get("slot", -1))
		var mods: Array = fit.get("modules", [])
		if added_slot >= 0 and added_slot < mods.size() and str(mods[added_slot]) != "":
			added_ammo_kind = str(PartAmmo.spec(str(mods[added_slot])).get("kind", ""))
	var new_cap: int = get_decoy_capacity()
	if added_ammo_kind == "decoy" and added_ammo_val >= 0:
		decoys = int(clamp(decoys + added_ammo_val, 0, new_cap))
	elif unfit_kind == "modules":
		decoys = int(min(decoys, new_cap))
	else:
		decoys = int(min(decoys, new_cap)) if prev_cap > 0 else new_cap
	if is_player():
		GameState.player_decoys = decoys
	var new_kit_cap: int = get_repair_kit_capacity()
	if added_ammo_kind == "repair_kit" and added_ammo_val >= 0:
		repair_kits = int(clamp(repair_kits + added_ammo_val, 0, new_kit_cap))
	elif unfit_kind == "modules":
		repair_kits = int(min(repair_kits, new_kit_cap))
	else:
		repair_kits = int(min(repair_kits, new_kit_cap)) if prev_kit_cap > 0 else new_kit_cap
	if is_player():
		GameState.player_repair_kits = repair_kits
	if new_kit_cap <= 0:
		_repair_buffer = 0.0
	var new_pd_cap: int = get_pd_ammo_capacity()
	if added_ammo_kind == "pd_ammo" and added_ammo_val >= 0:
		pd_ammo = int(clamp(pd_ammo + added_ammo_val, 0, new_pd_cap))
	elif unfit_kind == "modules":
		pd_ammo = int(min(pd_ammo, new_pd_cap))
	else:
		pd_ammo = int(min(pd_ammo, new_pd_cap)) if prev_pd_cap > 0 else new_pd_cap
	if is_player():
		GameState.player_pd_ammo = pd_ammo
	if afterburner_lit and not has_afterburner():
		afterburner_lit = false
	_apply_fit_stats()
	hull = min(hull, hull_max)
	power = min(power, power_max)
	if is_player():
		GameState.player_hull = hull
	_apply_fit_to_movement()
	var tools = get_node_or_null("ToolController")
	if is_instance_valid(tools) and tools.has_method("load_tools_from_ship"):
		tools.load_tools_from_ship(prev_fit, ammo_hint)
	_refresh_lance(prev_fit, ammo_hint)
	_mount_parts()


# Shows the fit's parts that are not internal at the model's hardpoints (ShipModel.mount_parts), in
# the faction's paint. A model that is not a ShipModel shows none.
func _mount_parts() -> void:
	var model_node: Node = get_node_or_null("Model")
	if model_node == null:
		return
	var ship_visual: Node = null
	for child in model_node.get_children():
		if child is Spatial and child.has_method("paint"):
			ship_visual = child
	if ship_visual == null:
		return
	var paint_path: String = TemplateDatabase.factions.get(faction, {}).get("hull_material", "")
	ShipModel.mount_parts(ship_visual, fit, load(paint_path) if paint_path != "" else null)


# Dedicated Lance hardpoints on the model in AgentBody space ([Vector3], in scene order).
func _lance_hardpoints() -> Array:
	var model_node: Node = get_node_or_null("Model")
	if model_node == null:
		return []
	var ship_visual: Spatial = null
	for child in model_node.get_children():
		if child is Spatial and child.has_method("paint"):
			ship_visual = child
	if ship_visual == null:
		return []
	var to_body: Transform = model_node.transform * ship_visual.transform
	var out: Array = []
	for hp in ShipModel.hardpoints(ship_visual).lances:
		out.append(to_body.xform(hp.origin))
	return out


func _place_lances() -> void:
	var lance_points: Array = _lance_hardpoints()
	var lances: Array = get_lances()
	for i in range(lances.size()):
		if i < lance_points.size():
			lances[i].set_mount_pos(lance_points[i])
		else:
			lances[i].refresh_default_mount(i, lances.size())


# --- Kinetic lance (LanceController) ---

# Each lance module in the fit gets a LanceController, placed at its dedicated Lance hardpoint (or
# side by side across the bow when the model has none; the player's keep their lances left across
# sectors and saves: GameState.player_lance_nails, their total, filled in launcher order); no lance,
# none. Spent lances lighten the ship.
func _refresh_lance(prev_fit: Dictionary = {}, ammo_hint: Dictionary = {}) -> void:
	var wanted: Array = []  # [module_id, stats, slot_index]
	var modules: Array = fit.get("modules", [])
	for slot in range(modules.size()):
		var module_id: String = str(modules[slot])
		var module = TemplateDatabase.get_template(module_id) if module_id != "" else null
		if module is ModuleTemplate and not module.lance.empty():
			wanted.append([module_id, module.lance, slot])
	var current: Array = get_lances()
	var added_lance: bool = str(ammo_hint.get("added_kind", "")) == "modules"
	var added_slot: int = int(ammo_hint.get("slot", -1))
	var added_ammo: int = int(ammo_hint.get("ammo", -1))
	var same: bool = current.size() == wanted.size() and not (added_lance and added_ammo >= 0)
	for i in range(min(current.size(), wanted.size())):
		same = same and current[i].module_id == wanted[i][0]
	if same:
		return
	var spawned: bool = current.empty() and prev_fit.empty()
	var prev_by_slot := {}
	var prev_by_id := {}
	var prev_mods: Array = prev_fit.get("modules", []) if not prev_fit.empty() else []
	if not prev_mods.empty():
		var lance_i: int = 0
		for s in range(prev_mods.size()):
			var pmid: String = str(prev_mods[s])
			var pmod = TemplateDatabase.get_template(pmid) if pmid != "" else null
			if pmod is ModuleTemplate and not pmod.lance.empty() and lance_i < current.size():
				prev_by_slot[s] = [pmid, int(current[lance_i].nails)]
				lance_i += 1
	for controller in current:
		var mid: String = str(controller.module_id)
		if not prev_by_id.has(mid):
			prev_by_id[mid] = []
		prev_by_id[mid].append(controller.nails)
		remove_child(controller)
		controller.queue_free()
	if wanted.empty():
		_update_mass()
		if is_player():
			GameState.player_lance_nails = -1
		return
	var left: int = -1
	if is_player() and spawned:
		left = GameState.player_lance_nails  # Spawned with them: as they were left
	var lance_points: Array = _lance_hardpoints()
	for i in range(wanted.size()):
		var controller = LanceController.new()
		add_child(controller)
		var slot: int = int(wanted[i][2])
		var nails: int = -1
		if added_lance and slot == added_slot and added_ammo >= 0:
			nails = int(clamp(added_ammo, 0, int(wanted[i][1].count)))
		elif prev_by_slot.has(slot) and str(prev_by_slot[slot][0]) == str(wanted[i][0]):
			nails = int(prev_by_slot[slot][1])
		elif spawned and left >= 0:
			nails = int(min(left, int(wanted[i][1].count)))
			left -= nails
		elif not spawned and prev_by_id.has(wanted[i][0]) and not prev_by_id[wanted[i][0]].empty():
			nails = int(prev_by_id[wanted[i][0]].pop_front())
		var mount_pos = lance_points[i] if i < lance_points.size() else null
		controller.setup(self, wanted[i][0], wanted[i][1], nails, i, wanted.size(), mount_pos)
		controller.connect("nails_changed", self, "_on_lance_nails_changed")
		if is_player():  # A glance leaves no mark: say what the tip met
			controller.connect("struck", self, "_on_player_lance_struck")
			controller.connect("glanced", self, "_on_player_lance_glanced")
			controller.connect("launched", self, "_on_player_lance_launched")
	if is_player() and not spawned:
		GameState.player_lance_nails = get_lance_nails()
	_cached_dps = -1.0
	_update_mass()


# Charged at with a lance: the charger is an enemy now, as if it had fired (the AI reacts in its own
# controller); the player is told.
func _on_agent_charged(agent_body, charger) -> void:
	if agent_body != self or is_wreck or not is_instance_valid(charger):
		return
	_hold_grudge(charger)
	if is_player():
		var who: String = charger.get_faction_name() if charger.has_method("get_faction_name") else ""
		EventBus.emit_signal("announcement", Strings.t("msg.lance_charge", [who]) if who != "" else Strings.t("msg.lance_charge_unknown"), "danger")


# Every throw of the player's is their own: one volley per CHARGE (launchers side by side throw
# together this frame). In a charge the throw ends it, the ship flying on as it goes, and the lances
# stay armed: CHARGE again throws the next. An NPC's charge comes round pass after pass. A throw
# outside a charge (none should be) disarms them.
func _on_player_lance_launched(_target) -> void:
	if is_instance_valid(navigation_system) and navigation_system.get_current_command_type() == navigation_system.CommandType.CHARGE:
		call_deferred("command_idle")
		return
	call_deferred("set_lances_armed", false)


func _on_player_lance_struck(target, damage) -> void:
	if is_instance_valid(target) and target.is_in_group("ore_chunk"):
		EventBus.emit_signal("attack_action_feedback", true, Strings.t("msg.lance.ore_broken"))
		return
	EventBus.emit_signal("attack_action_feedback", true, Strings.t("msg.lance.in", [int(damage)]))


func _on_player_lance_glanced(_target, reason) -> void:
	EventBus.emit_signal("attack_action_feedback", false, Strings.t("msg.lance.glanced", [glance_reason_text(str(reason))]))


# LanceController's glance reason (English, which NPCs read too) as the player reads it.
static func glance_reason_text(reason: String) -> String:
	var numbers: Array = []
	var pattern := RegEx.new()
	pattern.compile("\\d+")
	for found in pattern.search_all(reason):
		numbers.append(int(found.get_string()))
	if reason.begins_with("too slow") and numbers.size() >= 2:
		return Strings.t("msg.lance.reason.too_slow", [numbers[0], numbers[1]])
	if reason.begins_with("at ") and numbers.size() >= 1:
		return Strings.t("msg.lance.reason.angle", [numbers[0]])
	if reason == "the rock is worked out":
		return Strings.t("msg.lance.reason.worked_out")
	if reason == "missed":
		return Strings.t("msg.lance.reason.missed")
	return reason


func _on_tool_ammo_changed(_index: int, _ammo: int) -> void:
	_cached_dps = -1.0
	_update_mass()


func _on_lance_nails_changed(_nails: int) -> void:
	_cached_dps = -1.0
	if is_player():
		GameState.player_lance_nails = get_lance_nails()
	_update_mass()


# `target` is running from this ship too fast to be lanced: this ship cannot gain LANCE_CATCH_SPEED
# on it, so it never gets within release range (LANCE_RELEASE_RANGE). NPCs do not charge such a runner;
# the player's LANCE button says so.
func outruns_charge(target) -> bool:
	if not (is_instance_valid(target) and target is RigidBody and target.has_method("get_top_speed")):
		return false
	var away: Vector3 = target.global_transform.origin - global_transform.origin
	if away.length() < 0.001:
		return false
	var running: bool = target.linear_velocity.dot(away.normalized()) > Constants.AI_RUNNER_SPEED_SHARE * max(target.get_top_speed(), 1.0)
	return running and get_burst_top_speed() - target.get_top_speed() < Constants.LANCE_CATCH_SPEED  # An afterburner counts


# What a lance charge at `target` from here would cost and bring (Constants AI_CHARGE_*: the AI's
# charge_worth and the player's LANCE button go by it): {"cost": hull it can expect to lose on the way
# in and round for the next pass, to the fire that can bear on it (CombatAssessment.fire_on: the
# target and those of its side in reach of it, a busy one's fire discounted), "strike": what a throw
# from each launcher with lances would do at top speed, less misses, "distracted": how many of them
# were busy elsewhere}.
func charge_outlook(target) -> Dictionary:
	var side: Dictionary = CombatAssessment.fire_on(self, target)
	var offset: Vector3 = target.global_transform.origin - global_transform.origin
	var away: float = max(0.0, target.linear_velocity.dot(offset.normalized())) if target is RigidBody and offset.length() > 0.01 else 0.0
	var rush_speed: float = get_burst_top_speed() if has_afterburner() else get_top_speed()
	var closing: float = max(rush_speed - away, Constants.LANCE_CATCH_SPEED)
	var accel: float = 1.0 + (float(fit_stats.get("lance_accel", 0.0)) if fit_stats is Dictionary else 0.0)
	var range_mult: float = 1.0 + (float(fit_stats.get("lance_accel", 0.0)) * Constants.LAW_LANCE_ACCEL_RANGE_MULT if fit_stats is Dictionary else 0.0)
	var exposed: float = max(0.0, min(offset.length(), weapon_reach_of(target)) - Constants.LANCE_RELEASE_RANGE * range_mult)
	var cost: float = float(side.dps) * (exposed / closing + Constants.AI_CHARGE_TURN_EXPOSURE) * Constants.AI_CHARGE_HIT_SHARE
	var strike := 0.0
	for lance in get_lances():
		if lance.nails > 0:
			strike += lance.damage_at(get_top_speed() + Constants.LANCE_LAUNCH_SPEED * accel) * (1.0 - Constants.AI_CHARGE_MISS_SHARE)
	return {"cost": cost, "strike": strike, "distracted": int(side.distracted)}


# The furthest `body`'s weapons reach (m), 0 if it has none.
static func weapon_reach_of(body) -> float:
	var reach := 0.0
	var tools = body.get_node_or_null("ToolController") if is_instance_valid(body) else null
	if tools != null and tools.has_method("get_tool_count"):
		for index in range(tools.get_tool_count()):
			reach = max(reach, tools.get_tool(index).get_max_range())
	return reach


# The first lance launcher (the one on the axis if it has only one), or null.
func get_lance() -> Node:
	return get_node_or_null("LanceController")


var _lances_cache: Array = []
var _lances_child_count: int = -1


# Every lance launcher, in mount order.
func get_lances() -> Array:
	var count: int = get_child_count()
	if count != _lances_child_count:
		_lances_cache = []
		for child in get_children():
			if child is LanceController and not child.is_queued_for_deletion():
				_lances_cache.append(child)
		_lances_child_count = count
		return _lances_cache
	for lance in _lances_cache:
		if not is_instance_valid(lance) or lance.is_queued_for_deletion():
			_lances_child_count = -1
			return get_lances()
	return _lances_cache


# Lances left in all its launchers.
func get_lance_throws() -> int:
	var total := 0
	for lance in get_lances():
		total += lance.throws
	return total


func get_lance_nails() -> int:
	var total := 0
	for lance in get_lances():
		total += lance.nails
	return total


# Whether any of its launchers is armed.
func are_lances_armed() -> bool:
	for lance in get_lances():
		if lance.armed:
			return true
	return false


# Arms or makes safe all its launchers.
func set_lances_armed(on: bool) -> void:
	for lance in get_lances():
		lance.armed = on


func get_fitted_tool_ids() -> Array:
	return ShipFit.fitted_tool_ids(fit) if not fit.empty() else (ship_template.equipped_tools if is_instance_valid(ship_template) else [])


# --- Docking ---

# Held at the station's dock point until undock(); `station` may be null (stays where it is).
# A docked ship is inside the station: hidden, without collision and undetectable (see detects),
# so nothing can see, hit or target it until it undocks.
func dock_at(station: Spatial) -> void:
	if is_wreck:
		return
	if not is_docked:
		_undocked_collision = [collision_layer, collision_mask]
	is_docked = true
	visible = false
	_engine_activity = 0.0
	_engine_loudness = 0.0
	_engine_thrust = Vector3.ZERO
	set_afterburner(false)
	power = power_max
	set_physics_process(false)
	var tools = get_node_or_null("ToolController")
	if is_instance_valid(tools):
		tools.deactivate_all("docked")
		tools.set_physics_process(false)
	for lance in get_lances():
		lance.set_physics_process(false)
	collision_layer = 0
	collision_mask = 0
	_set_hit_surface_enabled(false)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	if is_instance_valid(station) and station.has_method("get_undock_slot"):
		global_transform.origin = station.get_undock_slot()  # Where it comes out: round the station
		Interp.placed(self)
	elif is_instance_valid(station) and station.has_method("get_undock_position"):
		global_transform.origin = station.get_undock_position()
		Interp.placed(self)
	mode = MODE_STATIC  # Out of the physics while docked: no integration, no _integrate_forces


func undock() -> void:
	if is_wreck:
		return
	if is_docked and _undocked_collision.size() == 2:
		collision_layer = _undocked_collision[0]
		collision_mask = _undocked_collision[1]
	if is_docked:
		mode = MODE_RIGID
		sleeping = false
	_set_hit_surface_enabled(_should_enable_hit_surface())
	is_docked = false
	visible = true
	set_physics_process(true)
	var tools = get_node_or_null("ToolController")
	if is_instance_valid(tools):
		tools.set_physics_process(true)
	for lance in get_lances():
		lance.set_physics_process(true)


# --- Factions ---

# Whether this ship treats `other` as an enemy: its faction is at war with other's (with the player:
# its standing is hostile), other shot it, other carries a bounty worth hunting (Bounty), or other is
# in its faction's territory (in_territory). One-sided: a ship that hits another by accident does
# not start hating it.
func is_enemy_of(other) -> bool:
	if not (is_instance_valid(other) and other != self and other.get("faction") != null):
		return false
	if _grudges.has(other.get_instance_id()) or Relation.is_hostile(self, other) or in_territory(other):
		return true
	return Bounty.is_worth_hunting(self, other) and detects(other)


var _tools_cache: Node = null


func _tools_node() -> Node:
	if not is_instance_valid(_tools_cache):
		_tools_cache = get_node_or_null("ToolController")
	return _tools_cache


# True when `attacker` is defending itself against a non-hostile faction's ship that attacked
# first (hit `attacker` or has an active weapon on `attacker`). Standing-hostile factions like
# raiders are not excused.
func is_self_defence_for(attacker) -> bool:
	if not is_instance_valid(attacker):
		return false
	var attacker_is_player: bool = attacker.has_method("is_player") and attacker.is_player()
	if Relation.is_hostile(self, attacker):
		return false
	if _provoked_player and attacker_is_player:
		return true
	if attacker.get("_grudges") is Dictionary and attacker._grudges.has(get_instance_id()):
		return true
	var tools = _tools_node()
	if is_instance_valid(tools) and tools.has_method("get_tool_count"):
		for i in range(tools.get_tool_count()):
			if tools.is_active(i) and tools.get_target(i) == attacker:
				return true
	return false


# A territorial faction's ship (FactionTemplate.territory: the xenohive) takes any other ship
# within that many m of one of its stations (its hive) for an enemy.
func in_territory(other) -> bool:
	var territory: float
	if StepCache.in_world() and _territory_faction == faction and _territory_radius >= 0.0:
		territory = _territory_radius
	else:
		territory = float(TemplateDatabase.factions.get(faction, {}).get("territory", 0.0))
		if StepCache.in_world():
			_territory_faction = faction
			_territory_radius = territory
	if territory <= 0.0 or other.get("faction") == faction or not is_inside_tree():
		return false
	var territory_sq: float = territory * territory
	var other_pos: Vector3 = other.global_transform.origin
	for station in StepCache.group(get_tree(), "faction_station"):
		if not is_instance_valid(station):
			continue
		if station.get("faction") == faction and other_pos.distance_squared_to(station.global_transform.origin) <= territory_sq:
			return true
	return false


func get_funds() -> float:
	if is_player():
		return float(GameState.player_bank)
	if evo_uid != "" and Evolution.live.has(evo_uid):
		return float(Evolution.wallet_of(evo_uid))
	return float(wallet)


func credit_funds(amount: int, evo_event: String = "") -> void:
	if amount <= 0:
		return
	if is_player():
		GameState.player_bank += amount
	elif evo_uid != "" and Evolution.live.has(evo_uid):
		Evolution.pay(evo_uid, amount, evo_event)
	else:
		wallet += amount


func get_faction_color() -> Color:
	return TemplateDatabase.factions.get(faction, {}).get("color", Constants.COLOR_UI_TARGET_NEUTRAL)


func get_faction_name() -> String:
	return TemplateDatabase.factions.get(faction, {}).get("name", "")


var _friendly_player_damage: float = 0.0


func _is_player_partner_of(player) -> bool:
	return Partnership.is_player_partner(self, player)


# Shot by another ship: it is now an enemy. Stray fire from its own side or partners is forgiven.
func _hold_grudge(source, damage_amount: float = 0.0) -> void:
	if not (is_instance_valid(source) and source != self and source.get("faction") != null):
		return
	if source.faction != "" and source.faction == faction:
		return
	if _is_player_partner_of(source) and not Standing.is_hostile(faction):
		_friendly_player_damage += damage_amount
		if _friendly_player_damage < max(hull_max * 0.15, 1.0):
			return
	_grudges[source.get_instance_id()] = true


# --- Hull & Power API ---
func apply_damage(amount: float, source: Node = null) -> void:
	if is_wreck or is_docked or amount <= 0.0:
		return
	if is_player() and GameState.cheat("no_damage"):
		amount = 0.0  # Hit all the same (grudges, standing, the hit's sound), the hull kept
	var self_def: bool = is_self_defence_for(source)
	hull = max(0.0, hull - amount)
	_update_damage_trails()
	_hold_grudge(source, amount)
	if is_instance_valid(source) and source != self:
		_last_hit_by = weakref(source)
		var partner_forgiven: bool = _is_player_partner_of(source) and not _grudges.has(source.get_instance_id())
		if not _hit_by_player and not partner_forgiven and source.has_method("is_player") and source.is_player():
			_hit_by_player = true
			if self_def:
				_provoked_player = true
			else:
				Standing.on_player_attacked(faction)
	else:
		_last_hit_by = null
	if is_player():
		GameState.player_hull = hull
	EventBus.emit_signal("agent_damaged", self, amount, source)
	if hull <= 0.0:
		become_wreck()


func become_wreck(silent: bool = false) -> void:
	if is_wreck:
		return
	is_wreck = true
	repairer_active = false
	_repair_buffer = 0.0
	_engine_activity = 0.0
	_engine_loudness = 0.0
	_engine_thrust = Vector3.ZERO
	set_afterburner(false)
	set_physics_process(false)
	var tools = get_node_or_null("ToolController")
	if is_instance_valid(tools):
		tools.deactivate_all("wrecked")
		tools.set_physics_process(false)
	for lance in get_lances():
		lance.set_physics_process(false)
	wreck_time_ms = OS.get_ticks_msec()
	var killer = _last_hit_by.get_ref() if _last_hit_by != null else null
	if not silent and is_instance_valid(killer) and killer.has_method("is_player") and killer.is_player() and not is_self_defence_for(killer):
		Standing.on_player_killed(faction)
	bounty_paid = Bounty.on_kill(killer, self) if not silent and is_instance_valid(killer) else 0.0
	for spot in _smoulders:
		if is_instance_valid(spot):
			spot.duration_factor = Constants.SMOULDER_WRECK_FACTOR  # Wrecks smoulder on
	hull = 0.0
	power = 0.0
	# What can be stripped from the wreck: the hull's own salvage plus whatever was in its hold.
	salvage = ship_template.salvage_yield.duplicate() if is_instance_valid(ship_template) else {}
	for commodity_id in cargo:
		salvage[commodity_id] = int(salvage.get(commodity_id, 0)) + int(cargo[commodity_id])
	cargo.clear()
	_update_mass()
	if not silent:
		_spawn_explosion()
	_apply_wreck_lod()
	add_to_group("wreck")
	if not silent:
		EventBus.emit_signal("agent_disabled", self)


func _apply_wreck_lod() -> void:
	if not is_wreck:
		return
	var min_lod: int = int(Settings.get_option("wreck_lod"))
	for lod in _mesh_lods:
		if is_instance_valid(lod):
			lod.set_min_level(min_lod)


func _on_settings_changed(key: String, _value) -> void:
	if key == "wreck_lod":
		_apply_wreck_lod()


func try_spend_power(amount: float) -> bool:
	if is_wreck or power < amount:
		return false
	if not (is_player() and GameState.cheat("infinite_energy")):
		power -= amount
	return true


func get_hull_fraction() -> float:
	return hull / hull_max if hull_max > 0.0 else 0.0


# --- Hits & Damage Effects (placed from the hull itself; no hardpoints) ---

# Random point inside the central part of the hull bounds, in world space.
func get_random_aim_point() -> Vector3:
	var centre: Vector3 = hull_bounds.position + hull_bounds.size * 0.5
	var offset := Vector3(randf() - 0.5, randf() - 0.5, randf() - 0.5) * hull_bounds.size * Constants.HIT_AIM_SPREAD
	return to_global(centre + offset)


# A shot from `from_global` lands on the hull: leaves a scar and a smoulder spot, may open a fuel
# leak, and returns the world point it hit. The shot line meets the hit surface (the plating;
# CollisionHull.ray_onto), aimed at `aim_at` if given, random points (a line can pass between wings), then the centre;
# failing that the convex collision hull at the centre, then the hull point facing the shooter.
# Only hits on the plating scar it.
func register_hit(from_global: Vector3, damage: float, aim_at = null) -> Vector3:
	var point = null
	var normal = null
	var centre: Vector3 = to_global(hull_bounds.position + hull_bounds.size * 0.5)
	for attempt in range(4):
		var aim: Vector3 = get_random_aim_point() if attempt < 2 else centre
		if attempt == 0 and aim_at is Vector3:
			aim = aim_at  # A known point (a lance's tip): try it first
		var hit: Dictionary = CollisionHull.ray_onto(self, from_global, aim, get_apparent_radius() * 2.0, attempt < 3)
		if not hit.empty():
			point = hit.position
			normal = hit.normal
			if hit.collider != self and is_instance_valid(_hull_scars) and _hull_scars.visible and damage > 0.0:  # On the plating
				_hull_scars.add_scar(point, normal, aim - from_global, damage, hit.collider)
				_hull_scars.sync_slag_to_scars()
				if is_player():
					GameState.player_hull_scars = _hull_scars.export_scars()
			break
	if point == null:
		point = get_hull_point_facing(from_global)
	_last_hit = [point, normal if normal != null else (point - centre).normalized()]
	_add_smoulder(point, normal, damage)
	_accumulate_leak_damage(point, normal, damage)
	return point


# Every hit leaves a smouldering spot (HullSmoulder), or reheats one close by, in from the hit
# point (_ember_point()).
func _add_smoulder(point: Vector3, normal, damage: float) -> void:
	if WorldRendering.is_headless_sim(get_tree()):
		return
	var heat: float = LaserHitEffect.intensity_for_damage(damage)
	if heat <= 0.0 or not is_inside_tree():
		return
	var size_scale: float = clamp(get_apparent_radius() / Constants.SMOULDER_REFERENCE_RADIUS, 0.5, 5.0)
	var centre: Vector3 = to_global(hull_bounds.position + hull_bounds.size * 0.5)
	var spot_point: Vector3 = _ember_point(point)
	var live: Array = []
	for spot in _smoulders:
		if is_instance_valid(spot) and not spot.is_queued_for_deletion():
			live.append(spot)
	_smoulders = live
	for spot in _smoulders:
		if spot.global_transform.origin.distance_to(spot_point) <= Constants.SMOULDER_MERGE_DISTANCE * size_scale:
			spot.reheat(heat)
			return
	if _smoulders.size() >= Constants.SMOULDER_MAX_PER_SHIP:
		_smoulders.pop_front().queue_free()
	var spot = HullSmoulderScene.instance()
	spot.outward = normal if normal != null else (point - centre).normalized()
	spot.heat = min(heat, Constants.SMOULDER_MAX_HEAT)
	spot.size_scale = size_scale
	spot.duration_factor = Constants.SMOULDER_WRECK_FACTOR if is_wreck else 1.0
	add_child(spot)
	spot.global_transform.origin = spot_point
	Interp.placed(spot)
	_smoulders.append(spot)


# Lasting ember trails, one per Constants.DAMAGE_TRAIL_HULL_STEP of hull lost: the first new one
# starts where the latest hit landed, any others at random points of the hull (both in toward the
# centre, _ember_point()). Brighter the more hull is lost; repairs remove them.
func _update_damage_trails() -> void:
	if not is_inside_tree() or hull_max <= 0.0 or WorldRendering.is_headless_sim(get_tree()):
		return
	var lost: float = clamp(1.0 - hull / hull_max, 0.0, 1.0)
	var wanted: int = int(min(floor(lost / Constants.DAMAGE_TRAIL_HULL_STEP + 0.0001), Constants.DAMAGE_TRAIL_MAX))
	var live: Array = []
	for trail in _damage_trails:
		if is_instance_valid(trail) and not trail.is_queued_for_deletion():
			live.append(trail)
	_damage_trails = live
	while _damage_trails.size() > wanted:
		_damage_trails.pop_back().queue_free()
	var centre: Vector3 = to_global(hull_bounds.position + hull_bounds.size * 0.5)
	var at_last_hit: bool = not _last_hit.empty()
	while _damage_trails.size() < wanted:
		var point: Vector3
		var outward: Vector3
		if at_last_hit:
			point = _last_hit[0]
			outward = _last_hit[1]
			at_last_hit = false
		else:
			outward = Vector3(rand_range(-1, 1), rand_range(-1, 1), rand_range(-1, 1)).normalized()
			point = get_hull_point_facing(centre + outward * get_apparent_radius() * 10.0)
		point = _ember_point(point)
		var trail = DamageTrailScene.instance()
		trail.outward = outward
		trail.size_scale = clamp(get_apparent_radius() / Constants.SMOULDER_REFERENCE_RADIUS, 0.5, 5.0)
		add_child(trail)
		trail.global_transform.origin = point
		Interp.placed(trail)
		_damage_trails.append(trail)
	for trail in _damage_trails:
		trail.strength = lost
	if is_instance_valid(_hull_scars) and _hull_scars.visible:
		_hull_scars.sync_slag_to_scars()


# Where an ember emitter for a hit at `point` sits: part of the way in toward the hull centre, since
# hits land on the collision hull, which can sit well outside the plating.
func _ember_point(point: Vector3) -> Vector3:
	return point.linear_interpolate(to_global(hull_bounds.position + hull_bounds.size * 0.5), Constants.EMBER_INSET_SHARE)


var _view_band: int = Constants.VIEW_CLOSE


func _should_enable_hit_surface() -> bool:
	return not is_docked and mode != MODE_STATIC and Settings.hit_effects_shown_for(self) and (is_player() or _view_band <= Constants.VIEW_MID)


func _on_view_band_changed(band: int) -> void:
	_view_band = band
	if not is_docked and mode != MODE_STATIC:
		_set_hit_surface_enabled(_should_enable_hit_surface())


func _set_hit_surface_enabled(enabled: bool) -> void:
	if not has_meta(CollisionHull.HIT_SURFACE_NAME):
		return
	var hit_surface = get_meta(CollisionHull.HIT_SURFACE_NAME)
	if is_instance_valid(hit_surface) and hit_surface is CollisionObject:
		hit_surface.collision_layer = Constants.HIT_SURFACE_LAYER if enabled else 0
		for child in hit_surface.get_children():
			if child is CollisionShape:
				child.disabled = not enabled


# Hit effects (Settings "hit_effects") on or off for this ship as it is: its scars and slag shown or
# hidden, and made from now on or not.
func set_hit_effects(on: bool) -> void:
	if on and not has_meta(CollisionHull.HIT_SURFACE_NAME) and is_instance_valid(_hull_scars) and is_instance_valid(_hull_scars.get_parent()):
		CollisionHull.add_hit_surface(self, _hull_scars.get_parent())
	_set_hit_surface_enabled(_should_enable_hit_surface())
	if is_instance_valid(_hull_scars):
		if _hull_scars.has_method("set_enabled"):
			_hull_scars.set_enabled(on)
		else:
			_hull_scars.visible = on


func set_max_hull_marks(slag_max: int) -> void:
	if is_instance_valid(_hull_scars) and _hull_scars.has_method("set_mark_limit"):
		_hull_scars.set_mark_limit(slag_max)
		if is_player():
			GameState.player_hull_scars = _hull_scars.export_scars()


func get_damage_trail_count() -> int:
	var count := 0
	for trail in _damage_trails:
		if is_instance_valid(trail) and not trail.is_queued_for_deletion():
			count += 1
	return count


func get_smoulder_count() -> int:
	var count := 0
	for spot in _smoulders:
		if is_instance_valid(spot) and not spot.is_queued_for_deletion():
			count += 1
	return count


func _clear_smoulders() -> void:
	for spot in _smoulders:
		if is_instance_valid(spot):
			spot.queue_free()
	_smoulders.clear()


# `normal` is the hull's surface normal at the hit (null when the shot missed the hull shape): the leak vents
# along it. On a long hull that is mostly sideways, so off-centre leaks turn the ship.
func _accumulate_leak_damage(point: Vector3, normal, damage: float) -> void:
	if is_wreck or damage <= 0.0 or not is_inside_tree():
		return
	_damage_toward_leak += damage
	if _damage_toward_leak < Constants.FUEL_LEAK_EVERY_DAMAGE:
		return
	_damage_toward_leak -= Constants.FUEL_LEAK_EVERY_DAMAGE
	var live: Array = []
	for leak in _leaks:
		if is_instance_valid(leak):
			live.append(leak)
	_leaks = live
	if _leaks.size() >= Constants.FUEL_LEAK_MAX_PER_SHIP:
		_leaks.pop_front().queue_free()
	var leak = FuelLeakScene.instance()
	leak.outward = normal if normal != null else (point - to_global(hull_bounds.position + hull_bounds.size * 0.5)).normalized()
	leak.outward_local = global_transform.basis.xform_inv(leak.outward).normalized()
	leak.size_scale = clamp(get_apparent_radius() / 12.0, 0.5, 5.0)
	add_child(leak)
	leak.global_transform.origin = point
	Interp.placed(leak)
	_leaks.append(leak)


func get_leak_count() -> int:
	var count := 0
	for leak in _leaks:
		if is_instance_valid(leak):
			count += 1
	return count


func _spawn_explosion() -> void:
	if not is_inside_tree() or WorldRendering.is_headless_sim(get_tree()):
		return
	var holder: Node = GlobalRefs.agent_container if is_instance_valid(GlobalRefs.agent_container) else get_parent()
	var explosion = WreckExplosionScene.instance()
	explosion.velocity = linear_velocity
	explosion.radius = get_apparent_radius()
	holder.add_child(explosion)
	explosion.global_transform.origin = global_transform.origin
	Interp.placed(explosion)


# --- Signature & Detection (one rule for everyone; see Constants SIGNATURE block) ---

# How far away this ship can be detected (m): its hull's base plus engines, firing and leaks.
# Smoothed engine thrust, 0 idle .. 1 full burn.
func get_engine_activity() -> float:
	return _engine_activity


# What the engines add to the signature, 0 .. 1 (of SIG_ENGINE_FULL): the thrust, scaled as the
# exhaust's glow is by the speed along it (SIG_ENGINE_STANDSTILL_SHARE at none, all at top speed).
# Holding still after an approach, or braking hard, the engines work but the ship is quieter.
func get_engine_loudness() -> float:
	return _engine_loudness


# Smoothed engine thrust in ship space (nose -Z, top +Y), length 0 idle .. 1 full burn: the nozzles
# facing away from it burn (EngineExhaustSet).
func get_engine_thrust() -> Vector3:
	return _engine_thrust


# Speed the engines hold against drag at full thrust (m/s).
func get_top_speed() -> float:
	if not is_instance_valid(movement_system):
		return 0.0
	return movement_system.linear_thrust / max(mass * Constants.LINEAR_DRAG, 0.001)


# Once per physics step (detects asks it for every weapon on every target each step); outside a
# step (tests, UI) it is worked out fresh.
func get_signature() -> float:
	if not StepCache.active():
		return _compute_signature()
	var frame: int = Engine.get_physics_frames()
	if frame != _signature_frame:
		_signature_frame = frame
		_signature = _compute_signature()
	return _signature


var _signature_frame := -1
var _signature := 0.0


func _compute_signature() -> float:
	var base: float = float(fit_stats.get("signature", ship_template.signature if is_instance_valid(ship_template) else 1500.0))
	if is_wreck:
		return max(Constants.SIG_MIN, base * Constants.SIG_WRECK_FACTOR)
	var quiet_share: float = 1.0 - min(Constants.LAW_THRUSTER_QUIET_MAX, float(fit_stats.get("engine_quiet", 0.0)))
	var signature: float = base + Constants.SIG_ENGINE_FULL * quiet_share * _engine_loudness
	var tools = _tools_node()
	if is_instance_valid(tools) and tools.has_method("get_firing_activity"):
		signature += Constants.SIG_TOOL_FIRING * tools.get_firing_activity()
	if is_instance_valid(tools) and tools.has_method("is_scanner_active") and tools.is_scanner_active():
		signature += Constants.SIG_SCANNER
	for leak in _leaks:
		if is_instance_valid(leak):
			signature += Constants.SIG_PER_LEAK * leak.get_pressure()
	if afterburner_lit:
		signature += Constants.SIG_AFTERBURNER * _engine_loudness
	if repairer_active:
		signature += Constants.SIG_REPAIRER
	return max(Constants.SIG_MIN, signature)


# --- Afterburner and decoys (modules; Constants LAW_AFTERBURNER_*, LAW_DECOY_*, DECOY_*) ---

func has_afterburner() -> bool:
	return float(fit_stats.get("afterburner_thrust", 0.0)) > 0.0


# Lights the afterburner (true if it is lit now) or puts it out. It takes power to light.
func set_afterburner(on: bool) -> bool:
	if on and (not has_afterburner() or is_wreck or is_docked or power <= 0.0):
		on = false
	if on != afterburner_lit:
		afterburner_lit = on
		_apply_fit_to_movement()
	return afterburner_lit


# Top speed with the afterburner out, lit or not (the exhausts measure speed against it: a lit one
# must not make the same speed look slower).
func get_cruise_top_speed() -> float:
	if fit_stats.empty() or not is_instance_valid(movement_system):
		return get_top_speed()
	return float(fit_stats.get("linear_thrust", 0.0)) / max(mass * Constants.LINEAR_DRAG, 0.001)


# Top speed with the afterburner lit (as it is without one).
func get_burst_top_speed() -> float:
	if not has_afterburner() or not is_instance_valid(movement_system):
		return get_top_speed()
	return (float(fit_stats.get("linear_thrust", 0.0)) + float(fit_stats.afterburner_thrust)) / max(mass * Constants.LINEAR_DRAG, 0.001)


func get_repair_kit_capacity() -> int:
	return int(fit_stats.get("repair_kits", 0))


# Refills repair kits (at a base); the charges added.
func restock_repair_kits() -> int:
	var added: int = int(max(0, get_repair_kit_capacity() - repair_kits))
	repair_kits = get_repair_kit_capacity()
	_repair_buffer = 0.0
	if is_player():
		GameState.player_repair_kits = repair_kits
	if added > 0:
		_update_mass()
	return added


func get_decoy_capacity() -> int:
	return int(fit_stats.get("decoy_charges", 0))


# Refills the launcher (at a base); the charges added.
func restock_decoys() -> int:
	var added: int = int(max(0, get_decoy_capacity() - decoys))
	decoys = get_decoy_capacity()
	if is_player():
		GameState.player_decoys = decoys
	if added > 0:
		_update_mass()
	return added


func get_pd_ammo_capacity() -> int:
	return int(fit_stats.get("pd_ammo", 0))


func consume_pd_ammo(rounds: int = 1) -> void:
	if rounds <= 0 or (is_player() and GameState.cheat("infinite_ammo")):
		return
	pd_ammo = int(max(0, pd_ammo - rounds))
	if is_player():
		GameState.player_pd_ammo = pd_ammo
	_update_mass()


func restock_pd_ammo(rounds: int = -1) -> int:
	var room: int = int(max(0, get_pd_ammo_capacity() - pd_ammo))
	var added: int = room if rounds < 0 else int(min(room, rounds))
	if added <= 0:
		return 0
	pd_ammo += added
	if is_player():
		GameState.player_pd_ammo = pd_ammo
	_update_mass()
	return added


# Unified descriptor for all finite ship consumables (lances, decoys, repair kits, PD ammo, tool magazines).
func get_charge_slots() -> Array:
	var slots: Array = []
	for lance in get_lances():
		slots.append({
			"kind": "lance",
			"category": "utility",
			"current": int(lance.nails),
			"capacity": int(lance.lance.count),
			"unit_mass": float(lance.lance.nail_mass),
			"unit_value": float(lance.lance.nail_value),
			"ref": lance,
		})
	if get_decoy_capacity() > 0:
		slots.append({
			"kind": "decoy",
			"category": "utility",
			"current": decoys,
			"capacity": get_decoy_capacity(),
			"unit_mass": Constants.LAW_DECOY_CHARGE_MASS,
			"unit_value": float(Constants.LAW_DECOY_VALUE),
		})
	if get_repair_kit_capacity() > 0:
		slots.append({
			"kind": "repair_kit",
			"category": "utility",
			"current": repair_kits,
			"capacity": get_repair_kit_capacity(),
			"unit_mass": Constants.LAW_REPAIRER_KIT_MASS,
			"unit_value": float(Constants.LAW_REPAIRER_KIT_VALUE),
		})
	if get_pd_ammo_capacity() > 0:
		slots.append({
			"kind": "pd_ammo",
			"category": "weapons",
			"current": pd_ammo,
			"capacity": get_pd_ammo_capacity(),
			"unit_mass": Constants.LAW_PD_ROUND_MASS,
			"unit_value": float(Constants.LAW_PD_ROUND_VALUE),
		})
	var tools = _tools_node()
	if is_instance_valid(tools) and tools.has_method("has_magazine"):
		for index in range(tools.get_tool_count()):
			if not tools.has_magazine(index):
				continue
			var tmpl = tools.get_tool(index)
			slots.append({
				"kind": "tool_ammo",
				"category": "weapons",
				"index": index,
				"current": int(tools.get_ammo(index)),
				"capacity": int(tools.get_capacity(index)),
				"unit_mass": float(tmpl.round_mass),
				"unit_value": float(tmpl.round_value),
				"ref": tools,
			})
	return slots


func spent_charge_mass() -> float:
	var total := 0.0
	for slot in get_charge_slots():
		var spent: int = int(max(0, int(slot.capacity) - int(slot.current)))
		total += float(slot.unit_mass) * spent
	return total


# Unified restock for all finite ship consumables. When `loc` is given, prices come from Market.
func restock_charges(utility: bool = true, weapons: bool = true, budget: int = -1, loc: String = "", loc_faction: String = "") -> Dictionary:
	var out := {
		"lances": 0, "lance_cost": 0,
		"decoys": 0, "decoy_cost": 0,
		"repair_kits": 0, "kit_cost": 0,
		"rounds": 0, "ammo_cost": 0,
		"total_cost": 0,
	}
	var market = load("res://src/core/systems/market.gd") if loc != "" else null
	var remaining: int = budget
	var changed := false
	for slot in get_charge_slots():
		var cat: String = str(slot.category)
		if (cat == "utility" and not utility) or (cat == "weapons" and not weapons):
			continue
		var want: int = int(max(0, int(slot.capacity) - int(slot.current)))
		if want <= 0:
			continue
		var unit_price: int = int(market.price(float(slot.unit_value), loc, loc_faction)) if market != null else int(round(float(slot.unit_value)))
		var kind: String = str(slot.kind)
		if budget >= 0 and kind != "lance":
			unit_price = int(max(1, unit_price))
		var take: int = want if remaining < 0 else (want if unit_price <= 0 else int(min(want, max(0, remaining / unit_price))))
		if take <= 0:
			continue
		var cost: int = take * unit_price
		if remaining >= 0:
			remaining -= cost
		out.total_cost += cost
		changed = true
		match kind:
			"lance":
				var bought: int = slot.ref.restock(take)
				out.lances += bought
				out.lance_cost += bought * unit_price
			"decoy":
				decoys += take
				if is_player():
					GameState.player_decoys = decoys
				out.decoys += take
				out.decoy_cost += cost
			"repair_kit":
				repair_kits += take
				_repair_buffer = 0.0
				if is_player():
					GameState.player_repair_kits = repair_kits
				out.repair_kits += take
				out.kit_cost += cost
			"pd_ammo":
				pd_ammo += take
				if is_player():
					GameState.player_pd_ammo = pd_ammo
				out.rounds += take
				out.ammo_cost += cost
			"tool_ammo":
				slot.ref._set_ammo(int(slot.index), int(slot.current) + take)
				out.rounds += take
				out.ammo_cost += cost
	if changed:
		_update_mass()
	return out


# A missile coming at this ship within DECOY_TRIGGER_TIME of impact draws a decoy (each missile one);
# DECOY_SEDUCE_CHANCE of them turn after the flare.
func _launch_decoys() -> void:
	for missile in StepCache.group(get_tree(), "missile"):
		if not is_instance_valid(missile):
			continue
		if decoys <= 0:
			return
		if missile.done or missile.target != self or missile.has_meta("decoy_drawn"):
			continue
		var offset: Vector3 = global_transform.origin - missile.global_transform.origin
		var distance: float = offset.length()
		var closing: float = (missile.velocity - linear_velocity).dot(offset / max(distance, 0.001))
		if closing <= 0.0 or distance / closing > Constants.DECOY_TRIGGER_TIME:
			continue
		missile.set_meta("decoy_drawn", true)
		if not (is_player() and GameState.cheat("infinite_ammo")):
			decoys -= 1
			if is_player():
				GameState.player_decoys = decoys
			_update_mass()
		var side: Vector3 = offset.cross(Vector3.UP)
		side = (side.normalized() if side.length_squared() > 0.01 else Vector3.RIGHT) * (1.0 if randf() < 0.5 else -1.0)
		var decoy = DecoyScript.new()
		decoy.launch(get_parent(), global_transform.origin + side * get_apparent_radius(), linear_velocity + side * Constants.DECOY_EJECT_SPEED)
		emit_signal("decoy_launched", decoy)
		var taken: bool = randf() < Constants.DECOY_SEDUCE_CHANCE
		if taken:
			missile.target = decoy
		if is_player():
			EventBus.emit_signal("announcement", Strings.t("msg.decoy.taken" if taken else "msg.decoy.missed", [decoys]), "info" if taken else "danger")
		elif evo_uid != "":
			Evolution.note(evo_uid, "decoyed" if taken else "decoy_failed")


# The signature it would have with its engines at `engine_share` of full thrust, the afterburner out
# and its tools cold (what a ship running dark counts on; leaks still show).
func get_signature_coasting(engine_share: float) -> float:
	var base: float = float(fit_stats.get("signature", ship_template.signature if is_instance_valid(ship_template) else 1500.0))
	var quiet_share: float = 1.0 - min(Constants.LAW_THRUSTER_QUIET_MAX, float(fit_stats.get("engine_quiet", 0.0)))
	var signature: float = base + Constants.SIG_ENGINE_FULL * quiet_share * clamp(engine_share, 0.0, 1.0)
	for leak in _leaks:
		if is_instance_valid(leak):
			signature += Constants.SIG_PER_LEAK * leak.get_pressure()
	return max(Constants.SIG_MIN, signature)


func get_sensor_strength() -> float:
	var base: float
	if StepCache.in_world() and _base_sensor_strength >= 0.0:
		base = _base_sensor_strength
	else:
		base = float(fit_stats.get("sensor_strength", ship_template.sensor_strength if is_instance_valid(ship_template) else Constants.LAW_BASE_SENSOR_STRENGTH))
		if StepCache.in_world():
			_base_sensor_strength = base
	var tools = _tools_node()
	if is_instance_valid(tools) and tools.has_method("is_scanner_active") and tools.is_scanner_active():
		base *= Constants.SCANNER_SENSOR_MULT
	return base


# Lock range on this ship (kept as a helper for callers; sensors no longer suffer damper jamming).
func lock_range_for(_attacker, reach: float) -> float:
	return reach


# Whether this ship's sensors see `other`: ships, wrecks, celestials and stations all have a
# signature. Anything without one is always known.
func detects(other) -> bool:
	if not is_instance_valid(other) or other == self or not other.has_method("get_signature"):
		return true
	if other.get("is_docked"):
		return false
	if not GameState.dev_cheats.empty():
		if GameState.cheat("invisible") and other.has_method("is_player") and other.is_player():
			return false
		if GameState.cheat("max_scanner") and is_player():
			return true
	var max_range: float = other.get_signature() * get_sensor_strength()
	return global_transform.origin.distance_squared_to(other.global_transform.origin) <= max_range * max_range


# --- Wealth (desperation; Constants AI block) ---

# WP the pilot has: the player's bank, an evolving pilot's stake and takings (Evolution), or `wallet`.
func get_wallet() -> float:
	if is_player():
		return float(GameState.player_bank)
	if evo_uid != "":
		return Evolution.wallet_of(evo_uid)
	return wallet


# What the ship and its fitted parts are worth (WP).
func get_value() -> float:
	if StepCache.in_world() and _cached_value >= 0.0:
		return _cached_value
	var value: float = float(ship_template.base_value) if is_instance_valid(ship_template) else 0.0
	for part_id in fit.get("tools", []) + fit.get("modules", []):
		var part = TemplateDatabase.get_template(str(part_id)) if str(part_id) != "" else null
		if part != null and part.get("base_value") != null:
			value += float(part.base_value)
	if StepCache.in_world():
		_cached_value = value
	return value


# 0 comfortable .. 1 broke: how recklessly it flies (ShipControllerAI).
func get_desperation() -> float:
	var comfort: float = max(1.0, get_value() * Constants.AI_DESPERATION_COMFORT)
	return clamp(1.0 - get_wallet() / comfort, 0.0, 1.0)


# Weapons' damage per second (ToolController: lasers, missiles, cannons), plus a lance with lances left at this ship's top speed, over
# Constants AI_CHARGE_PASS_TIME between strikes (or its reload, if longer).
func get_damage_per_second() -> float:
	if StepCache.in_world() and _cached_dps >= 0.0:
		return _cached_dps
	var tools = _tools_node()
	var dps: float = tools.get_damage_per_second() if is_instance_valid(tools) and tools.has_method("get_damage_per_second") else 0.0
	var accel: float = 1.0 + (float(fit_stats.get("lance_accel", 0.0)) if fit_stats is Dictionary else 0.0)
	for lance in get_lances():
		if lance.nails > 0:
			dps += lance.damage_at(get_top_speed() + Constants.LANCE_LAUNCH_SPEED * accel) / max(float(lance.lance.reload) / accel, Constants.AI_CHARGE_PASS_TIME)
	if StepCache.in_world():
		_cached_dps = dps
	return dps


# What its hold is worth (WP of base value), all but the fuel.
func get_cargo_value() -> float:
	if StepCache.in_world() and _cached_cargo_value >= 0.0:
		return _cached_cargo_value
	var value := 0.0
	for commodity_id in cargo:
		var commodity = TemplateDatabase.get_template(commodity_id)
		if commodity_id != Constants.FUEL_COMMODITY and commodity is CommodityTemplate:
			value += int(cargo[commodity_id]) * float(commodity.base_value)
	if StepCache.in_world():
		_cached_cargo_value = value
	return value


# What this ship's wreck would be worth to a salvager: its hull's salvage plus its cargo.
func get_salvage_value() -> int:
	if StepCache.in_world() and _cached_salvage_value >= 0:
		return _cached_salvage_value
	var stock: Dictionary = (ship_template.salvage_yield if is_instance_valid(ship_template) else {}).duplicate()
	for commodity_id in cargo:
		stock[commodity_id] = int(stock.get(commodity_id, 0)) + int(cargo[commodity_id])
	var value := 0
	for commodity_id in stock:
		var commodity = TemplateDatabase.get_template(commodity_id)
		if commodity is CommodityTemplate:
			value += int(stock[commodity_id]) * commodity.base_value
	if StepCache.in_world():
		_cached_salvage_value = value
	return value


# --- Cargo & Salvage API ---
static func count_units(stock: Dictionary) -> int:
	var total := 0
	for units in stock.values():
		total += int(units)
	return total


func get_cargo_units() -> int:
	return count_units(cargo)


func get_free_cargo() -> int:
	return int(max(0, cargo_capacity - get_cargo_units()))


func tool_index_for_slot(slot: int) -> int:
	var tools: Array = fit.get("tools", [])
	if slot < 0 or slot >= tools.size() or str(tools[slot]) == "":
		return -1
	var index: int = 0
	for i in range(slot):
		if str(tools[i]) != "":
			index += 1
	return index


func lance_index_for_slot(slot: int) -> int:
	var modules: Array = fit.get("modules", [])
	if slot < 0 or slot >= modules.size() or str(modules[slot]) == "":
		return -1
	var mod = TemplateDatabase.get_template(str(modules[slot]))
	if not (mod is ModuleTemplate and not mod.lance.empty()):
		return -1
	var index: int = 0
	for i in range(slot):
		var prev_id: String = str(modules[i])
		var prev_mod = TemplateDatabase.get_template(prev_id) if prev_id != "" else null
		if prev_mod is ModuleTemplate and not prev_mod.lance.empty():
			index += 1
	return index


func _pool_current_and_capacity(ammo_kind: String) -> Array:
	match ammo_kind:
		"decoy":
			return [decoys, get_decoy_capacity()]
		"repair_kit":
			return [repair_kits, get_repair_kit_capacity()]
		"pd_ammo":
			return [pd_ammo, get_pd_ammo_capacity()]
	return [0, 0]


# Ammo/charges that belong to (and leave with) the part currently fitted at `(kind, slot)`, or -1.
func get_fitted_part_ammo(kind: String, slot: int) -> int:
	if kind == "tools":
		var tidx: int = tool_index_for_slot(slot)
		var tools = get_node_or_null("ToolController")
		if tidx >= 0 and is_instance_valid(tools) and tools.has_method("has_magazine") and tools.has_magazine(tidx):
			return int(tools.get_ammo(tidx))
		return -1
	if kind == "modules":
		var modules: Array = fit.get("modules", [])
		if slot < 0 or slot >= modules.size() or str(modules[slot]) == "":
			return -1
		var part_id: String = str(modules[slot])
		var s: Dictionary = PartAmmo.spec(part_id)
		if s.empty():
			return -1
		var ammo_kind: String = str(s.kind)
		if ammo_kind == "lance":
			var lidx: int = lance_index_for_slot(slot)
			var lances: Array = get_lances()
			return int(lances[lidx].nails) if lidx >= 0 and lidx < lances.size() else -1
		var pool: Array = _pool_current_and_capacity(ammo_kind)
		var current: int = int(pool[0])
		var total_cap: int = int(pool[1])
		var slot_cap: int = int(s.capacity)
		var ship_kept: int = int(min(current, max(0, total_cap - slot_cap)))
		return int(clamp(current - ship_kept, 0, slot_cap))
	return -1


# Per-slot charge display for fitted modules (sequential allocation across pooled modules).
func get_fitted_module_display_ammo(slot: int) -> int:
	var modules: Array = fit.get("modules", [])
	if slot < 0 or slot >= modules.size() or str(modules[slot]) == "":
		return -1
	var part_id: String = str(modules[slot])
	var s: Dictionary = PartAmmo.spec(part_id)
	if s.empty():
		return -1
	var ammo_kind: String = str(s.kind)
	if ammo_kind == "lance":
		var lidx: int = lance_index_for_slot(slot)
		var lances: Array = get_lances()
		return int(lances[lidx].nails) if lidx >= 0 and lidx < lances.size() else -1
	var pool: Array = _pool_current_and_capacity(ammo_kind)
	var remaining: int = int(pool[0])
	for i in range(slot + 1):
		var mid: String = str(modules[i])
		if mid == "":
			continue
		var ms: Dictionary = PartAmmo.spec(mid)
		if str(ms.get("kind", "")) != ammo_kind:
			continue
		var cap: int = int(ms.capacity)
		var share: int = int(clamp(remaining, 0, cap))
		if i == slot:
			return share
		remaining -= share
	return 0


# Adds up to `units` of a commodity, limited by free hold space; returns how many fit.
func add_cargo(commodity_id: String, units: int) -> int:
	var added: int = int(min(units, get_free_cargo()))
	if added <= 0:
		return 0
	cargo[commodity_id] = int(cargo.get(commodity_id, 0)) + added
	if PartAmmo.has_ammo(commodity_id):
		PartAmmo.sync_list(cargo_ammo, commodity_id, int(cargo[commodity_id]))
	if is_player():
		GameState.player_cargo = cargo.duplicate()
		GameState.player_cargo_ammo = cargo_ammo.duplicate(true)
	_update_mass()
	return added


# Adds 1 equipment part to cargo with its exact remaining `ammo` (-1 = full).
func add_part_to_cargo(part_id: String, ammo: int = -1, unclamped: bool = false) -> bool:
	if not unclamped and get_free_cargo() <= 0:
		return false
	cargo[part_id] = int(cargo.get(part_id, 0)) + 1
	if PartAmmo.has_ammo(part_id):
		PartAmmo.push(cargo_ammo, part_id, ammo)
	if is_player():
		GameState.player_cargo = cargo.duplicate()
		GameState.player_cargo_ammo = cargo_ammo.duplicate(true)
	_update_mass()
	return true


# Removes 1 equipment part from cargo and returns its ammo (-1 if non-ammo part).
func take_part_from_cargo(part_id: String, prefer_fullest: bool = true) -> int:
	var held: int = int(cargo.get(part_id, 0))
	if held <= 0:
		return -1
	var popped_ammo: int = PartAmmo.pop_fullest(cargo_ammo, part_id, held) if prefer_fullest else PartAmmo.pop_emptiest(cargo_ammo, part_id, held)
	cargo[part_id] = held - 1
	if cargo[part_id] <= 0:
		cargo.erase(part_id)
		cargo_ammo.erase(part_id)
	if is_player():
		GameState.player_cargo = cargo.duplicate()
		GameState.player_cargo_ammo = cargo_ammo.duplicate(true)
	_update_mass()
	return popped_ammo


# Takes up to `units` of a commodity out of the hold; returns how many came out.
func remove_cargo(commodity_id: String, units: int) -> int:
	var removed: int = int(min(units, int(cargo.get(commodity_id, 0))))
	if removed <= 0:
		return 0
	cargo[commodity_id] = int(cargo[commodity_id]) - removed
	if cargo[commodity_id] <= 0:
		cargo.erase(commodity_id)
		cargo_ammo.erase(commodity_id)
	elif PartAmmo.has_ammo(commodity_id):
		PartAmmo.sync_list(cargo_ammo, commodity_id, int(cargo[commodity_id]))
	if is_player():
		GameState.player_cargo = cargo.duplicate()
		GameState.player_cargo_ammo = cargo_ammo.duplicate(true)
	_update_mass()
	return removed


func clear_cargo() -> void:
	cargo.clear()
	cargo_ammo.clear()
	if is_player():
		GameState.player_cargo = {}
		GameState.player_cargo_ammo = {}
	_update_mass()


# Restores the hull, puts out smoulder spots and clears scars; returns hull points restored.
func repair_hull() -> float:
	var restored: float = hull_max - hull
	hull = hull_max
	_clear_smoulders()
	for leak in _leaks:
		if is_instance_valid(leak):
			leak.queue_free()
	_leaks.clear()
	if is_instance_valid(_hull_scars):
		_hull_scars.clear_scars()
	for child in get_children():
		if child.is_in_group(LanceController.LANCE_GROUP):
			child.queue_free()  # Lances stuck in the hull come out
	_update_damage_trails()
	if is_player():
		GameState.player_hull = hull
		GameState.player_hull_scars = []
	return restored


func get_salvage_units() -> int:
	return count_units(salvage)


# Lances stuck in this hull (LanceController strikes; repairs take them out) that `salvager`'s
# launchers take and their quivers have room for.
func recoverable_lances_for(salvager) -> int:
	return LanceController.recoverable_from(self, salvager)


# Pulls one lance that fits one of `salvager`'s launchers out of this hull into its quiver; true if
# it did.
func recover_lance_into(salvager) -> bool:
	return LanceController.recover_from(self, salvager)


# Removes up to `units` from the wreck, taking commodities in name order; returns {id: units}.
func take_salvage(units: int) -> Dictionary:
	var taken := {}
	var ids: Array = salvage.keys()
	ids.sort()
	for commodity_id in ids:
		if units <= 0:
			break
		var amount: int = int(min(units, int(salvage[commodity_id])))
		if amount <= 0:
			continue
		taken[commodity_id] = amount
		units -= amount
		salvage[commodity_id] = int(salvage[commodity_id]) - amount
		if salvage[commodity_id] <= 0:
			salvage.erase(commodity_id)
	if is_wreck and not is_player() and salvage.empty() and not taken.empty():
		call_deferred("despawn")
	return taken


func get_cargo_mass() -> float:
	var total := 0.0
	for commodity_id in cargo:
		var commodity = TemplateDatabase.get_template(commodity_id)
		var unit_mass: float = commodity.unit_mass if commodity is CommodityTemplate else 0.0
		total += unit_mass * int(cargo[commodity_id])
	return total


# Hull and parts (the fit, less lances spent) plus cargo; drag scales with mass, so a loaded ship is
# slower and heavier to turn.
func _update_mass() -> void:
	_cached_cargo_value = -1.0
	_cached_salvage_value = -1
	_cached_dps = -1.0
	var base_mass: float = float(fit_stats.get("mass", ship_template.mass if is_instance_valid(ship_template) else Constants.DEFAULT_SHIP_MASS))
	base_mass -= spent_charge_mass()
	mass = max(1.0, base_mass + get_cargo_mass())


# --- Godot Lifecycle ---
func _ready():
	add_to_group("Agents")
	add_to_group("agent_body")
	EventBus.connect("agent_charged", self, "_on_agent_charged")
	if Settings and not Settings.is_connected("changed", self, "_on_settings_changed"):
		Settings.connect("changed", self, "_on_settings_changed")
	# RigidBody settings for 6DOF space flight
	mode = RigidBody.MODE_RIGID
	gravity_scale = 0.0  # No gravity in space
	can_sleep = false  # Always active


# Timed as the profiler's "agent" section (FrameProfiler; free when none runs).
func _physics_process(delta: float) -> void:
	var tree: SceneTree = get_tree()
	FrameProfiler.begin(tree, "agent")
	_step(delta)
	FrameProfiler.end(tree, "agent")


func _step(delta: float) -> void:
	if not is_wreck and power < power_max:
		power = min(power_max, power + power_regen * delta)
	if afterburner_lit:
		var used = movement_system.get("last_thrust_fraction") if is_instance_valid(movement_system) else 0.0
		var drain: float = float(fit_stats.get("afterburner_thrust", 0.0)) / 1000.0 * Constants.LAW_AFTERBURNER_POWER_PER_KN * float(used if used != null else 0.0) * delta
		if is_wreck or is_docked or not try_spend_power(drain):
			set_afterburner(false)  # Out of power: it goes out
	repairer_active = false
	var repair_rate: float = float(fit_stats.get("repair_rate", 0.0))
	if repair_rate > 0.0 and not is_wreck and not is_docked and hull < hull_max and power > power_max * Constants.REPAIRER_MIN_POWER_SHARE:
		if _repair_buffer <= 0.0 and repair_kits > 0:
			if not (is_player() and GameState.cheat("infinite_ammo")):
				repair_kits -= 1
				if is_player():
					GameState.player_repair_kits = repair_kits
				_update_mass()
			_repair_buffer = Constants.LAW_REPAIRER_HP_PER_KIT
			if not _leaks.empty():
				var leak = _leaks.pop_front()
				if is_instance_valid(leak):
					leak.queue_free()
		if _repair_buffer > 0.0:
			var heal: float = min(hull_max - hull, min(_repair_buffer, repair_rate * delta))
			if heal > 0.0 and try_spend_power(heal * Constants.LAW_REPAIRER_POWER_PER_HP):
				hull = min(hull_max, hull + heal)
				_repair_buffer = max(0.0, _repair_buffer - heal)
				if is_player():
					GameState.player_hull = hull
				repairer_active = true
	if decoys_enabled and decoys > 0 and not is_wreck and not is_docked:
		_decoy_watch -= delta
		if _decoy_watch <= 0.0:
			_decoy_watch = 0.1
			_launch_decoys()
	_apply_leak_thrust()
	var thrust_used = movement_system.get("last_thrust_fraction") if is_instance_valid(movement_system) else null
	var thrust: float = float(thrust_used) if thrust_used != null and not is_wreck and not is_docked else 0.0
	var smoothing: float = 1.0 - exp(-delta / Constants.SIG_ENGINE_SMOOTHING)
	_engine_activity = lerp(_engine_activity, thrust, smoothing)
	var loud := 0.0
	if thrust > 0.0:
		var push: Vector3 = movement_system.last_thrust_vector
		var along: float = linear_velocity.dot(push.normalized()) / max(get_top_speed(), 1.0) if push.length_squared() > 0.0 else 0.0
		loud = thrust * lerp(Constants.SIG_ENGINE_STANDSTILL_SHARE, 1.0, clamp(along, 0.0, 1.0))
	_engine_loudness = lerp(_engine_loudness, loud, smoothing)
	if not Settings.exhausts_shown_for(self):
		_engine_thrust = Vector3.ZERO  # Only the exhausts read it, and they are off
		return
	var pushed: Vector3 = Vector3.ZERO
	if thrust > 0.0:
		var basis: Basis = movement_system._ortho_basis() if is_instance_valid(movement_system) and movement_system.has_method("_ortho_basis") else global_transform.basis.orthonormalized()
		pushed = basis.xform_inv(movement_system.last_thrust_vector)
	_engine_thrust = _engine_thrust.linear_interpolate(pushed, smoothing)


# Venting gas pushes back on the hull where it leaks; off-centre leaks turn the ship. Not on wrecks:
# they would drift and tumble on for minutes.
func _apply_leak_thrust() -> void:
	if _leaks.empty() or is_docked or is_wreck or not is_instance_valid(movement_system):
		return
	for leak in _leaks:
		if not is_instance_valid(leak) or not leak.is_inside_tree():
			continue
		var pressure: float = leak.get_pressure()
		if pressure <= 0.0:
			continue
		var jet_direction: Vector3 = global_transform.basis.xform(leak.outward_local).normalized()
		movement_system.add_external_force_at(-jet_direction * Constants.FUEL_LEAK_THRUST * pressure, leak.global_transform.origin)


# --- RigidBody Physics Integration ---
func _integrate_forces(state: PhysicsDirectBodyState):
	Interp.track_step(self, state.transform)
	if is_docked:
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return
	if not is_instance_valid(navigation_system) or not is_instance_valid(movement_system):
		return
	var tree: SceneTree = get_tree()
	# Wrecks have no thrust but obey the same drag as everything else, so they come to rest. Their
	# spin is damped directly at Constants.ANGULAR_DRAG per second: MovementSystem's drag torque
	# scales with mass, not the moment of inertia, so on a ship's hull it barely slows a spin.
	if is_wreck:
		var has_ext: bool = movement_system._external_force.length_squared() >= 0.0001 or movement_system._external_torque.length_squared() >= 0.0001
		FrameProfiler.begin(tree, "move")
		movement_system.integrate_forces(state)
		FrameProfiler.end(tree, "move")
		state.angular_velocity *= exp(-Constants.ANGULAR_DRAG * state.step)
		if not has_ext and state.linear_velocity.length_squared() < 0.01 and state.angular_velocity.length_squared() < 0.0001:
			state.linear_velocity = Vector3.ZERO
			state.angular_velocity = Vector3.ZERO
			can_sleep = true
			sleeping = true
		return

	if is_platform and navigation_system.get_current_command_type() == navigation_system.CommandType.IDLE and state.linear_velocity.length_squared() < 0.01 and state.angular_velocity.length_squared() < 0.0001 and movement_system._external_force.length_squared() < 0.0001 and movement_system._external_torque.length_squared() < 0.0001:
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		can_sleep = true
		sleeping = true
		return

	# Update navigation logic (determines what forces/torques to apply)
	navigation_system.update_navigation(state.step)
	
	# Apply forces and drag via movement system
	FrameProfiler.begin(tree, "move")
	movement_system.integrate_forces(state)
	FrameProfiler.end(tree, "move")


# --- Public Command API (Delegates to NavigationSystem) ---
func command_stop():
	if is_instance_valid(navigation_system):
		navigation_system.set_command_stopping()
	else:
		printerr("AgentBody: Cannot command_stop - NavigationSystem invalid.")


func command_move_to(position: Vector3):
	if is_instance_valid(navigation_system):
		navigation_system.set_command_move_to(position)
	else:
		printerr("AgentBody: Cannot command_move_to - NavigationSystem invalid.")


func command_move_direction(direction: Vector3):
	if is_instance_valid(navigation_system):
		navigation_system.set_command_move_direction(direction)
	else:
		printerr("AgentBody: Cannot command_move_direction - NavigationSystem invalid.")


func command_idle():
	if is_instance_valid(navigation_system):
		navigation_system.set_command_idle()
	else:
		printerr("AgentBody: Cannot command_idle - NavigationSystem invalid.")


func command_approach(target: Spatial, at_weapons: bool = false):
	if is_instance_valid(navigation_system):
		navigation_system.set_command_approach(target, at_weapons)
	else:
		printerr("AgentBody: Cannot command_approach - NavigationSystem invalid.")


# Circles `target` at `distance` m, or (none given) at the distance it is at now.
func command_orbit(target: Spatial, distance: float = -1.0):
	if not is_instance_valid(target):
		printerr("AgentBody: command_orbit - Invalid target node provided.")
		if is_instance_valid(navigation_system):
			navigation_system.set_command_stopping()
		return

	if is_instance_valid(navigation_system):
		var vec_to_target_local = to_local(target.global_transform.origin)
		var orbit_clockwise = vec_to_target_local.x > 0.01

		# Always capture the current distance. The NavigationSystem will handle
		# gently pushing the agent out if this distance is too close.
		var captured_orbit_dist = distance if distance > 0.0 else global_transform.origin.distance_to(
			target.global_transform.origin
		)

		navigation_system.set_command_orbit(target, captured_orbit_dist, orbit_clockwise)
	else:
		printerr("AgentBody: Cannot command_orbit - NavigationSystem invalid.")


# Nose on `target`, easing off to a drift (an NPC making up its mind about it).
func command_watch(target: Spatial):
	if sleeping:
		sleeping = false
	if is_instance_valid(navigation_system):
		navigation_system.set_command_watch(target)
	else:
		printerr("AgentBody: Cannot command_watch - NavigationSystem invalid.")


# Charge `target` at full speed, nose first (a kinetic lance; command_charge), running up as needed.
func command_charge(target: Spatial):
	if is_instance_valid(navigation_system):
		navigation_system.set_command_charge(target)
	else:
		printerr("AgentBody: Cannot command_charge - NavigationSystem invalid.")


func command_flee(target: Spatial):
	if is_instance_valid(navigation_system):
		navigation_system.set_command_flee(target)
	else:
		printerr("AgentBody: Cannot command_flee - NavigationSystem invalid.")


func command_align_to(
	direction: Vector3,
	apply_forward_thrust: bool = false,
	forward_thrust_scale: float = 1.0,
	persist_until_cleared: bool = false
):
	if is_instance_valid(navigation_system):
		navigation_system.set_command_align_to(
			direction,
			apply_forward_thrust,
			forward_thrust_scale,
			persist_until_cleared
		)
	else:
		printerr("AgentBody: Cannot command_align_to - NavigationSystem invalid.")


# --- Public Getters ---
func get_interaction_radius() -> float:
	return interaction_radius


# --- Despawn ---
func despawn():
	if _despawning:
		return
	_despawning = true
	if Constants.VERBOSE_RUNTIME_LOGS:
		print("AgentBody '", self.name, "' despawning...")
	EventBus.emit_signal("agent_despawning", self)
	# Spawned agents sit under their scene's root in the agent container: free that root too.
	var root: Node = get_parent()
	var owner_root: Node = root if is_instance_valid(root) and root.get_parent() == GlobalRefs.agent_container else self
	owner_root.call_deferred("queue_free")
