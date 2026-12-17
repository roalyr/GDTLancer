# Tests for ShipStats: the docking view's ship numbers, one way for the ship flown and the store's
# hulls, each coloured by what it is about; and the power flow, red where it drains.

extends GutTest

const ShipStats = preload("res://src/core/ui/helpers/ship_stats.gd")

const STATS = {"hull": 85.0, "power_capacity": 117.0, "power_regen": 6.0, "cargo_capacity": 31.0, "linear_thrust": 480000.0,
	"signature": 1200.0, "sensor_strength": 1.0}


func _by_caption(items: Array) -> Dictionary:
	var out := {}
	for item in items:
		out[item.caption] = item
	return out


func test_the_numbers_and_their_looks():
	var ship := ShipTemplate.new()
	ship.tool_slots_small = 2
	ship.tool_slots_medium = 1
	ship.module_slots = 1
	var items: Dictionary = _by_caption(ShipStats.entries(STATS, 5600.0, ship))
	assert_eq(items.HULL.value, "85")
	assert_eq(items.HULL.look, "StatHull")
	assert_eq(items.POWER.look, "StatPower", "Power blue, as the HUD's energy bar")
	assert_eq(items.CARGO.look, "StatCargo", "cargo tan, as its bar")
	assert_eq(items["TOP SPEED"].value, "%d m/s" % int(480000.0 / (5600.0 * Constants.LINEAR_DRAG)))
	assert_eq(items.MASS.value, "5.6 t")
	assert_eq(items.TOOLS.value, "2 SMALL + 1 MEDIUM", "The slots, when the hull is known")
	var brief: Dictionary = _by_caption(ShipStats.entries(STATS, 5600.0, ship, true))
	assert_true(brief.has("SIGNATURE"), "The store's rows: includes signature")
	assert_false(brief.has("SENSORS"), "The store's rows: omits detailed sensor multiplier")
	assert_true(brief.has("TOP SPEED"))
	var theme: Theme = load("res://assets/themes/main_theme.tres")
	for look in ["StatCaption", "StatHull", "StatPower", "StatCargo", "StatMotion", "StatSensors", "StatWarning"]:
		assert_true(theme.get(look + "/base_type") != null, "main_theme has the look " + look)


func test_the_power_flow_warns_when_it_drains():
	var items: Dictionary = _by_caption(ShipStats.power_entries(6.0, 0.0, 10.0, 120.0, 0.0))
	assert_eq(items.NET.value, "-4.0/s")
	assert_eq(items.NET.look, "StatWarning", "A drain reads red")
	assert_eq(items["FULL TO EMPTY"].value, "30 s")
	items = _by_caption(ShipStats.power_entries(6.0, 0.0, 5.0, 120.0, 0.0))
	assert_eq(items.NET.look, "StatPower")
	assert_false(items.has("FULL TO EMPTY"))


func test_fill_lays_out_a_caption_over_each_value():
	var grid = ShipStats.new_grid(4)
	add_child_autofree(grid)
	ShipStats.fill(grid, ShipStats.entries(STATS, 5600.0))
	var cell: Node = grid.get_node("HULL")
	assert_eq(cell.get_node("Caption").text, "HULL")
	assert_eq(cell.get_node("Value").text, "85")
	assert_eq(cell.get_node("Value").theme_type_variation, "StatHull")
	ShipStats.fill(grid, ShipStats.entries(STATS, 5600.0, null, true))
	assert_eq(grid.get_child_count(), 7, "Refilled: the old cells gone")


func test_fill_two_rows_computes_columns_for_brief_and_full():
	var s := ShipTemplate.new()
	s.apparent_radius = 12.0
	s.tool_slots_small = 1
	s.module_slots = 1
	var grid = ShipStats.new_grid(3)
	add_child_autofree(grid)
	var brief_items: Array = ShipStats.entries(STATS, 5600.0, s, true)
	assert_eq(brief_items.size(), 10)
	ShipStats.fill(grid, brief_items, 2)
	assert_eq(grid.columns, 5, "10 brief stats fit cleanly in 2 rows of 5 columns")
	var full_items: Array = ShipStats.entries(STATS, 5600.0, s, false)
	assert_eq(full_items.size(), 13)
	ShipStats.fill(grid, full_items, 2)
	assert_eq(grid.columns, 7, "13 full stats fit cleanly in 2 rows of 7 columns")


func test_entries_group_same_color_stats_together():
	var s := ShipTemplate.new()
	s.apparent_radius = 12.0
	s.tool_slots_small = 1
	s.module_slots = 1
	var rich := STATS.duplicate()
	rich["repair_rate"] = 5.0
	rich["pd_damage"] = 8.0
	rich["lance_accel"] = 0.5
	rich["fire_control"] = 0.25
	for brief in [false, true]:
		var items: Array = ShipStats.entries(rich, 5600.0, s, brief)
		var seen_looks := {}
		var prev_look: String = ""
		for item in items:
			if item.look != prev_look:
				assert_false(seen_looks.has(item.look), "Color group %s should be contiguous (brief=%s)" % [item.look, str(brief)])
				seen_looks[item.look] = true
				prev_look = item.look


func test_stat_flow_wraps_to_new_rows_when_width_is_narrow():
	var s := ShipTemplate.new()
	s.apparent_radius = 12.0
	s.tool_slots_small = 1
	s.module_slots = 1
	var host := Control.new()
	host.rect_size = Vector2(800, 300)
	add_child_autofree(host)
	var flow: Container = ShipStats.new_flow(16, 6)
	flow.set_anchors_and_margins_preset(Control.PRESET_TOP_WIDE)
	host.add_child(flow)
	ShipStats.fill(flow, ShipStats.entries(STATS, 5600.0, s, false))
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	var wide_h: float = flow.get_combined_minimum_size().y
	assert_true(wide_h > 0.0, "Wide flow has positive height")
	for child in flow.get_children():
		assert_true(child.rect_position.x + child.rect_size.x <= 800.5, "Wide child stays within 800px")

	host.rect_size = Vector2(240, 300)
	flow.rect_size.x = 240.0
	flow.queue_sort()
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	var narrow_h: float = flow.get_combined_minimum_size().y
	assert_gt(narrow_h, wide_h, "Narrow container wraps stats into more rows")
	for child in flow.get_children():
		assert_true(child.rect_position.x + child.rect_size.x <= 240.5, "Narrow child wraps instead of overflowing 240px")


func test_top_speed_includes_afterburner_thrust():
	var stats: Dictionary = STATS.duplicate()
	stats["afterburner_thrust"] = 240000.0
	var items: Dictionary = _by_caption(ShipStats.entries(stats, 5600.0))
	assert_eq(items["TOP SPEED"].value, "%d m/s" % int((480000.0 + 240000.0) / (5600.0 * Constants.LINEAR_DRAG)))


func test_ship_stats_include_size_signature_turn_and_utility_stats():
	var ship = ShipTemplate.new()
	ship.apparent_radius = 12.5
	ship.module_slots = 2
	var stats := {
		"hull": 100.0,
		"power_capacity": 200.0,
		"power_regen": 15.0,
		"cargo_capacity": 40.0,
		"linear_thrust": 400000.0,
		"angular_thrust": 60000.0,
		"signature": 1500.0,
		"sensor_strength": 2.0,
		"repair_rate": 5.0,
		"fire_control": 0.25,
		"pd_damage": 8.0,
		"lance_accel": 0.5,
	}
	var full_text: String = ShipStats.text(ShipStats.entries(stats, 6000.0, ship, false))
	assert_string_contains(full_text, "SIZE 25 m")
	assert_string_contains(full_text, "SIGNATURE 1.5 km")
	assert_string_contains(full_text, "TURN 60 kN")
	assert_string_contains(full_text, "REPAIR +5.0/s")
	assert_string_contains(full_text, "FIRE CONTROL +25%")
	assert_string_contains(full_text, "POINT DEFENSE 8")
	assert_string_contains(full_text, "LANCE BOOST +50%")

	var brief_text: String = ShipStats.text(ShipStats.entries(stats, 6000.0, ship, true))
	assert_string_contains(brief_text, "SIZE 25 m")
	assert_string_contains(brief_text, "SIGNATURE 1.5 km")

	var now_text: String = ShipStats.text(ShipStats.now_entries(100.0, 100.0, 200.0, 200.0, 0.0, 100.0, 6000.0, 1500.0))
	assert_string_contains(now_text, "SIGNATURE NOW 6.0 km")
