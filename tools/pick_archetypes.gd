# Picks archetypes from a drafts folder: each archetype (one per family and weight class) that the
# folder has a design for takes it as its ship design's base (tools/data/ship_designs/design_<archetype>.tres:
# base_genome, base_origin, lives and fitness); the design's name, model, words and tweaks stay. Archetypes
# the folder has nothing for stay; no new ones are made (--add makes them too: their character, unnamed,
# and their files, on their family's placeholder hull, named "<Family> Mk I-<weight>"). Then run
# refit_archetypes (the archetypes from their characters) and classify_presets (the Overview: f, c).
#     godot --no-window -s tools/pick_archetypes.gd -- --from=res://tools/data/drafts/era67_min10/ --era=67
extends SceneTree

var from_dir := ""
var era := ""
var add := false
var dry_run := false


func _initialize():
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--from="):
			from_dir = arg.split("=")[1]
		elif arg.begins_with("--era="):
			era = arg.split("=")[1]
		elif arg == "--add":
			add = true
		elif arg == "--dry-run":
			dry_run = true
	call_deferred("_run")


func _run() -> void:
	var Genome = load("res://src/core/evolution/genome.gd")
	var ShipLaws = load("res://src/core/systems/ship_laws.gd")
	var Validator = load("res://src/core/validation/content_validator.gd")
	var archetype_ships_dir: String = root.get_node("Constants").ARCHETYPE_SHIPS_DIR
	var archetype_agents_dir: String = root.get_node("Constants").ARCHETYPE_AGENTS_DIR
	var existing: Array = Validator.archetype_names()
	var dir := Directory.new()
	if from_dir == "" or dir.open(from_dir) != OK:
		print("ARCHETYPES no drafts folder: --from=", from_dir)
		quit(1)
		return
	dir.list_dir_begin(true, true)
	var by_arch := {}  # archetype -> Array of agent resources
	var name: String = dir.get_next()
	while name != "":
		if name.begins_with("agent_preset_") and name.ends_with(".tres"):
			var agent = ResourceLoader.load(from_dir.plus_file(name), "", true)
			if agent != null:
				var archetype: String = _sanitize(str(agent.genome.get("model", "")))
				if archetype == "":
					archetype = _sanitize("%s_%s" % [agent.family, agent.weight_class])
				if archetype != "" and (archetype in existing or add):
					if not by_arch.has(archetype):
						by_arch[archetype] = []
					by_arch[archetype].append(agent)
		name = dir.get_next()
	var keys: Array = by_arch.keys()
	keys.sort()
	var picked := 0
	for archetype in keys:
		var sheet_path: String = Validator.ship_design_path(archetype)
		var sheet = ResourceLoader.load(sheet_path, "", true) if ResourceLoader.exists(sheet_path) else load("res://schema/ship_design.gd").new()
		var desired_role: String = str(sheet.get("default_role")) if sheet.get("default_role") != null else ""
		var desired_weight: String = str(sheet.get("weight_class")) if sheet.get("weight_class") != null else ""
		if desired_weight == "" and not sheet.base_genome.empty():
			desired_weight = ShipLaws.weight_class(float(sheet.base_genome.get("ship", {}).get("size", 1.0)))
		var agent = _best_candidate(by_arch[archetype], desired_role, desired_weight)
		if agent == null:
			print("ARCHETYPES %s: skipped (no %s candidate)" % [archetype, desired_weight])
			continue
		var design: String = str(agent.template_id).trim_prefix("agent_preset_")
		if not dry_run:
			sheet.template_id = "design_" + archetype
			sheet.base_genome = agent.genome.duplicate(true)
			sheet.base_genome.erase("variant")
			sheet.base_origin = "%s (era %s)" % [design, era] if era != "" else design
			sheet.base_lives = agent.lives
			sheet.base_fitness = agent.fitness
			if sheet.ship_scene == null:
				sheet.ship_scene = load("res://scenes/prefabs/ships/placeholders/%s.tscn" % Genome.placeholder_model(agent.family, agent.weight_class))
			Directory.new().make_dir_recursive(sheet_path.get_base_dir())
			ResourceSaver.save(sheet_path, sheet)
			if not archetype in existing:  # New: its files, which refit_archetypes then builds from the ship design
				var ship = ResourceLoader.load(from_dir.plus_file(agent.ship_template_id + ".tres"), "", true)
				var ship_id: String = "preset_ship_archetype_" + archetype
				ship.template_id = ship_id
				ship.ship_model_name = "%s Mk I-%s" % [str(agent.family).capitalize(), agent.weight_class]
				ship.ship_scene = sheet.ship_scene
				agent.template_id = "agent_archetype_" + archetype
				agent.ship_template_id = ship_id
				agent.faction = ""
				agent.origin = sheet.base_origin
				ResourceSaver.save(archetype_ships_dir.plus_file(ship_id + ".tres"), ship)
				ResourceSaver.save(archetype_agents_dir.plus_file(agent.template_id + ".tres"), agent)
		print("ARCHETYPES %s%s <- %s (%d lives, %+.2f)%s" % ["[DRY-RUN] " if dry_run else "", archetype, design, agent.lives, agent.fitness,
			", keeping its tweaks" if sheet.tweaked() else ""])
		picked += 1
	print("ARCHETYPES %d picked from %s: now refit_archetypes, then classify_presets" % [picked, from_dir])
	quit(0)


static func _best_candidate(candidates: Array, desired_role: String, desired_weight: String = ""):
	var weighted: Array = []
	if desired_weight != "":
		for c in candidates:
			if str(c.weight_class) == desired_weight:
				weighted.append(c)
		if weighted.empty():
			return null
	else:
		weighted = candidates
	var pool: Array = []
	if desired_role != "":
		for c in weighted:
			if str(c.genome.get("job", "")) == desired_role:
				pool.append(c)
	if pool.empty():
		pool = weighted
	var base_pool: Array = []
	for c in pool:
		if str(c.genome.get("variant", "")) == "":
			base_pool.append(c)
	if not base_pool.empty():
		pool = base_pool
	var best = pool[0]
	for c in pool:
		if float(c.fitness) > float(best.fitness):
			best = c
	return best


static func _sanitize(raw: String) -> String:
	var out := ""
	for ch in raw.to_lower():
		out += ch if ch.is_valid_identifier() or ch.is_valid_integer() else "_"
	while out.find("__") >= 0:
		out = out.replace("__", "_")
	return out.trim_prefix("_").trim_suffix("_")
