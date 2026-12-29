# Compiles the archetypes (database/compiled/archetypes/) from their ship designs
# (tools/data/ship_designs/, ShipDesign): each pilot's genome is its design's base with its tweaks,
# every part the catalogue's (ShipDesign.built_genome), and its ship the stats, slot sizes, model
# (ship_scene) and fit that follow (a bay without its weapon left off, as export does), named as its
# design. Its origin, lives and fitness are the base's.
# An archetype without a ship design keeps its own genome (the content rules flag it). Run after editing
# a ship design, or after a law or catalogue change (Overview f):
#     godot --no-window -s tools/refit_archetypes.gd
extends SceneTree

var Genome = null  # Loaded once the autoloads are in (the laws read Constants)
var ShipLaws = null
var Validator = null
var PresetExporter = null
var PresetClassifier = null


func _initialize():
	call_deferred("_run")


func _run() -> void:
	Genome = load("res://src/core/evolution/genome.gd")
	ShipLaws = load("res://src/core/systems/ship_laws.gd")
	Validator = load("res://src/core/validation/content_validator.gd")
	PresetExporter = load("res://src/core/evolution/preset_exporter.gd")
	PresetClassifier = load("res://src/core/evolution/preset_classifier.gd")
	var ShipDesignScript = load("res://schema/ship_design.gd")
	var AgentTemplateScript = load("res://schema/agent_template.gd")
	var ShipTemplateScript = load("res://schema/asset_ship_template.gd")
	var constants: Node = root.get_node("Constants")
	var names := {}
	for path in Validator._files_in(constants.SHIP_DESIGNS_DIR, ".tres"):
		var design = ResourceLoader.load(path, "", true)
		if design is ShipDesignScript:
			names[design.archetype()] = true
	for name in Validator.archetype_names():
		names[name] = true
	var sorted_names: Array = names.keys()
	sorted_names.sort()
	for name in sorted_names:
		var agent_path: String = Validator._archetype_agent_path(name)
		var agent = ResourceLoader.load(agent_path, "", true) if ResourceLoader.exists(agent_path) else AgentTemplateScript.new()
		if agent.template_id == "":
			agent.template_id = "agent_archetype_" + name
		if agent.ship_template_id == "":
			agent.ship_template_id = "preset_ship_archetype_" + name
		var ship_path: String = constants.ARCHETYPE_SHIPS_DIR.plus_file(agent.ship_template_id + ".tres")
		var ship = ResourceLoader.load(ship_path, "", true) if ResourceLoader.exists(ship_path) else ShipTemplateScript.new()
		if ship.template_id == "":
			ship.template_id = agent.ship_template_id
		var genome: Dictionary
		var from := "its own genome (no ship design)"
		if ResourceLoader.exists(Validator.ship_design_path(name)):
			var design = ResourceLoader.load(Validator.ship_design_path(name), "", true)
			genome = design.built_genome()
			agent.origin = design.base_origin + (", tuned by hand" if design.tweaked() else "")
			agent.lives = design.base_lives
			agent.fitness = design.base_fitness
			agent.hull_line = design.hull_line
			agent.hull_class = design.hull_class
			agent.default_role = design.default_role
			agent.archetype = name
			ship.model_name = design.display_name
			ship.hull_line = design.hull_line
			ship.hull_class = design.hull_class
			ship.default_role = design.default_role
			if design.ship_scene != null:
				ship.ship_scene = design.ship_scene
			from = "%s (%s)" % [design.display_name, design.base_origin]
		else:
			genome = agent.genome.duplicate(true)
			Genome.retire_parts(genome)
		agent.genome = genome
		agent.behavior = genome.get("behavior", {}).duplicate()
		var stats: Dictionary = ShipLaws.ship_stats(genome.ship)
		for field in stats:
			ship.set(field, stats[field])
		ship.law_genes = genome.ship.duplicate(true)
		ship.weight_class = PresetClassifier.ship_weight(ship)
		agent.weight_class = ship.weight_class
		var tools: Array = []
		var harpoon := false
		for part in genome.tools:
			var template_id: String = Genome.part_template_id(part)
			if template_id == constants.HARPOON_TEMPLATE_ID:
				if harpoon:
					continue
				harpoon = true
			if template_id != "":
				tools.append(template_id)
		var modules: Array = []
		for part in genome.modules:
			if not part.empty() and not PresetExporter.is_junk(part, genome):  # A bay without its weapon is left off, as export does
				modules.append(Genome.part_template_id(part))
		ship.ship_model_name = Validator.archetype_ship_name(name)  # Its character's name, in the store and on the HUD
		ship.equipped_tools = tools
		ship.equipped_modules = modules
		var classification: Dictionary = PresetClassifier.classify(ship, agent.behavior, agent.role)
		classification["archetype"] = name
		PresetExporter.apply_classification(agent, classification)
		ResourceSaver.save(agent_path, agent)
		ResourceSaver.save(ship_path, ship)
		print("REFIT %s from %s: %s | %s (%s slots)" % [name, from, PoolStringArray(tools).join(", "), PoolStringArray(modules).join(", "), stats.module_slot_size])
	quit()
