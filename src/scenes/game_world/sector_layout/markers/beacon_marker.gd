# BeaconMarker: a point of a sector's map the AI goes by. `kind`: "patrol" (a faction's, `owner`:
# its patrol ships go round them, its safe zone), "field" (a rock field to mine: `rocks` of them
# within `radius`, `ring`: only the outer share past it, round a planet) or "landmark" (a point
# routes go through; every planet and moon gets one by itself; `player_visible` shows it on the HUD)
# or "entry" (where ships jumping in arrive, the player and travellers alike, `radius` out from it;
# one a sector. A new game starts docked at its home port, here only when it names none).

tool
extends "res://src/scenes/game_world/sector_layout/markers/layout_marker.gd"

# Fields that apply only when another field has some values (the dev tool hides the others):
# field -> {other field: [values it applies with]} or {other field: {"not": [values it does not]}}.
const SHOWN_WHEN = {
	"owner_faction": {"kind": ["patrol"]},
	"rocks": {"kind": ["field"]},
	"ring": {"kind": ["field"]},
	"player_visible": {"kind": ["landmark"]},  # Fields always show; paid pickets do (Wages); the entry is no beacon
}

export(String, "patrol", "field", "landmark", "entry") var kind: String = "landmark" setget _set_kind  # What it is: patrol (a faction's round), field (rocks to mine), landmark (a waypoint) or entry (where ships jump in)
export var beacon_name: String = ""  # Its name on the HUD and in radio talk (empty: the node's name)
export var owner_faction: String = ""  # A patrol beacon's faction
export var radius: float = 0.0 setget _set_radius  # m; 0: the traffic radius (Constants BEACON_TRAFFIC_RADIUS)
export var rocks: int = 0  # A field's rocks
export(float, 0.0, 0.99, 0.05) var ring: float = 0.0  # Inner empty hole as a fraction of radius (0.0 = filled disk, 0.4 = ring from 40% to 100% of radius)
export var player_visible: bool = false  # A landmark shown on the HUD (fields always are)


func _set_kind(value: String) -> void:
	kind = value
	_update_ring()


func _set_radius(value: float) -> void:
	radius = value
	_update_ring()


func _ring_radius() -> float:
	return radius if radius > 0.0 else Defaults.BEACON_TRAFFIC_RADIUS


func _ring_color() -> Color:
	match kind:
		"patrol":
			return Color(0.5, 1.0, 0.5, 0.7)
		"field":
			return Color(1.0, 0.8, 0.4, 0.7)
		"entry":
			return Color(0.6, 0.8, 1.0, 0.7)
	return Color(0.8, 0.8, 0.8, 0.5)


func to_spec(at: Vector3) -> Dictionary:
	var spec := {"kind": kind, "name": beacon_name, "at": at}
	if kind == "patrol" and owner_faction != "":  # Only what applies to its kind (SHOWN_WHEN)
		spec["owner"] = owner_faction
	if radius > 0.0:
		spec["radius"] = radius
	if kind == "field":
		spec["rocks"] = rocks
		if ring > 0.0:
			spec["ring"] = ring
	if kind == "landmark" and player_visible:
		spec["player_visible"] = true
	return attach(spec)
