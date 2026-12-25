# FactionTemplate: one faction (database/factions/<id>.tres): who it is at war with, how it treats
# the player, what it pays for, how its ships and stations look, and what its havens fly (pilots and archetypes: FactionRoster). Read as a
# Dictionary by its id (TemplateDatabase.factions; to_spec gives the keys).
# "player" is the player's faction (no file); NPCs treat the player by standing (Standing: the
# faction's starting_standing, 0 if none) or a grudge (the player shot them).

extends Template
class_name FactionTemplate

# Fields that apply only when another field has some values (the dev tool hides the others):
# field -> {other field: [values it applies with]} or {other field: {"not": [values it does not]}}.
const SHOWN_WHEN = {
	"starting_standing": {"no_standing": [false]},
	"subcapital_families": {"subcapitals": [true]},
	"archetype_shares": {"roster": [[]]},
}

export var display_name: String = ""  # Its name as the player reads it (its id is the file name)
export var tag: String = ""  # Short faction tag shown in the top HUD and pilot standings (e.g. "FL", "VAF")
export var color: Color = Color(1, 1, 1, 1)  # Its brackets and names on the HUD
export var enemies: Array = []  # Faction ids it is at war with (both ways: either side's list counts)
export var rivals: Array = []  # Faction ids with closed docks (symmetric; no open war)
export var starting_standing: float = 0.0  # The player's standing with it in a new game, -1 to 1
export var no_standing: bool = false  # Aliens: no standing or bounties; they react on the spot
export var outlaw: bool = false  # Pirates: dock only at their own havens, turned away from every other, and their armed ships hunt
export var grey_market: bool = false  # Havens welcome grey-market outlaws; grey-market outlaws may dock at grey_market and open_havens (unless enemy/rival)
export var loose_affiliation: bool = false  # Ships do not trigger faction-wide _assist swarming
export var distress: bool = false  # Its ships call maydays its patrols answer (BeaconNetwork)
export var silent: bool = false  # Sends no radio (Radio)
export var territory: float = 0.0  # m round its haven where any ship is its enemy (0: none; Agent.is_enemy_of)
export var hive_growth: bool = false  # Grows extra drones from delivered cargo mass (decoupled from territory)
export var salvage_as: String = ""  # Its wrecks hold this commodity instead, all their salvage (aliens: biotech)
export var escorts: bool = false  # Its workers take escorts, who share their sales (Wages)
export var patrol_wages: bool = false  # Pays armed ships docking at its havens for their time out (Wages)
export var open_havens: bool = false  # Its havens welcome every faction but outlaws and aliens, as a neutral one does (a free port: Havens.welcome)
export var subcapitals: bool = false  # Whether this faction fields timed sub-capitals
export var subcapital_families: Array = []  # Optional subset of Constants.SUBCAPITAL_FAMILIES; empty means all flown sub-capital families
export var alien_hud_color: bool = false  # Purple HUD brackets/marks (replaces hardcoded XENOHIVE_FACTION)
export var unrated_pilots: bool = false  # Pilots spawn unranked (level = -1, judgement = 1.0)
export(String, FILE, "*.tres") var hull_material: String = ""  # Paint on its ships' painted surfaces (ModelLooks)
export(String, FILE, "*.tres") var station_material: String = ""  # Paint on its stations' painted surfaces
export(String, FILE, "*.tscn") var ship_scene: String = ""  # A hull of its own its ships fly instead of their archetype's (aliens); "" none
export var traffic: Dictionary = {}  # Family ("" any) -> how many of its ships travel the sectors and work Elace's hotspot (Traffic)
export var pilot_shares: Dictionary = {}  # What its havens fly (FactionRoster): pilot level ("rookie", "regular", "veteran", "ace") -> share; empty: Constants PILOT_LEVEL_SHARES
export var archetype_shares: Dictionary = {}  # and archetype ("trader_medium"...) -> share, among those the pilot's level may fly. Empty: flies nothing
export var roster: Array = []  # Optional per-entry roster: [{"archetype": String, "share": float, "job": String, "behavior": Dictionary}] (when non-empty, supersedes archetype_shares)


# The faction as the code reads it (TemplateDatabase.factions): "territory" and "salvage_as" only
# when it has them, so `has("territory")` tells a territorial faction.
func to_spec() -> Dictionary:
	var spec := {
		"name": display_name, "tag": tag, "color": color, "enemies": enemies.duplicate(), "rivals": rivals.duplicate(), "standing": starting_standing,
		"no_standing": no_standing, "outlaw": outlaw, "grey_market": grey_market, "loose_affiliation": loose_affiliation,
		"distress": distress, "silent": silent, "hive_growth": hive_growth, "escorts": escorts,
		"patrol_wages": patrol_wages, "open_havens": open_havens, "subcapitals": subcapitals,
		"subcapital_families": subcapital_families.duplicate(), "alien_hud_color": alien_hud_color, "unrated_pilots": unrated_pilots,
		"hull_material": hull_material, "station_material": station_material, "ship_scene": ship_scene,
		"pilot_shares": pilot_shares.duplicate(), "archetype_shares": archetype_shares.duplicate(), "roster": roster.duplicate(true), "traffic": traffic.duplicate(),
	}
	if territory > 0.0:
		spec["territory"] = territory
	if salvage_as != "":
		spec["salvage_as"] = salvage_as
	return spec
