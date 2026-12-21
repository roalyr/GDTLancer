# ShipFit: what is fitted in a ship's slots, and the stats that follow from it.
# A fit is {"tools": [id or "" per tool slot], "modules": [id or "" per module slot]}.
# Tool slots are listed small, then medium, then large; a tool fits a slot of its size or larger.
# Stats are the hull's own plus every module's stat_modifiers; every part adds its mass.

extends Reference

const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const PartCatalog = preload("res://src/core/systems/part_catalog.gd")
const SIZES = ["small", "medium", "large"]
const STATS = ["hull", "power_capacity", "power_regen", "cargo_capacity", "linear_thrust", "angular_thrust", "signature", "sensor_strength"]


static func tool_slot_sizes(ship) -> Array:
	var sizes: Array = []
	for i in range(ship.tool_slots_small):
		sizes.append("small")
	for i in range(ship.tool_slots_medium):
		sizes.append("medium")
	for i in range(ship.tool_slots_large):
		sizes.append("large")
	return sizes


static func tool_fits_slot(tool_template, slot_size: String) -> bool:
	return SIZES.find(tool_template.mount_size) <= SIZES.find(slot_size)


# A module's size: its weight's (PartCatalog: light small, medium medium, heavy large); a hand-made one
# (no weight) is small.
static func module_mount_size(module) -> String:
	return SIZES[int(clamp(int(module.variant_type) - 1, 0, SIZES.size() - 1))]


static func module_slot_size(ship) -> String:
	var size = ship.get("module_slot_size")
	return str(size) if size != null and str(size) in SIZES else "large"


static func module_fits_slot(module, slot_size: String) -> bool:
	return SIZES.find(module_mount_size(module)) <= SIZES.find(slot_size)


# The hull's default fit: equipped tools into the first slots that take them, then its modules.
static func default_fit(ship) -> Dictionary:
	var fit: Dictionary = empty_fit(ship)
	for tool_id in ship.equipped_tools:
		var slot: int = free_tool_slot(ship, fit, tool_id)
		if slot >= 0:
			fit.tools[slot] = tool_id
	for i in range(min(ship.equipped_modules.size(), fit.modules.size())):
		fit.modules[i] = ship.equipped_modules[i]
	return fit


# A random fit for an NPC, from the part catalogue: a laser in its first tool slot (so it can
# fight), any working tool in the others (lasers, missiles, cannons, harpoon), and a random module or
# none in each module slot.
static func random_fit(ship) -> Dictionary:
	var fit: Dictionary = empty_fit(ship)
	var sizes: Array = tool_slot_sizes(ship)
	var lasers: Array = []
	var usable: Array = []
	var tools := {}
	for tool_id in PartCatalog.tool_ids():
		var tool_template = TemplateDatabase.get_template(tool_id)  # The catalogue, as indexed
		tools[tool_id] = tool_template
		if not tool_template is UtilityToolTemplate:
			continue
		if tool_template.tool_type == "laser":
			lasers.append(tool_id)
		if tool_template.tool_type in ["laser", "missile", "cannon", "harpoon"]:
			usable.append(tool_id)
	for i in range(sizes.size()):
		var choices: Array = []
		for tool_id in (lasers if i == 0 else usable):
			if tool_fits_slot(tools[tool_id], sizes[i]):
				choices.append(tool_id)
		if not choices.empty():
			fit.tools[i] = choices[randi() % choices.size()]
	var modules: Array = []
	for module_id in PartCatalog.module_ids():
		var module = TemplateDatabase.get_template(module_id)
		if module is ModuleTemplate and module_fits_slot(module, module_slot_size(ship)):
			modules.append(module_id)
	for i in range(fit.modules.size()):
		var pick: int = randi() % (modules.size() + 1)  # One chance in (modules + 1) of an empty slot
		if pick < modules.size():
			fit.modules[i] = modules[pick]
	return fit


static func empty_fit(ship) -> Dictionary:
	var tools: Array = []
	tools.resize(tool_slot_sizes(ship).size())
	var modules: Array = []
	modules.resize(ship.module_slots)
	for i in range(tools.size()):
		tools[i] = ""
	for i in range(modules.size()):
		modules[i] = ""
	return {"tools": tools, "modules": modules}


# A stored fit made to match this hull's slots (extra parts dropped, missing slots empty).
static func normalized(ship, fit: Dictionary) -> Dictionary:
	var result: Dictionary = empty_fit(ship)
	var sizes: Array = tool_slot_sizes(ship)
	var tools: Array = fit.get("tools", [])
	for i in range(min(tools.size(), result.tools.size())):
		var tool_template = TemplateDatabase.get_template(str(tools[i]))
		if tool_template is UtilityToolTemplate and tool_fits_slot(tool_template, sizes[i]):
			result.tools[i] = str(tools[i])
	var modules: Array = fit.get("modules", [])
	for i in range(min(modules.size(), result.modules.size())):
		var module = TemplateDatabase.get_template(str(modules[i]))
		if module is ModuleTemplate and module_fits_slot(module, module_slot_size(ship)):
			result.modules[i] = str(modules[i])
	return result


# A kinetic lance module (a launcher; a ship may carry several side by side).
static func is_lance(module) -> bool:
	return module is ModuleTemplate and not module.lance.empty()


static func has_lance(fit: Dictionary) -> bool:
	for module_id in fit.get("modules", []):
		if str(module_id) != "" and is_lance(TemplateDatabase.get_template(str(module_id))):
			return true
	return false


# Smallest empty tool slot that takes this tool, or -1.
static func free_tool_slot(ship, fit: Dictionary, tool_id: String) -> int:
	var tool_template = TemplateDatabase.get_template(tool_id)
	if not tool_template is UtilityToolTemplate:
		return -1
	var sizes: Array = tool_slot_sizes(ship)
	var best := -1
	for i in range(sizes.size()):
		if fit.tools[i] == "" and tool_fits_slot(tool_template, sizes[i]):
			if best < 0 or SIZES.find(sizes[i]) < SIZES.find(sizes[best]):
				best = i
	return best


static func free_module_slot(fit: Dictionary) -> int:
	return fit.modules.find("")


static func fitted_tool_ids(fit: Dictionary) -> Array:
	var ids: Array = []
	for tool_id in fit.get("tools", []):
		if tool_id != "":
			ids.append(tool_id)
	return ids


static func compute_stats(ship, fit: Dictionary) -> Dictionary:
	var stats := {
		"hull": float(ship.hull_integrity),
		"power_capacity": float(ship.power_capacity),
		"power_regen": float(ship.power_regen),
		"cargo_capacity": float(ship.cargo_capacity),
		"linear_thrust": float(ship.linear_thrust),
		"angular_thrust": float(ship.angular_thrust),
		"signature": float(ship.signature),
		"sensor_strength": float(ship.sensor_strength),
		"mass": float(ship.mass),
		"decoy_charges": 0.0,
		"afterburner_thrust": 0.0,
		"shroud_mass": 0.0,
		"fire_control": 0.0,
		"repair_rate": 0.0,
		"repair_kits": 0.0,
		"winch_bonus": 0.0,
		"lance_accel": 0.0,
		"lance_accel_mass": 0.0,
		"engine_quiet": 0.0,
		"pd_damage": 0.0,
		"pd_ammo": 0.0,
	}
	for tool_id in fit.get("tools", []):
		var tool_template = TemplateDatabase.get_template(str(tool_id))
		if tool_template is UtilityToolTemplate:
			stats.mass += tool_template.mass
	var stacked := {}
	for module_id in fit.get("modules", []):
		var module = TemplateDatabase.get_template(str(module_id))
		if module is ModuleTemplate:
			stats.mass += module.mass
			for stat in module.stat_modifiers:
				if not stats.has(stat):
					continue
				var value: float = float(module.stat_modifiers[stat])
				if value > 0.0 and stat in Constants.MODULE_STACK_PENALTY_STATS:
					if not stacked.has(stat):
						stacked[stat] = []
					stacked[stat].append(value)
				else:
					stats[stat] += value
	for stat in stacked:
		if stat == "shroud_mass":
			continue
		var vals: Array = stacked[stat]
		stats[stat] += float(vals[0]) if vals.size() == 1 else stacked_sum(vals)
	stats["engine_quiet"] = min(Constants.LAW_THRUSTER_QUIET_MAX, float(stats.get("engine_quiet", 0.0)))
	var shroud_vals: Array = stacked.get("shroud_mass", [])
	var raw_shroud_mass: float = 0.0
	for value in shroud_vals:
		raw_shroud_mass += float(value)
	stats["shroud_mass"] = raw_shroud_mass
	var effective_shroud: float = float(shroud_vals[0]) if shroud_vals.size() == 1 else (stacked_sum(shroud_vals) if shroud_vals.size() > 1 else 0.0)
	var shroud_reduction: float = shroud_share(effective_shroud, float(ship.mass))
	stats["shroud_reduction"] = shroud_reduction
	stats.signature *= reactor_signature_factor(float(ship.mass), float(ship.power_regen), stats.power_regen)
	stats.signature *= (1.0 - shroud_reduction)
	var passive_draw: float = Constants.LAW_SHROUD_POWER_PER_KG * raw_shroud_mass + Constants.LAW_LANCE_ACCEL_POWER_PER_KG * float(stats.get("lance_accel_mass", 0.0))
	stats.power_regen = max(0.0, stats.power_regen - passive_draw)  # Shrouds & lance accelerators run off the reactor
	return stats


# Diminishing returns for stacked utility modules: strongest first, each next scaled by `decay`^i.
static func stacked_sum(values: Array, decay: float = Constants.MODULE_STACK_DECAY) -> float:
	if values.empty():
		return 0.0
	var sorted: Array = values.duplicate()
	sorted.sort()
	sorted.invert()
	var total := 0.0
	var weight := 1.0
	for value in sorted:
		total += float(value) * weight
		weight *= decay
	return total


# Share of signature a ship's thermal shrouds cut (Constants LAW_SHROUD_*).
static func shroud_share(shroud_mass: float, ship_mass: float) -> float:
	if shroud_mass <= 0.0 or ship_mass <= 0.0:
		return 0.0
	return min(Constants.LAW_SHROUD_MAX, Constants.LAW_SHROUD_SHARE * sqrt(shroud_mass / (ship_mass * Constants.LAW_SHROUD_REF_SHARE)))


# A reactor runs hot: SIG_REACTOR_SHARE of a hull's signature scales with its power output (power
# cells included) against a reference ship's share of reactor for that mass. A lancer's small reactor
# makes it hard to see; a laser boat's big one, easy. 1 for ships without a reactor law (hand-made).
static func reactor_signature_factor(ship_mass: float, hull_regen: float, total_regen: float) -> float:
	var reference: float = ShipLaws.apply_law(Constants.LAW_REGEN, ship_mass * Constants.LAW_SHIP_SHARES.reactor)
	if reference <= 0.0 or hull_regen <= 0.0:
		return 1.0
	return max(Constants.SIG_REACTOR_MIN_FACTOR, 1.0 - Constants.SIG_REACTOR_SHARE + Constants.SIG_REACTOR_SHARE * total_regen / reference)
