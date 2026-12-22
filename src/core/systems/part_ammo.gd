# PartAmmo: single source of truth for finite ammo/charges carried by tools and modules.
# Handles metadata lookup, pro-rated valuation, parallel container ammo lists (Option A:
# {part_id: [rounds left per unit]} kept alongside {part_id: count}), and UI formatting.

extends Reference

const MIN_DRY_VALUE_SHARE = 0.2  # Empty hardware retains at least 20% of base_value
const AMMO_TOOL_TYPES = ["missile", "cannon"]


# Returns {"kind", "capacity", "unit_value", "unit_mass", "label_key"} for ammo-bearing parts, or {}.
static func spec(part_id: String) -> Dictionary:
	var part = TemplateDatabase.get_template(part_id)
	if part is UtilityToolTemplate:
		if str(part.tool_type) in AMMO_TOOL_TYPES and int(part.ammo) > 0:
			return {
				"kind": "tool_ammo",
				"capacity": int(part.ammo),
				"unit_value": float(part.round_value),
				"unit_mass": float(part.round_mass),
				"label_key": "ship.rounds",
			}
		return {}
	if part is ModuleTemplate:
		if not part.lance.empty() and int(part.lance.get("count", 0)) > 0:
			return {
				"kind": "lance",
				"capacity": int(part.lance.get("count", 0)),
				"unit_value": float(part.lance.get("nail_value", 0)),
				"unit_mass": float(part.lance.get("nail_mass", 0.0)),
				"label_key": "ship.lances",
			}
		var mods: Dictionary = part.stat_modifiers
		if int(mods.get("decoy_charges", 0)) > 0:
			return {
				"kind": "decoy",
				"capacity": int(mods.get("decoy_charges", 0)),
				"unit_value": float(Constants.LAW_DECOY_VALUE),
				"unit_mass": float(Constants.LAW_DECOY_CHARGE_MASS),
				"label_key": "ship.decoys",
			}
		if int(mods.get("repair_kits", 0)) > 0:
			return {
				"kind": "repair_kit",
				"capacity": int(mods.get("repair_kits", 0)),
				"unit_value": float(Constants.LAW_REPAIRER_KIT_VALUE),
				"unit_mass": float(Constants.LAW_REPAIRER_KIT_MASS),
				"label_key": "ship.repair_kits",
			}
		if int(mods.get("pd_ammo", 0)) > 0:
			return {
				"kind": "pd_ammo",
				"capacity": int(mods.get("pd_ammo", 0)),
				"unit_value": float(Constants.LAW_PD_ROUND_VALUE),
				"unit_mass": float(Constants.LAW_PD_ROUND_MASS),
				"label_key": "ship.pd_ammo",
			}
	return {}


static func has_ammo(part_id: String) -> bool:
	return not spec(part_id).empty()


static func capacity(part_id: String) -> int:
	return int(spec(part_id).get("capacity", 0))


# Base value of `part_id` adjusted for remaining `ammo` (-1 means full).
static func effective_value(part_id: String, ammo: int = -1) -> float:
	var part = TemplateDatabase.get_template(part_id)
	var base_val: float = float(part.base_value) if part != null and "base_value" in part else 0.0
	if ammo < 0 or base_val <= 0.0:
		return base_val
	var s: Dictionary = spec(part_id)
	if s.empty():
		return base_val
	var cap: int = int(s.capacity)
	if cap <= 0:
		return base_val
	var clamped: int = int(clamp(ammo, 0, cap))
	var dry_val: float = max(base_val * MIN_DRY_VALUE_SHARE, base_val - float(cap) * float(s.unit_value))
	return dry_val + (base_val - dry_val) * (float(clamped) / float(cap))


# --- Parallel container ammo lists: {part_id: [int, ...]} ---

static func sync_list(ammo_map: Dictionary, part_id: String, count: int) -> Array:
	var s: Dictionary = spec(part_id)
	if count <= 0 or s.empty():
		ammo_map.erase(part_id)
		return []
	var cap: int = int(s.capacity)
	var raw = ammo_map.get(part_id, [])
	var out: Array = []
	if raw is Array:
		for i in range(min(raw.size(), count)):
			out.append(int(clamp(int(raw[i]), 0, cap)))
	while out.size() < count:
		out.append(cap)
	ammo_map[part_id] = out
	return out


static func push(ammo_map: Dictionary, part_id: String, ammo: int = -1) -> void:
	var s: Dictionary = spec(part_id)
	if s.empty():
		return
	var cap: int = int(s.capacity)
	var val: int = cap if ammo < 0 else int(clamp(ammo, 0, cap))
	var list: Array = []
	var raw = ammo_map.get(part_id, [])
	if raw is Array:
		list = raw.duplicate()
	list.append(val)
	ammo_map[part_id] = list


static func pop_fullest(ammo_map: Dictionary, part_id: String, count_before: int) -> int:
	if not has_ammo(part_id) or count_before <= 0:
		return -1
	var list: Array = sync_list(ammo_map, part_id, count_before)
	if list.empty():
		return -1
	var best_idx: int = 0
	var best_val: int = int(list[0])
	for i in range(1, list.size()):
		if int(list[i]) > best_val:
			best_val = int(list[i])
			best_idx = i
	list.remove(best_idx)
	if list.empty():
		ammo_map.erase(part_id)
	else:
		ammo_map[part_id] = list
	return best_val


static func pop_emptiest(ammo_map: Dictionary, part_id: String, count_before: int) -> int:
	if not has_ammo(part_id) or count_before <= 0:
		return -1
	var list: Array = sync_list(ammo_map, part_id, count_before)
	if list.empty():
		return -1
	var min_idx: int = 0
	var min_val: int = int(list[0])
	for i in range(1, list.size()):
		if int(list[i]) < min_val:
			min_val = int(list[i])
			min_idx = i
	list.remove(min_idx)
	if list.empty():
		ammo_map.erase(part_id)
	else:
		ammo_map[part_id] = list
	return min_val


static func peek_emptiest(ammo_map: Dictionary, part_id: String, count: int) -> int:
	var s: Dictionary = spec(part_id)
	if s.empty() or count <= 0:
		return -1
	var cap: int = int(s.capacity)
	var raw = ammo_map.get(part_id, [])
	if not (raw is Array) or raw.empty():
		return cap
	var min_val: int = cap
	var seen: int = int(min(raw.size(), count))
	for i in range(seen):
		min_val = int(min(min_val, int(clamp(int(raw[i]), 0, cap))))
	return min_val


static func sanitize_map(raw) -> Dictionary:
	var out: Dictionary = {}
	if not (raw is Dictionary):
		return out
	for key in raw:
		var vals = raw[key]
		if vals is Array and not vals.empty():
			var clean: Array = []
			for v in vals:
				clean.append(int(v))
			out[str(key)] = clean
	return out


static func inventory_value(stock: Dictionary, ammo_map: Dictionary = {}) -> int:
	var total: float = 0.0
	for item_id in stock:
		var id: String = str(item_id)
		var units: int = int(stock[item_id])
		if units <= 0:
			continue
		var s: Dictionary = spec(id)
		if not s.empty():
			var cap: int = int(s.capacity)
			var raw = ammo_map.get(id, [])
			var list: Array = []
			if raw is Array:
				for i in range(min(raw.size(), units)):
					list.append(int(clamp(int(raw[i]), 0, cap)))
			while list.size() < units:
				list.append(cap)
			for a in list:
				total += effective_value(id, int(a))
		else:
			total += float(units) * effective_value(id, -1)
	return int(round(total))


# --- UI formatting ---

static func format_charge(part_id: String, current: int, cap: int = -1) -> String:
	var s: Dictionary = spec(part_id)
	if s.empty():
		return ""
	var max_cap: int = cap if cap > 0 else int(s.capacity)
	return Strings.t(str(s.label_key), [int(current), max_cap])


static func format_stack(part_id: String, count: int, ammo_map: Dictionary) -> String:
	var s: Dictionary = spec(part_id)
	if s.empty() or count <= 0:
		return ""
	var cap: int = int(s.capacity)
	var raw = ammo_map.get(part_id, [])
	var total: int = 0
	var seen: int = 0
	if raw is Array:
		seen = int(min(raw.size(), count))
		for i in range(seen):
			total += int(clamp(int(raw[i]), 0, cap))
	total += (count - seen) * cap
	return format_charge(part_id, total, count * cap)
