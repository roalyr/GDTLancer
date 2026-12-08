# FactionRoster: what a faction's havens fly in play, from two tables on its FactionTemplate:
# - pilot_shares: pilot level ("rookie", "regular", "veteran", "ace") -> share; empty means
#   Constants PILOT_LEVEL_SHARES;
# - archetype_shares: archetype ("trader_medium") -> share; empty means it flies nothing.
# A spawn rolls its pilot first, then one of the faction's archetypes its level may fly: each by its
# share times weight_odds (mostly the heaviest class the level may fly, PILOT_OWN_CLASS_SHARE of the
# time, otherwise a lighter one). A haven's prefer_role narrows the roll to that family prefer_share
# of the time (to all its archetypes alike if the faction lists none). If none of them fits the level,
# the lightest heavier ones do, the pilot raised to fly them. mix() is the share of each archetype
# that comes out. An archetype's share is its family's old share for the same mix as when factions
# listed families (each family's weights came out of weight_odds alone).
# Uses Constants only (no other autoload): the dev tool's bridge and the content rules read it too.

extends Reference



static func level_key(level: int) -> String:
	return Constants.PILOT_LEVELS[level].to_lower()


# Level index -> share, from the faction's pilot_shares (Constants PILOT_LEVEL_SHARES if empty).
static func pilot_shares(spec: Dictionary) -> Array:
	var given: Dictionary = spec.get("pilot_shares", {})
	var out: Array = []
	for level in range(Constants.PILOT_LEVELS.size()):
		out.append(max(float(given.get(level_key(level), 0.0)), 0.0) if not given.empty() else float(Constants.PILOT_LEVEL_SHARES[level]))
	return out


# Per-entry roster: [{"archetype", "share", "job", "behavior", "add_parts", "remove_parts"}] for positive shares of existing archetypes.
# When `spec.roster` is non-empty, it supersedes `spec.archetype_shares`.
static func entries(spec: Dictionary) -> Array:
	var out: Array = []
	var given_roster = spec.get("roster", [])
	if given_roster is Array and not given_roster.empty():
		for item in given_roster:
			if not (item is Dictionary):
				continue
			var name: String = str(item.get("archetype", ""))
			var share: float = float(item.get("share", 0.0))
			if share > 0.0 and archetype_exists(name):
				var behavior_val = item.get("behavior", {})
				var add_val = item.get("add_parts", [])
				var remove_val = item.get("remove_parts", [])
				out.append({
					"archetype": name,
					"share": share,
					"variant": str(item.get("variant", "")),
					"job": str(item.get("job", "")),
					"behavior": behavior_val.duplicate(true) if behavior_val is Dictionary else {},
					"add_parts": add_val.duplicate() if add_val is Array else [],
					"remove_parts": remove_val.duplicate() if remove_val is Array else [],
				})
		return out
	var given: Dictionary = spec.get("archetype_shares", {})
	var names: Array = given.keys()
	names.sort()
	for name in names:
		var share: float = float(given[name])
		if share > 0.0 and archetype_exists(str(name)):
			out.append({"archetype": str(name), "share": share, "job": "", "behavior": {}, "add_parts": [], "remove_parts": []})
	return out


# Archetype -> share, summed over entries(spec).
static func archetype_shares(spec: Dictionary) -> Dictionary:
	var out := {}
	for entry in entries(spec):
		var name: String = entry.archetype
		out[name] = float(out.get(name, 0.0)) + float(entry.share)
	return out


static func archetype_exists(name: String) -> bool:
	return ResourceLoader.exists(Constants.ARCHETYPE_AGENTS_DIR.plus_file("agent_archetype_%s.tres" % name))


# An archetype's family and weight class: "trader_medium" -> ["trader", "medium"].
# Legacy helper kept for fallback when compiled metadata is absent.
static func split(name: String) -> Array:
	var parts: PoolStringArray = name.rsplit("_", true, 1)
	return [parts[0], parts[1] if parts.size() > 1 else ""]


static func _hull_line_for(role_or_family: String) -> String:
	match role_or_family:
		"combat", "fighter", "raider", "patrol", "escort", "hunt":
			return "combat"
		"industrial", "prospector", "scavenger", "mine", "scavenge":
			return "industrial"
		"logistics", "trader", "trade":
			return "logistics"
		"xeno":
			return "xeno"
	return ""


const _META_CACHE := {}
const _ALL_ARCHETYPES_CACHE := []


static func _meta(name: String) -> Dictionary:
	if _META_CACHE.has(name):
		return _META_CACHE[name]
	var path: String = Constants.ARCHETYPE_AGENTS_DIR.plus_file("agent_archetype_%s.tres" % name)
	var agent = ResourceLoader.load(path) if ResourceLoader.exists(path) else null
	var hull_line := str(agent.get("hull_line")) if agent != null and agent.get("hull_line") != null else ""
	var weight_class := str(agent.get("weight_class")) if agent != null and agent.get("weight_class") != null else ""
	var default_role := str(agent.get("default_role")) if agent != null and agent.get("default_role") != null else ""
	var fam := str(agent.get("family")) if agent != null and agent.get("family") != null else ""
	var parts := split(name)
	if fam == "":
		fam = parts[0]
	if hull_line == "":
		hull_line = _hull_line_for(fam)
	if weight_class == "":
		weight_class = parts[1]
	var entry := {
		"hull_line": hull_line,
		"weight_class": weight_class,
		"default_role": default_role,
		"family": fam,
	}
	_META_CACHE[name] = entry
	return entry


static func _all_archetypes() -> Array:
	if not _ALL_ARCHETYPES_CACHE.empty():
		return _ALL_ARCHETYPES_CACHE
	var dir := Directory.new()
	if dir.open(Constants.ARCHETYPE_AGENTS_DIR) != OK:
		return _ALL_ARCHETYPES_CACHE
	dir.list_dir_begin(true, true)
	var file_name: String = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.begins_with("agent_archetype_") and file_name.ends_with(".tres"):
			_ALL_ARCHETYPES_CACHE.append(file_name.trim_prefix("agent_archetype_").trim_suffix(".tres"))
		file_name = dir.get_next()
	_ALL_ARCHETYPES_CACHE.sort()
	return _ALL_ARCHETYPES_CACHE


# The archetypes of `family` (or hull line / role) that exist, light to superheavy.
static func family_archetypes(family: String) -> Array:
	var target_line: String = _hull_line_for(family)
	var by_weight: Dictionary = {}
	for name in _all_archetypes():
		var meta: Dictionary = _meta(name)
		if meta.weight_class == Constants.SUBCAPITAL_WEIGHT_CLASS:
			continue
		var matches: bool = (target_line != "" and meta.hull_line == target_line) or (target_line == "" and (meta.family == family or split(name)[0] == family))
		if matches:
			var wi: int = weight_index(meta.weight_class)
			if not by_weight.has(wi):
				by_weight[wi] = []
			by_weight[wi].append(name)
	var out: Array = []
	var weights: Array = by_weight.keys()
	weights.sort()
	for wi in weights:
		for name in by_weight[wi]:
			out.append(name)
	return out


# Weight index -> chance, for a pilot of `level`: its own class PILOT_OWN_CLASS_SHARE of the time,
# the rest spread evenly over the lighter ones (a rookie: always light).
static func weight_odds(level: int) -> Array:
	var odds: Array = []
	for index in range(Constants.PILOT_LEVELS.size()):
		odds.append(0.0)
	var own: int = int(min(level, odds.size() - 1))
	if own <= 0:
		odds[0] = 1.0
		return odds
	odds[own] = Constants.PILOT_OWN_CLASS_SHARE
	for index in range(own):
		odds[index] = (1.0 - Constants.PILOT_OWN_CLASS_SHARE) / own
	return odds


static func _pick_index(odds: Array) -> int:
	var total := 0.0
	for odd in odds:
		total += float(odd)
	var pick: float = randf() * total
	for index in range(odds.size()):
		pick -= float(odds[index])
		if pick < 0.0 and float(odds[index]) > 0.0:
			return index
	for index in range(odds.size() - 1, -1, -1):
		if float(odds[index]) > 0.0:
			return index
	return 0


# Archetype -> chance for a pilot of `level`, from `shares` (archetype -> share): each it may fly by
# its share times weight_odds; if it may fly none, the lightest heavier ones by their shares.
static func odds_for(shares: Dictionary, level: int) -> Dictionary:
	var odds: Array = weight_odds(level)
	var out := {}
	var least: int = Constants.PILOT_LEVELS.size()
	for name in shares:
		var wclass: String = _meta(str(name)).weight_class
		if wclass == Constants.SUBCAPITAL_WEIGHT_CLASS:
			continue
		var weight: int = weight_index(wclass)
		if weight < odds.size() and float(odds[weight]) > 0.0:
			out[name] = float(shares[name]) * float(odds[weight])
		elif weight > level:
			least = int(min(least, weight))
	if out.empty():
		for name in shares:
			var wclass: String = _meta(str(name)).weight_class
			if wclass != Constants.SUBCAPITAL_WEIGHT_CLASS and weight_index(wclass) == least:
				out[name] = float(shares[name])
	return out


# Sub-capital archetypes a faction may field (1-per-faction timed spawns).
static func subcapital_archetypes(spec: Dictionary) -> Array:
	if spec.has("subcapitals"):
		if not bool(spec["subcapitals"]):
			return []
	elif bool(spec.get("outlaw", false)):
		return []
	var shares: Dictionary = archetype_shares(spec)
	var lines := {}
	for name in shares:
		if float(shares[name]) > 0.0:
			var line: String = _meta(str(name)).hull_line
			if line != "":
				lines[line] = true
	var allowed_raw: Array = spec.get("subcapital_families", [])
	var allowed_lines := {}
	for fam in allowed_raw:
		var line: String = _hull_line_for(str(fam))
		if line != "":
			allowed_lines[line] = true
	var out: Array = []
	for name in _all_archetypes():
		var meta: Dictionary = _meta(name)
		if meta.weight_class != Constants.SUBCAPITAL_WEIGHT_CLASS:
			continue
		if not lines.has(meta.hull_line):
			continue
		if not allowed_lines.empty() and not allowed_lines.has(meta.hull_line):
			continue
		out.append(name)
	return out


# The entries a spawn rolls from: the faction's, or its entries of `family` only (all that family's
# archetypes alike if it lists none of them).
static func _narrowed_entries(pool: Array, family: String) -> Array:
	if family == "":
		return pool
	var target_line: String = _hull_line_for(family)
	var out: Array = []
	for entry in pool:
		var meta: Dictionary = _meta(entry.archetype)
		var matches: bool = (target_line != "" and meta.hull_line == target_line) or (target_line == "" and split(entry.archetype)[0] == family)
		if matches:
			out.append(entry)
	if out.empty():
		for name in family_archetypes(family):
			out.append({"archetype": name, "share": 1.0, "job": "", "behavior": {}, "add_parts": [], "remove_parts": []})
	return out


# Weights for `pool` entries for a pilot of `level` (matching `odds_for` rules).
static func _entry_odds_for(pool: Array, level: int) -> Array:
	var odds: Array = weight_odds(level)
	var weights: Array = []
	var least: int = Constants.PILOT_LEVELS.size()
	var any := false
	for entry in pool:
		var wclass: String = _meta(entry.archetype).weight_class
		if wclass == Constants.SUBCAPITAL_WEIGHT_CLASS:
			weights.append(0.0)
			continue
		var weight: int = weight_index(wclass)
		if weight < odds.size() and float(odds[weight]) > 0.0:
			weights.append(float(entry.share) * float(odds[weight]))
			any = true
		else:
			weights.append(0.0)
			if weight > level:
				least = int(min(least, weight))
	if not any and least < Constants.PILOT_LEVELS.size():
		for i in range(pool.size()):
			var wclass: String = _meta(pool[i].archetype).weight_class
			if wclass != Constants.SUBCAPITAL_WEIGHT_CLASS and weight_index(wclass) == least:
				weights[i] = float(pool[i].share)
	return weights


# One spawn: {"name": archetype, "level": pilot level, "job": String, "behavior": Dictionary, "add_parts": Array, "remove_parts": Array}, or {} if the faction flies nothing.
# `prefer_role`: a family the roll is narrowed to, prefer_share of the time (if it has archetypes).
static func pick(spec: Dictionary, prefer_role: String = "", prefer_share: float = 0.0) -> Dictionary:
	var pool: Array = entries(spec)
	if pool.empty():
		return {}
	if prefer_role != "" and randf() < prefer_share and not family_archetypes(prefer_role).empty():
		pool = _narrowed_entries(pool, prefer_role)
	if bool(spec.get("unrated_pilots", false)):
		var raw_odds: Array = []
		var any_raw := false
		for entry in pool:
			var wclass: String = _meta(entry.archetype).weight_class
			var w: float = 0.0 if wclass == Constants.SUBCAPITAL_WEIGHT_CLASS else float(entry.share)
			raw_odds.append(w)
			any_raw = any_raw or w > 0.0
		if not any_raw:
			return {}
		var chosen: Dictionary = pool[_pick_index(raw_odds)]
		return {
			"name": chosen.archetype,
			"variant": str(chosen.get("variant", "")),
			"level": -1,
			"job": str(chosen.get("job", "")),
			"behavior": chosen.get("behavior", {}).duplicate(true),
			"add_parts": chosen.get("add_parts", []).duplicate(),
			"remove_parts": chosen.get("remove_parts", []).duplicate(),
		}
	var level: int = _pick_index(pilot_shares(spec))
	var entry_odds: Array = _entry_odds_for(pool, level)
	var total := 0.0
	for w in entry_odds:
		total += float(w)
	if total <= 0.0:
		return {}
	var chosen: Dictionary = pool[_pick_index(entry_odds)]
	return {
		"name": chosen.archetype,
		"variant": str(chosen.get("variant", "")),
		"level": int(max(level, weight_index(_meta(chosen.archetype).weight_class))),
		"job": str(chosen.get("job", "")),
		"behavior": chosen.get("behavior", {}).duplicate(true),
		"add_parts": chosen.get("add_parts", []).duplicate(),
		"remove_parts": chosen.get("remove_parts", []).duplicate(),
	}


# A weight class's index in PRESET_WEIGHT_CLASSES (0 if unknown): the least pilot level flying it.
static func weight_index(weight_class: String) -> int:
	for index in range(Constants.PRESET_WEIGHT_CLASSES.size()):
		if Constants.PRESET_WEIGHT_CLASSES[index][0] == weight_class:
			return index
	return 0


# Archetype name -> the share of the faction's spawns that fly it (no haven preference), the shares
# summing to 1; {} if it flies nothing.
static func mix(spec: Dictionary) -> Dictionary:
	var out := {}
	var shares: Dictionary = archetype_shares(spec)
	var levels: Array = pilot_shares(spec)
	var level_total := 0.0
	for share in levels:
		level_total += share
	if shares.empty() or level_total <= 0.0:
		return out
	for level in range(levels.size()):
		if levels[level] <= 0.0:
			continue
		var odds: Dictionary = odds_for(shares, level)
		var total := 0.0
		for name in odds:
			total += odds[name]
		for name in odds:
			out[name] = float(out.get(name, 0.0)) + levels[level] / level_total * odds[name] / total
	return out


# Whether the faction's havens fly `name` at all.
static func flies(spec: Dictionary, name: String) -> bool:
	return float(mix(spec).get(name, 0.0)) > 0.0


# The faction's archetypes of `family` ("" any) it flies, most flown first.
static func flown(spec: Dictionary, family: String = "") -> Array:
	var shares: Dictionary = mix(spec)
	var target_line: String = _hull_line_for(family) if family != "" else ""
	var names: Array = []
	for name in shares:
		if family == "":
			names.append(name)
		elif target_line != "" and _meta(str(name)).hull_line == target_line:
			names.append(name)
		elif str(name).begins_with(family + "_"):
			names.append(name)
	names.sort()
	return names
