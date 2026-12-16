# ShipStats: a ship's numbers as the docking view shows them, the same for the ship flown (its
# header) and the store's hulls (their rows): each a small dim caption over its value, coloured by
# what it is about, as the HUD's bars are (main_theme's Stat* looks: hull white, power blue, cargo
# tan, motion green, sensors amber; what runs the power down, StatWarning). `entries` makes them,
# `fill` lays them out in a grid of fixed columns. Not a flow container: in a scrolled list its
# height hangs on its width and the layout never settled (the docking view hung).

extends Reference

const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const Fitting = preload("res://src/core/systems/fitting.gd")
const StatFlow = preload("res://src/core/ui/helpers/stat_flow.gd")

const SLOT_SIZES = ["small", "medium", "large"]
const HULL_LOW_SHARE = 0.35  # As the HUD's hull bar (awareness_zone.tscn Hull low_share)
const STAT_LABELS = {
	"hull": ["part.stat.hull", 1.0],
	"power_capacity": ["part.stat.power_capacity", 1.0],
	"power_regen": ["part.stat.power_regen", 1.0],
	"cargo_capacity": ["part.stat.cargo_capacity", 1.0],
	"linear_thrust": ["part.stat.linear_thrust", 0.001],
	"angular_thrust": ["part.stat.angular_thrust", 0.001],
	"signature": ["part.stat.signature", 1.0],
	"sensor_strength": ["part.stat.sensor_strength", 1.0],
	"decoy_charges": ["part.stat.decoy_charges", 1.0],
	"afterburner_thrust": ["part.stat.afterburner_thrust", 0.001],
	"fire_control": ["part.stat.fire_control", 100.0],
	"repair_rate": ["part.stat.repair_rate", 1.0],
	"repair_kits": ["part.stat.repair_kits", 1.0],
	"winch_bonus": ["part.stat.winch_bonus", 100.0],
	"lance_accel": ["part.stat.lance_accel", 100.0],
	"engine_quiet": ["part.stat.engine_quiet", 100.0],
	"pd_damage": ["part.stat.pd_damage", 1.0],
}


# The fitted numbers (`stats`: ShipFit.compute_stats) of `ship` (a ShipTemplate, for its slots;
# null: none shown), `mass` kg. `brief`: what tells hulls apart in the store, not every number.
# [{"caption", "value", "look"}].
static func entries(stats: Dictionary, mass: float, ship = null, brief: bool = false) -> Array:
	var out: Array = []
	var thrust: float = float(stats.get("linear_thrust", 0.0))
	var afterburner: float = float(stats.get("afterburner_thrust", 0.0))
	var top_speed: float = (thrust + afterburner) / max(mass * Constants.LINEAR_DRAG, 0.001)
	# White (StatHull)
	out.append(_entry("HULL", "%d" % int(stats.get("hull", 0.0)), "StatHull"))
	if ship is ShipTemplate and ship.apparent_radius > 0.0:
		out.append(_entry("SIZE", Strings.t("unit.m", [int(round(ship.apparent_radius * 2.0))]), "StatHull"))
	if ship is ShipTemplate:
		var tools: Array = []
		for size in SLOT_SIZES:
			var count: int = int(ship.get("tool_slots_" + size))
			if count > 0:
				tools.append("%d %s" % [count, Strings.t("size." + size).to_upper()])
		out.append(_entry("TOOLS", PoolStringArray(tools).join(" + ") if not tools.empty() else Strings.t("stat.none"), "StatHull"))
		out.append(_entry("MODULES", "%d %s" % [ship.module_slots, Strings.t("size." + str(ShipFit.module_slot_size(ship))).to_upper()] if ship.module_slots > 0 else Strings.t("stat.none"), "StatHull"))
	if not brief:
		if float(stats.get("repair_rate", 0.0)) > 0.0:
			out.append(_entry("REPAIR", Strings.t("unit.per_s_plus", [float(stats.get("repair_rate", 0.0))]), "StatHull"))
		if float(stats.get("pd_damage", 0.0)) > 0.0:
			out.append(_entry("POINT DEFENSE", "%d" % int(round(float(stats.get("pd_damage", 0.0)))), "StatHull"))
	# Blue (StatPower)
	out.append(_entry("POWER", "%d" % int(stats.get("power_capacity", 0.0)), "StatPower"))
	out.append(_entry("CHARGE", Strings.t("unit.per_s_plus_int", [int(stats.get("power_regen", 0.0))]), "StatPower"))
	# Tan (StatCargo)
	out.append(_entry("CARGO", "%d" % int(stats.get("cargo_capacity", 0.0)), "StatCargo"))
	# Green (StatMotion)
	out.append(_entry("TOP SPEED", Strings.t("unit.m_s", [int(top_speed)]), "StatMotion"))
	if not brief:
		out.append(_entry("THRUST", Strings.t("unit.kn", [int(thrust / 1000.0)]), "StatMotion"))
		out.append(_entry("TURN", Strings.t("unit.kn", [int(float(stats.get("angular_thrust", 0.0)) / 1000.0)]), "StatMotion"))
	out.append(_entry("MASS", Strings.t("unit.t", [mass / 1000.0]), "StatMotion"))
	if not brief and float(stats.get("lance_accel", 0.0)) > 0.0:
		out.append(_entry("LANCE BOOST", "+%d%%" % int(round(float(stats.get("lance_accel", 0.0)) * 100.0)), "StatMotion"))
	# Amber (StatSensors)
	out.append(_entry("SIGNATURE", Strings.t("unit.km", [float(stats.get("signature", 0.0)) / 1000.0]), "StatSensors"))
	if not brief:
		out.append(_entry("SENSORS", "x%.1f" % float(stats.get("sensor_strength", 1.0)), "StatSensors"))
		if float(stats.get("fire_control", 0.0)) > 0.0:
			out.append(_entry("FIRE CONTROL", "+%d%%" % int(round(float(stats.get("fire_control", 0.0)) * 100.0)), "StatSensors"))
	return out


# How the ship stands now (the HUD's SHIP window): hull, power and speed against their most;
# StatWarning when the hull is as low as the HUD's bar flags it.
static func now_entries(hull: float, hull_max: float, power: float, power_max: float, speed: float, top_speed: float, signature: float = -1.0, base_signature: float = 0.0) -> Array:
	var low: bool = hull_max > 0.0 and hull / hull_max < HULL_LOW_SHARE
	var out := [_entry("HULL NOW", "%d / %d" % [ceil(hull), hull_max], "StatWarning" if low else "StatHull"),
		_entry("POWER NOW", "%d / %d" % [floor(power), power_max], "StatPower"),
		_entry("SPEED NOW", "%d / %s" % [speed, Strings.t("unit.m_s", [top_speed])], "StatMotion")]
	if signature >= 0.0:
		var hot: bool = base_signature > 0.0 and signature > base_signature * 1.5
		out.append(_entry("SIGNATURE NOW", Strings.t("unit.km", [signature / 1000.0]), "StatWarning" if hot else "StatSensors"))
	return out


# Where the power goes (FittingWindow.power_flow's numbers): the reactor's charge, a shroud's draw,
# the tools' draw all on, the net (StatWarning when it drains), the afterburner's.
static func power_entries(regen: float, shroud: float, tools_draw: float, power_max: float, afterburner: float) -> Array:
	var out: Array = [_entry("REACTOR", Strings.t("unit.per_s_plus", [regen + shroud]), "StatPower")]
	if shroud > 0.0:
		out.append(_entry("SHROUD", Strings.t("unit.per_s_minus", [shroud]), "StatWarning"))
	if tools_draw > 0.0:
		var net: float = regen - tools_draw
		out.append(_entry("TOOLS ON", Strings.t("unit.per_s_minus", [tools_draw]), "StatPower"))
		out.append(_entry("NET", ("+" if net >= 0.0 else "-") + Strings.t("unit.per_s", [abs(net)]), "StatPower" if net >= 0.0 else "StatWarning"))
		if net < 0.0:
			out.append(_entry("FULL TO EMPTY", Strings.t("unit.s", [int(power_max / -net)]), "StatWarning"))
	if afterburner > 0.0:
		out.append(_entry("AFTERBURNER", Strings.t("unit.per_s_minus", [afterburner]), "StatWarning"))
	return out


# Lays `items` out in `container` (a GridContainer: new_grid), its old ones gone.
# When `rows` > 0, `columns` is computed so `items` fit in `rows` rows.
static func fill(container: Control, items: Array, rows: int = 0) -> void:
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	if rows > 0 and container is GridContainer:
		container.columns = int(max(1, ceil(float(items.size()) / float(rows))))
	for item in items:
		var cell := VBoxContainer.new()
		cell.name = item.caption.replace(" ", "_")
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_constant_override("separation", -2)
		var caption := Label.new()
		caption.name = "Caption"
		caption.theme_type_variation = "StatCaption"
		caption.text = item.caption
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var value := Label.new()
		value.name = "Value"
		value.theme_type_variation = item.look
		value.text = item.value
		value.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(caption)
		cell.add_child(value)
		container.add_child(cell)
	if container.has_method("reset_layout"):
		container.reset_layout()


# A grid for `fill`, `columns` wide, spaced as the docking view's.
static func new_grid(columns: int, name: String = "Stats") -> GridContainer:
	var grid := GridContainer.new()
	grid.name = name
	grid.columns = columns
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_constant_override("hseparation", 36)
	grid.add_constant_override("vseparation", 6)
	return grid


# A width-aware wrapping container for `fill`.
static func new_flow(h_sep: int = 16, v_sep: int = 6, name: String = "Stats") -> Container:
	var flow: Container = StatFlow.new()
	flow.name = name
	flow.h_separation = h_sep
	flow.v_separation = v_sep
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return flow


# The entries as a line of text: "HULL 85   POWER 117   ..." (the ship window, the tests).
static func text(items: Array) -> String:
	var parts: Array = []
	for item in items:
		parts.append("%s %s" % [item.caption, item.value])
	return PoolStringArray(parts).join("   ")


# `caption` in English: its Strings key is "stat." and it in lower case ("TOP SPEED": stat.top_speed).
static func _entry(caption: String, value: String, look: String) -> Dictionary:
	return {"caption": Strings.t("stat." + caption.to_lower().replace(" ", "_")), "value": value, "look": look}


static func power_flow(ship_body) -> Array:
	var flow: Dictionary = power_numbers(ship_body)
	var reactor: String = Strings.t("power.reactor", [flow.regen + flow.shroud])
	if flow.shroud > 0.0:
		reactor += "  " + Strings.t("power.shroud", [flow.shroud])
	var lines: Array = [reactor]
	if flow.tools_draw > 0.0:
		var net: float = flow.regen - flow.tools_draw
		lines.append(Strings.t("power.tools_on", [flow.tools_draw, "+" if net >= 0.0 else "-", abs(net),
			"" if net >= 0.0 else "  " + Strings.t("power.full_to_empty", [int(flow.power_max / -net)])]))
	if flow.afterburner > 0.0:
		lines.append(Strings.t("power.afterburner", [flow.afterburner]))
	return lines


static func power_numbers(ship_body) -> Dictionary:
	var stats: Dictionary = ship_body.get("fit_stats") if ship_body.get("fit_stats") != null else {}
	var tools_draw := 0.0
	var tools = ship_body.get_node_or_null("ToolController")
	if is_instance_valid(tools):
		for index in range(tools.get_tool_count()):
			var tool_template = tools.get_tool(index)
			if tool_template != null and tool_template.tool_type != "harpoon" and tool_template.cycle_time > 0.0:
				tools_draw += tool_template.power_per_cycle / tool_template.cycle_time
	return {"regen": float(ship_body.power_regen),
		"shroud": Constants.LAW_SHROUD_POWER_PER_KG * float(stats.get("shroud_mass", 0.0)) + Constants.LAW_LANCE_ACCEL_POWER_PER_KG * float(stats.get("lance_accel_mass", 0.0)),
		"tools_draw": tools_draw, "power_max": float(ship_body.power_max),
		"afterburner": float(stats.get("afterburner_thrust", 0.0)) / 1000.0 * Constants.LAW_AFTERBURNER_POWER_PER_KN}


static func describe_stats(ship_body) -> String:
	return text(entries(ship_body.fit_stats, ship_body.mass)) + "\n" + Strings.t("power.flow") + "   " + PoolStringArray(power_flow(ship_body)).join("   ")


static func part_detail(part_id: String) -> String:
	var part = TemplateDatabase.get_template(part_id)
	if part is UtilityToolTemplate:
		var size: String = Strings.t("size." + str(part.mount_size))
		var mass_t: float = part.mass / 1000.0
		var dps: float = part.damage / max(part.cycle_time, 0.001)
		match part.tool_type:
			"laser":
				return Strings.t("part.tool_laser", [size, dps, part.optimal_range, part.get_max_range(), part.power_per_cycle / max(part.cycle_time, 0.001), mass_t])
			"cannon":
				return Strings.t("part.tool_cannon", [size, dps, part.optimal_range, part.get_max_range(), part.ammo, mass_t])
			"missile":
				return Strings.t("part.tool_missile", [size, part.damage, part.ammo, part.get_max_range(), mass_t])
			"harpoon":
				return Strings.t("part.tool_harpoon", [size, part.get_max_range(), mass_t])
			"scanner":
				return Strings.t("part.tool_scanner", [size, Constants.SCANNER_SENSOR_MULT, part.power_per_cycle / max(part.cycle_time, 0.001), mass_t])
			"fuel_processor":
				return Strings.t("part.tool_fuel_processor", [size, Constants.FUEL_PROC_ORE_PER_CYCLE, Constants.FUEL_PROC_FUEL_PER_CYCLE, part.power_per_cycle, mass_t])
			_:
				return Strings.t("part.tool_detail", [size, part.optimal_range, mass_t]) + "  " + Strings.t("part.no_use_yet")
	if part is ModuleTemplate:
		var effects: Array = []
		if not part.lance.empty():
			effects.append(Strings.t("part.stat.lance", [int(part.lance.get("count", 0)), int(round(float(part.lance.get("damage", 0.0))))]))
		for stat in part.stat_modifiers:
			if stat == "lance_accel_mass":
				continue
			if stat == "shroud_mass":
				effects.append(Strings.t("part.stat.shroud", [
					int(round(100.0 * ShipFit.shroud_share(part.stat_modifiers[stat], Constants.LAW_SHIP_REF_MASS))), Constants.LAW_SHROUD_POWER_PER_KG * part.stat_modifiers[stat]]))
				continue
			var label: Array = STAT_LABELS.get(stat, ["", 1.0])
			effects.append(Strings.t(label[0], [part.stat_modifiers[stat] * label[1]]) if label[0] != "" else "%+d %s" % [part.stat_modifiers[stat], stat])
		return Strings.t("part.module_detail", [Strings.t("size." + str(ShipFit.module_mount_size(part))), PoolStringArray(effects).join(", "), part.mass / 1000.0])
	return ""
