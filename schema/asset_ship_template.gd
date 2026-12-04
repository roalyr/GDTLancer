# Defines ships.

extends AssetTemplate
class_name ShipTemplate

export var ship_model_name: String = "Default Ship Model"  # Its name in the store and on the HUD ("Hornet (Interceptor)")
export var model_name: String = ""  # Short model name ("Hornet")
export var hull_line: String = ""  # "combat", "industrial", or "logistics"
export var hull_class: String = ""  # "interceptor", "skiff", "bulk_freighter", etc.
export var weight_class: String = ""  # "light", "medium", "heavy", "superheavy", "subcapital"
export var default_role: String = ""  # "patrol", "escort", "mine", "trade"
export var base_value: int = 1000  # WP; buy price at the home station (the hull flown is traded in for half)
export(PackedScene) var ship_scene: PackedScene  # Its model: a ship scene (scenes/prefabs/ships/; the Models tab makes them)
export var hull_integrity: int = 100  # Hull points: the damage it takes before it is wrecked
export var cargo_capacity: int = 100  # Units of cargo its hold takes
export var interaction_radius: float = 15.0  # m: its size for approaching it (how close ships come, camera framing, hull scars)
export var apparent_radius: float = 12.0  # Visual size (m); camera distances and framing scale from it.
export var signature: float = 1500.0  # m; base detectability of the hull (see Constants SIGNATURE block)
export var sensor_strength: float = 1.0  # Detects ships within their signature times this


# --- Tool Mounts ---
export var tool_slots_small: int = 2  # Number of small weapon mounts
export var tool_slots_medium: int = 0  # Number of medium weapon mounts
export var tool_slots_large: int = 0  # Number of large weapon mounts
export var module_slots: int = 2  # Number of module slots
export var module_slot_size: String = "large"  # Every bay's size: a module fits a bay of its size or larger (ShipFit; a hand-made hull's take any)
export var equipped_tools: Array = []  # Default fit: UtilityToolTemplate ids, small slots first, then medium, then large
export var equipped_modules: Array = []  # Default fit: ModuleTemplate ids
export var salvage_yield: Dictionary = {}  # Commodity id -> units left in this ship's wreck (plus its cargo)

# --- Power ---
export var power_capacity: float = 100.0  # Power when full: tools spend it each cycle, power_regen refills it
export var power_regen: float = 10.0  # Per second

# --- RigidBody Physics (6DOF Flight) ---
export var mass: float = Constants.DEFAULT_SHIP_MASS  # kg, the bare hull (parts, rounds and cargo add theirs)
export var linear_thrust: float = Constants.DEFAULT_LINEAR_THRUST  # Forward/backward/strafe thrust force
export var angular_thrust: float = Constants.DEFAULT_ANGULAR_THRUST  # Rotational torque
export var alignment_threshold_angle_deg: float = Constants.DEFAULT_ALIGNMENT_ANGLE_THRESHOLD  # Degrees: an autopilot turns to within this of its heading before it thrusts

# --- Laws and lineage (ShipLaws) ---
export var model_scale: float = 1.0  # The model is drawn this much larger (a ship's length grows with its size)
export var variant_type: int = 0  # Lineage 1-3 of a ship built from genes; 0 for a hand-made hull
export var law_genes: Dictionary = {}  # The genes it was built from (ShipLaws)