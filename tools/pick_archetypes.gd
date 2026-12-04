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


func _initialize():
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--from="):
			from_dir = arg.split("=")[1]
		elif arg.begins_with("--era="):
			era = arg.split("=")[1]
		elif arg == "--add":
			add = true
	call_deferred("_run")


func _run() -> void:
	var Genome = load("res://src/core/evolution/genome.gd")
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
	var picked := 0
	var name: String = dir.get_next()
	while name != "":
		if name.begins_with("agent_preset_") and name.ends_with(".tres"):
			var agent = ResourceLoader.load(from_dir.plus_file(name), "", true)
			var archetype: String = str(agent.get("archetype")) if agent.get("archetype") != null and str(agent.get("archetype")) != "" else str(agent.genome.get("model", ""))
			if archetype == "":
				archetype = "%s_%s" % [agent.family, agent.weight_class]
			if archetype in existing or add:
				var design: String = str(agent.template_id).trim_prefix("agent_preset_")
				var sheet_path: String = Validator.ship_design_path(archetype)
				var sheet = ResourceLoader.load(sheet_path, "", true) if ResourceLoader.exists(sheet_path) else load("res://schema/ship_design.gd").new()
				sheet.template_id = "design_" + archetype
				sheet.base_genome = agent.genome.duplicate(true)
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
				print("ARCHETYPES %s <- %s (%d lives, %+.2f)%s" % [archetype, design, agent.lives, agent.fitness,
					", keeping its tweaks" if sheet.tweaked() else ""])
				picked += 1
		name = dir.get_next()
	print("ARCHETYPES %d picked from %s: now refit_archetypes, then classify_presets" % [picked, from_dir])
	quit(0)
