# ShipDesigns (ShipDesign, tools/data/ship_designs/) and PartDesigns (PartDesign, tools/data/part_designs/):
# each archetype is compiled from its ShipDesign (base genome, model and tweaks) into
# database/compiled/archetypes/, and each part from its PartDesign into database/compiled/parts/.

extends GutTest

const Validator = preload("res://src/core/validation/content_validator.gd")
const ShipDesignScript = preload("res://schema/ship_design.gd")
const PartDesignScript = preload("res://schema/part_design.gd")

const BASE = {"behavior": {"quiet": 0.1, "mercy": 0.5},
	"ship": {"type": 2, "size": 1.0, "shares": {"structure": 0.4, "engine": 0.2, "reactor": 0.1, "capacitor": 0.05, "hold": 0.25}},
	"tools": [{"kind": "laser", "type": 2, "genes": {}}], "modules": [{"kind": "thermal_shroud", "type": 1, "genes": {}}]}


func _design() -> Resource:
	var design = ShipDesignScript.new()
	design.template_id = "design_trader_medium"
	design.display_name = "Test"
	design.ship_scene = PackedScene.new()
	design.base_genome = BASE.duplicate(true)
	return design


func test_every_archetype_has_a_ship_design_and_is_what_it_makes():
	for name in Validator.archetype_names():
		var path: String = Validator.ship_design_path(name)
		assert_true(ResourceLoader.exists(path), "%s has a ship design" % name)
		var agent = load(Validator._archetype_agent_path(name))
		assert_true(load("res://src/core/systems/ship_laws.gd").same_value(agent.genome, load(path).built_genome()), "%s is built from it" % name)


func test_tweaks_set_genes_and_shares_over_the_base():
	var design = _design()
	assert_false(design.tweaked())
	design.genes = {"quiet": 0.8}
	design.shares = {"engine": 0.35}
	var genome: Dictionary = design.genome()
	assert_true(design.tweaked())
	assert_eq(genome.behavior.quiet, 0.8)
	assert_eq(genome.behavior.mercy, 0.5, "Genes not named stay the base's")
	assert_eq(genome.ship.shares.engine, 0.35)
	assert_eq(design.base_genome.behavior.quiet, 0.1, "The base is left as it was")
	assert_eq(design.archetype(), "trader_medium")


func test_parts_are_added_and_taken_off():
	var design = _design()
	design.add_parts = ["preset_cannon_light", "preset_afterburner_medium", "preset_harpoon"]
	design.remove_parts = ["preset_laser_medium"]
	var genome: Dictionary = design.genome()
	assert_eq(genome.tools[0].kind, "cannon", "A weapon reuses the freed tool slot")
	assert_eq(genome.tools[1].kind, "harpoon")
	assert_eq(genome.modules[1].kind, "afterburner", "Anything else a module")
	assert_eq(genome.modules[1].type, 2)
	assert_eq_deep(genome.tools[0].genes, load("res://src/core/systems/part_catalog.gd").genes("cannon", 1))
	assert_true(design.base_has("preset_thermal_shroud_light"))
	assert_false(design.base_has("preset_thermal_shroud_heavy"))
	var removed_only = _design()
	removed_only.remove_parts = ["preset_laser_medium"]
	assert_eq_deep(removed_only.genome().tools[0], {})


func test_a_broken_ship_design_is_caught():
	var dir_path := "user://test_ship_designs/"
	Directory.new().make_dir_recursive(dir_path)
	var design = _design()
	design.template_id = "design_x"
	design.display_name = ""
	design.ship_scene = null
	design.genes = {"bravery": 1.0, "quiet": 5.0}
	design.shares = {"wings": 0.2, "engine": 0.0}
	design.add_parts = ["preset_banana"]
	design.remove_parts = ["preset_cannon_heavy"]
	var path: String = dir_path.plus_file("design_x.tres")
	assert_eq(ResourceSaver.save(path, design), OK)
	var texts: String = PoolStringArray(_texts(Validator.ship_designs(dir_path))).join("\n")
	for expected in ["No name", "No hull scene", "Gene 'bravery' is not a pilot gene", "Gene 'quiet': 5 is outside",
			"Share 'wings' is not a hull share", "Share 'engine': below its least",
			"add_parts: 'preset_banana' is not a catalogue part", "remove_parts: its base has no preset_cannon_heavy"]:
		assert_string_contains(texts, expected)
	Directory.new().remove(path)
	Directory.new().remove(dir_path)


func test_part_design_compiles_weapon_module_and_harpoon():
	var laser = PartDesignScript.new()
	laser.kind = "laser"
	laser.variant_type = 2
	laser.law_genes = {"mass": 450.0, "energy": 6.5}
	var compiled_laser = laser.compile()
	assert_true(compiled_laser is UtilityToolTemplate)
	assert_eq(compiled_laser.template_id, "preset_laser_medium")

	var plating = PartDesignScript.new()
	plating.kind = "plating"
	plating.variant_type = 1
	plating.law_genes = {"mass": 400.0}
	var compiled_plating = plating.compile()
	assert_true(compiled_plating is ModuleTemplate)
	assert_eq(compiled_plating.template_id, "preset_plating_light")

	var harpoon = load(Validator.part_design_path("preset_harpoon"))
	var compiled_harpoon = harpoon.compile()
	assert_true(compiled_harpoon is UtilityToolTemplate)
	assert_eq(compiled_harpoon.template_id, "preset_harpoon")
	assert_gt(compiled_harpoon.launch_speed, 0.0)


func _texts(problems: Array) -> Array:
	var out: Array = []
	for problem in problems:
		out.append(problem.problem)
	return out
