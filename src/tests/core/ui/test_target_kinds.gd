# Tests for TargetKinds: ships and stations coloured by side to the player, not faction; the rest
# by kind.

extends GutTest

const TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
const DockableStationScript = preload("res://src/scenes/game_world/station/dockable_station.gd")


func after_each():
	GameState.reset_state()


func _station(faction: String) -> Node:
	var station = StaticBody.new()
	station.set_script(load("res://src/scenes/game_world/station/faction_station.gd"))
	station.faction = faction
	return station


func test_stations_by_side():
	var verdant = _station("verdant")
	var hive = _station("xenohive")
	assert_eq(TargetKinds.kind_of(verdant), "other", "Not in the tree yet: no groups")
	assert_eq(TargetKinds.side_of(verdant, null), "neutral", "Neutral standing: white-grey")
	GameState.player_standing["verdant"] = 1.0
	assert_eq(TargetKinds.side_of(verdant, null), "allied", "Friendly standing: green")
	GameState.player_standing["verdant"] = -1.0
	assert_eq(TargetKinds.side_of(verdant, null), "hostile", "Hostile standing: red")
	assert_eq(TargetKinds.side_of(hive, null), "hostile", "The hive takes anyone near it for an enemy")
	assert_eq(TargetKinds.side_color("allied"), Constants.COLOR_UI_TARGET_ALLIED)
	verdant.free()
	hive.free()


func test_kinds_get_their_own_colours():
	var beacon := Spatial.new()
	beacon.add_to_group("beacon")
	var planet := Spatial.new()
	planet.add_to_group("celestial")
	assert_eq(TargetKinds.color_of(beacon, null), Constants.COLOR_UI_BEACON)
	assert_eq(TargetKinds.color_of(planet, null), Constants.COLOR_UI_BODY)
	beacon.free()
	planet.free()


func test_marks_fade_with_distance_but_never_out():
	var Bracket = load("res://src/core/ui/main_hud/projected_target_bracket.gd")
	assert_eq(Bracket.mark_fade(100.0), 1.0, "Near: full strength")
	assert_eq(Bracket.mark_fade(Constants.HUD_MARK_FADE_FAR * 10.0), Constants.HUD_MARK_FADE_MIN, "Far: faint, not gone")
	var middle: float = Bracket.mark_fade((Constants.HUD_MARK_FADE_NEAR + Constants.HUD_MARK_FADE_FAR) * 0.5)
	assert_true(middle < 1.0 and middle > Constants.HUD_MARK_FADE_MIN, "Between: in between")


# A faction's patrol beacon (a picket) by the player's standing with it, as its ships and stations;
# a factionless or other beacon stays amber. Same shape: an empty triangle.
func test_a_patrol_beacon_takes_its_sides_colour():
	var beacon = StaticBody.new()
	beacon.set_script(load("res://src/scenes/game_world/sector_layout/beacon.gd"))
	beacon.kind = "patrol"
	beacon.faction = "verdant"
	add_child_autofree(beacon)
	assert_eq(TargetKinds.kind_of(beacon), "beacon", "A triangle like any beacon")
	assert_eq(TargetKinds.color_of(beacon, null), TargetKinds.side_color("neutral"), "Neutral standing: white-grey")
	GameState.player_standing["verdant"] = 1.0
	assert_eq(TargetKinds.color_of(beacon, null), TargetKinds.side_color("allied"), "Friendly: green")
	GameState.player_standing["verdant"] = -1.0
	assert_eq(TargetKinds.color_of(beacon, null), TargetKinds.side_color("hostile"), "Hostile: red")
	beacon.faction = ""
	assert_eq(TargetKinds.color_of(beacon, null), Constants.COLOR_UI_BEACON, "No faction: amber")


func test_a_maydays_beacon_is_its_own_kind_in_red():
	var beacon = StaticBody.new()
	beacon.set_script(load("res://src/scenes/game_world/sector_layout/beacon.gd"))
	beacon.kind = "distress"
	add_child_autofree(beacon)
	assert_eq(TargetKinds.kind_of(beacon), "distress")
	assert_eq(TargetKinds.color_of(beacon, null), Constants.COLOR_UI_DISTRESS)


class FakePlatform extends Node:
	var is_platform: bool = true
	var faction: String = "verdant"

	func get_faction_color() -> Color:
		return Color.green


class FakeShipForScale extends Node:
	var ship_template = null


func test_weapon_platform_has_dedicated_kind_and_side_color():
	var prev = GameState.player_standing.get("verdant", null)
	var platform := FakePlatform.new()
	add_child_autofree(platform)
	assert_eq(TargetKinds.kind_of(platform), "platform")
	GameState.player_standing["verdant"] = -1.0
	assert_eq(TargetKinds.color_of(platform, null), TargetKinds.side_color("hostile"))
	GameState.player_standing["verdant"] = 1.0
	assert_eq(TargetKinds.color_of(platform, null), TargetKinds.side_color("allied"))
	if prev == null:
		GameState.player_standing.erase("verdant")
	else:
		GameState.player_standing["verdant"] = prev


func test_ship_marker_scale_tracks_weight_class_from_light_to_subcapital():
	var TargetMarker = preload("res://src/core/ui/main_hud/target_marker.gd")
	var cases := [
		[0.5, 1.0],
		[1.0, 1.25],
		[2.4, 1.5],
		[5.0, 1.75],
		[14.0, 2.0],
	]
	for pair in cases:
		var ship := FakeShipForScale.new()
		var tpl := ShipTemplate.new()
		tpl.mass = float(pair[0]) * Constants.LAW_SHIP_REF_MASS
		ship.ship_template = tpl
		add_child_autofree(ship)
		assert_almost_eq(TargetMarker.ship_scale_for(ship), float(pair[1]), 0.001, "s=%.1f" % pair[0])

	var marker = TargetMarker.new()
	add_child_autofree(marker)
	marker.set_mark("ship", false, false, -1, 1.75)
	assert_almost_eq(marker.size_scale, 1.75, 0.001)
	marker.set_mark("platform", true, false, -1, 1.0)
	assert_eq(marker.kind, "platform")
	assert_almost_eq(marker.size_scale, 1.0, 0.001)
