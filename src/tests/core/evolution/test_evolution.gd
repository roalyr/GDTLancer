# Tests for Evolution: lives, fitness, the niche archive, and saving it all.

extends GutTest

const PartCatalog = preload("res://src/core/systems/part_catalog.gd")

const Genome = preload("res://src/core/evolution/genome.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")

var _bodies: Array = []


class FakeBody extends Node:
	var evo_uid := ""
	var cargo := {}
	var hull_max := 50.0
	var hull := 50.0
	var bounty_paid := 0.0

	func clear_cargo() -> void:
		cargo = {}

	func remove_cargo(commodity_id: String, units: int) -> int:
		cargo[commodity_id] = int(cargo.get(commodity_id, 0)) - units
		if cargo[commodity_id] <= 0:
			cargo.erase(commodity_id)
		return units

	func repair_hull() -> float:
		var restored: float = hull_max - hull
		hull = hull_max
		return restored


var _saved_commodities: Dictionary = {}
var _saved_assets = null
var _saved_log_lives: bool = false
var _saved_log_dir: String = ""


func before_each():
	_saved_assets = GlobalRefs.asset_system
	_saved_log_lives = Evolution.log_lives
	_saved_log_dir = Evolution.log_dir
	_empty_run()
	_saved_commodities = TemplateDatabase.assets_commodities
	var tech := CommodityTemplate.new()
	tech.template_id = "commodity_tech"
	tech.base_value = 60
	TemplateDatabase.assets_commodities = {"commodity_tech": tech}


# A new run without its seed designs (Constants EVO_SEEDS): the mechanics from an empty pool.
func _empty_run() -> void:
	Evolution.new_run()
	Evolution.genomes = {}
	for faction in Evolution.pools:
		Evolution.pools[faction] = {"cells": {}, "lives": 0}


func test_a_new_run_plants_the_seed_designs_each_in_its_niche():
	Evolution.new_run()
	for faction in Constants.EVO_FACTIONS:
		assert_gt(Evolution.pools[faction].cells.size(), 0, faction)
	var prospectors := 0
	for niche in Evolution.pools.verdant.cells:
		if niche.find(":mine|") >= 0:
			prospectors += 1
	assert_eq(prospectors, 10, "Ten industrial miner seeds: basalt, basalt-stealth, quartz, quartz-scout, cobalt, cobalt-lancer, crag, crag-lancer, crag-bastion, dune")
	var ShipDesignScript = load("res://schema/ship_design.gd")
	assert_eq(ShipDesignScript.part_of(Constants.SCANNER_TEMPLATE_ID).get("kind", ""), "scanner", "ShipDesign recognizes special tools")
	var found_scanner := false
	for gid in Evolution.pools.verdant.cells.values():
		for t in Evolution.genomes[gid].genome.get("tools", []):
			if not t.empty() and str(t.get("kind", "")) == "scanner":
				found_scanner = true
	assert_true(found_scanner, "Verdant quartz-scout seed equips Active Scanner")
	assert_eq(Evolution.plant_seeds(), 0, "Planted once")
	var life: Dictionary = Evolution.begin_life("xenohive", "frontier")
	assert_true(TemplateDatabase.get_template(life.ship_template_id) is ShipTemplate)
	assert_true(TemplateDatabase.get_template(life.ship_template_id).salvage_yield.has("commodity_biotech"), "Alien carcasses hold biotech")


func test_subcapitals_seed_and_evolve_without_entering_regular_spawns():
	Evolution.new_run()
	assert_true(Evolution.pools.verdant.cells.keys().has("s+3.5|dune:mine|long") or _has_subcapital_niche("verdant", "dune"), "Verdant seeds dune")
	assert_true(_has_subcapital_niche("violet", "epoch"), "Violet seeds epoch")
	assert_true(_has_subcapital_niche("freeport", "orca"), "Freeport seeds orca")
	assert_true(_has_subcapital_niche("freeport", "epoch"), "Freeport seeds epoch")
	assert_true(_has_subcapital_niche("freeport", "dune"), "Freeport seeds dune")
	for f in ["raiders", "scavengers", "syndicate", "xenohive"]:
		assert_false(_has_subcapital_niche(f, ""), f + " should have no subcapital niches")
	for _i in range(20):
		var regular: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
		var reg_size: float = float(Evolution.genomes[regular.genome_id].genome.ship.size)
		assert_ne(ShipLaws.weight_class(reg_size), Constants.SUBCAPITAL_WEIGHT_CLASS, "Regular haven spawn never picks subcapital")
	Evolution.frozen = false
	var sub_life: Dictionary = Evolution.begin_subcapital_life("verdant", "arena_verdant_haven", "dune")
	assert_true(sub_life.how in ["refly", "mutant"], "Subcapital evolves in non-frozen evolution")
	assert_eq(int(sub_life.get("level", 0)), -1, "Subcapital crew is unranked")
	assert_almost_eq(float(sub_life.get("skill", 0.0)), Constants.SUBCAPITAL_SKILL, 0.0001, "Subcapital uses SUBCAPITAL_SKILL")
	var sub_size: float = float(Evolution.genomes[sub_life.genome_id].genome.ship.size)
	assert_eq(ShipLaws.weight_class(sub_size), Constants.SUBCAPITAL_WEIGHT_CLASS, "Subcapital spawns subcapital hull")


func _has_subcapital_niche(faction: String, model: String) -> bool:
	for niche in Evolution.pools.get(faction, {}).get("cells", {}):
		if niche.begins_with("s+3.5|") and (model == "" or niche.find("|" + model + ":") >= 0):
			return true
	return false


func test_a_new_era_starts_every_record_over():
	Evolution.new_run()
	var genome_id: String = Evolution.pools.verdant.cells.values()[0]
	Evolution.genomes[genome_id].lives = 7
	Evolution.genomes[genome_id].fitness_sum = 3.0
	Evolution.new_era()
	assert_eq(int(Evolution.genomes[genome_id].lives), 0)
	assert_eq(float(Evolution.genomes[genome_id].fitness_sum), 0.0)


func after_each():
	Evolution.frozen = false
	Evolution.log_lives = _saved_log_lives
	Evolution.log_dir = _saved_log_dir
	Evolution.new_run()
	GameState.reset_state()
	GlobalRefs.asset_system = _saved_assets
	TemplateDatabase.assets_commodities = _saved_commodities
	TemplateDatabase.evolved = {}
	_remove_tree("user://test_presets/")
	_remove_tree("user://test_evolution_logs/")
	for body in _bodies:
		body.free()
	_bodies = []


func _body(uid: String) -> FakeBody:
	var body := FakeBody.new()
	body.evo_uid = uid
	_bodies.append(body)
	return body


func test_first_life_is_an_immigrant_with_a_buildable_ship():
	var life: Dictionary = Evolution.begin_life("verdant", "arena_verdant_post")
	assert_eq(life.how, "immigrant")
	assert_true(TemplateDatabase.get_template(life.ship_template_id) is ShipTemplate)
	assert_true(Evolution.live.has(life.uid))
	assert_gt(float(life.cost), 0.0)


func test_each_family_gets_its_share_of_lives_whatever_its_fitness():
	seed(42)
	Evolution.new_run()
	var cells: Dictionary = Evolution.pools.verdant.cells
	var families := {}
	for niche in cells:
		var entry: Dictionary = Evolution.genomes[cells[niche]]
		entry.lives = 50
		entry.fitness_sum = 50.0 * (2.0 if Genome.family(niche) != "mine" else -2.0)  # Miners far behind
		families[Genome.family(niche)] = 0
	assert_true(families.has("mine") and families.size() > 1)
	for i in range(400):
		var pick: Dictionary = Evolution._pick_genome("verdant")
		var entry: Dictionary = Evolution.genomes[pick.genome_id]
		var source: Dictionary = Evolution.genomes[entry.parent] if pick.how == "mutant" else entry
		families[Genome.family(Genome.niche(source.genome))] += 1
	var share: float = float(families.mine) / 400.0
	assert_almost_eq(share, 1.0 / families.size(), 0.08, "Miners fly their family's share though far less fit")
	assert_eq(Genome.family("s+0.0|missile-cannon-raider|-"), "raider")
	assert_eq(Genome.family("s+0.0|cannon-fighter|mid"), "fighter")
	assert_eq(Genome.family("s+0.0|scavenger|-"), "scavenger")
	assert_eq(Genome.family("s+0.0|driller|-"), "driller", "A role a new rule adds is its own family")


func test_fitness_is_return_on_cost_less_a_lost_ship():
	var record := {"earned": 300, "bounty": 200.0, "spent": 0.0, "cost": 1000.0}
	assert_almost_eq(Evolution.fitness_of(record, false, 0.0), 0.5, 0.0001)
	assert_almost_eq(Evolution.fitness_of(record, true, 0.0), -0.5, 0.0001)
	var upkeep: float = Constants.EVO_UPKEEP_PER_HOUR
	assert_almost_eq(Evolution.fitness_of(record, false, 3600.0), 0.5 - upkeep, 0.0001, "Upkeep: a share of the cost per hour")
	record.destroyed = 1500.0
	assert_almost_eq(Evolution.fitness_of(record, true, 0.0), -0.5, 0.0001, "Enemy value destroyed counts only in combat niches")
	record.combat = true
	assert_almost_eq(Evolution.fitness_of(record, true, 0.0), -0.5 + 1.5 * Constants.EVO_COMBAT_EXCHANGE_WEIGHT, 0.0001, "A fighter that took 1.5 ships' worth for its own: ahead")
	assert_true(Genome.is_combat_role("s+0.0|missile-raider|-"))
	assert_false(Genome.is_combat_role("s+0.0|scavenger|-"))
	assert_false(Genome.is_combat_role("s+0.0|prospector|mid"))


func test_run_and_chase_events_are_counted_per_life():
	var life: Dictionary = Evolution.begin_life("verdant", "arena_verdant_post")
	Evolution.note(life.uid, "fled")
	Evolution.note(life.uid, "fled")
	Evolution.note(life.uid, "let_go")
	Evolution.note("nobody", "fled")
	assert_eq_deep(Evolution.live[life.uid].events, {"fled": 2, "let_go": 1})


func test_a_kill_pays_a_bounty_and_ends_the_victims_life_in_the_archive():
	var hunter: Dictionary = Evolution.begin_life("verdant", "arena_verdant_post")
	var prey: Dictionary = Evolution.begin_life("violet", "arena_violet_post")
	Evolution._on_agent_damaged(_body(prey.uid), 10.0, _body(hunter.uid))
	var wreck := _body(prey.uid)
	wreck.bounty_paid = 123.0  # What Bounty.on_kill paid the killer
	Evolution._on_agent_disabled(wreck)
	assert_false(Evolution.live.has(prey.uid))
	assert_eq(int(Evolution.live[hunter.uid].kills), 1)
	assert_almost_eq(float(Evolution.live[hunter.uid].bounty), 123.0, 0.01)
	assert_eq(int(Evolution.totals.deaths), 1)
	assert_eq(Evolution.pools.violet.cells.size(), 1, "Its genome takes an empty niche")


func test_docking_sells_the_hold_and_charges_repairs():
	var life: Dictionary = Evolution.begin_life("verdant", "arena_verdant_post")
	var body := _body(life.uid)
	body.cargo = {"commodity_tech": 2}
	body.hull = 25.0
	GameState.station_markups = {"s": 0.25}  # Cargo price: (1 + 0.25) * PRICE_CARGO_SELL_SHARE of value
	assert_false(Evolution.on_docked(body, "s"), "A young ship does not retire")
	assert_eq(int(Evolution.live[life.uid].earned), 2 * int(round(60 * 1.25 * Constants.PRICE_CARGO_SELL_SHARE)), "At the station's cargo price")
	assert_almost_eq(float(Evolution.live[life.uid].spent), Constants.EVO_REPAIR_COST_SHARE * float(life.hull_value) * 0.5, 0.01)
	assert_true(body.cargo.empty())


func test_old_ships_retire_at_the_dock():
	var life: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
	Evolution.game_time += Evolution.lifetime_of(life.uid) + 1.0  # Its hull's lifetime (heavier: longer)
	assert_true(Evolution.on_docked(_body(life.uid)))
	assert_eq(int(Evolution.totals.retired), 1)


func test_a_fitter_genome_takes_its_niche():
	var genome_id: String = Evolution._add_genome(Evolution.Genome.random_genome(), "verdant", "")
	Evolution._place_in_archive(genome_id)
	var rival_id: String = Evolution._add_genome(Evolution.genomes[genome_id].genome.duplicate(true), "verdant", genome_id)
	Evolution.genomes[rival_id].lives = 3
	Evolution.genomes[rival_id].fitness_sum = 3.0
	assert_true(Evolution._place_in_archive(rival_id).begins_with("TAKES"))
	var niche: String = Evolution.Genome.niche(Evolution.genomes[rival_id].genome)
	assert_eq(Evolution.pools.verdant.cells[niche], rival_id)


func test_saved_lives_fly_again_after_loading():
	var life: Dictionary = Evolution.begin_life("violet", "arena_violet_post")
	Evolution.live[life.uid].kills = 2
	var data: Dictionary = Evolution.serialize()
	Evolution.new_run()
	assert_true(Evolution.deserialize(data))
	var again: Dictionary = Evolution.begin_life("violet", "arena_violet_post")
	assert_eq(again.uid, life.uid, "The same ship, not a new one")
	assert_eq(int(again.kills), 2)


func test_suspended_lives_resume_by_zone_and_faction():
	var life: Dictionary = Evolution.begin_life("verdant", "arena_verdant_post")
	Evolution.suspend_all()
	assert_true(Evolution.live.empty())
	var other: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
	assert_ne(other.uid, life.uid, "Another zone's slot gets a new life")
	assert_eq(Evolution.begin_life("verdant", "arena_verdant_post").uid, life.uid)


func test_presets_export_the_fittest_of_each_archetype_whatever_the_faction():
	var Exporter = load("res://src/core/evolution/preset_exporter.gd")
	var genome: Dictionary = Evolution.Genome.random_genome()
	genome.tools = [{"kind": "harpoon", "type": 1, "genes": {}}, {"kind": "harpoon", "type": 1, "genes": {}},
		{"kind": "missile", "type": 2, "genes": PartCatalog.genes("missile", 2)}]
	var genome_id: String = Evolution._add_genome(genome, "violet", "")
	Evolution.genomes[genome_id].lives = 3
	Evolution.genomes[genome_id].fitness_sum = 1.5
	Evolution._place_in_archive(genome_id)
	var untried: String = Evolution._add_genome(Evolution.Genome.random_genome(), "verdant", "")
	Evolution._place_in_archive(untried)
	var folder := "user://test_presets/"
	var lines: Array = Exporter.export_all(Evolution.serialize(), 5, 3, folder)
	var design: String = Exporter.design_id(genome_id, Evolution.Genome.niche(genome))
	assert_false(design.begins_with(genome_id.substr(0, 1).to_lower()), "Named by archetype, not by the faction it evolved in")
	assert_true(design.ends_with("_" + genome_id.substr(1)), "and the genome's number")
	var agent = load(folder + "agent_preset_%s.tres" % design)
	assert_true(agent is AgentTemplate, str(lines))
	if agent is AgentTemplate:
		assert_eq(agent.faction, "", "No faction: an archetype")
		var ship = load(folder + "%s.tres" % agent.ship_template_id)
		assert_true(ship is ShipTemplate)
		assert_eq(ship.ship_model_name.to_lower().find("violet"), -1, "Its name says nothing of a faction")
		assert_eq(ship.equipped_tools.count(Constants.HARPOON_TEMPLATE_ID), 1, "One harpoon: the spare is junk")
		for part_id in ship.equipped_tools + ship.equipped_modules:
			assert_true(PartCatalog.has(part_id), "%s: the catalogue's part" % part_id)
			assert_false(Directory.new().file_exists(folder + "%s.tres" % part_id), "named, not written with the design")
			if part_id.begins_with("preset_missile"):
				assert_true(PartCatalog.get_part(part_id) is UtilityToolTemplate, "A missile rack is a tool, not a module")
	assert_false(Directory.new().file_exists(folder + "agent_preset_%s.tres" % Exporter.design_id(untried, Evolution.Genome.niche(Evolution.genomes[untried].genome))), "Too few lives to trust")
	_remove_tree(folder)


func _remove_tree(path: String) -> void:
	var dir := Directory.new()
	if dir.open(path) != OK:
		return
	dir.list_dir_begin(true, true)
	var name: String = dir.get_next()
	while name != "":
		if dir.current_is_dir():
			_remove_tree(path.plus_file(name))
		else:
			dir.remove(name)
		name = dir.get_next()
	Directory.new().remove(path)


func test_groups_rank_by_renown_and_the_first_leads():
	var first: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
	var second: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
	Evolution.begin_life("violet", "arena_violet_haven")
	assert_eq(Evolution.rank_of(first.uid), 1, "No renown yet: the older first")
	Evolution.live[second.uid].kills = 1
	assert_eq(Evolution.rank_of(second.uid), 1, "A kill puts it first")
	assert_eq(Evolution.group_of("verdant", "arena_verdant_haven").size(), 2, "Only its faction in its zone")
	var body := _body(second.uid)
	body.set("is_docked", false)
	Evolution.attach_body(second.uid, body)
	assert_eq(Evolution.leader_of("verdant", "arena_verdant_haven"), body, "and makes it the leader")
	assert_null(Evolution.leader_of("violet", "arena_violet_haven"), "No one to lead, no leader")


func test_renown_puts_off_retiring():
	var life: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
	Evolution.live[life.uid].kills = 2
	var genome: Dictionary = Evolution.genomes[life.genome_id].genome
	var weight: float = Constants.NPC_LIFETIME_BY_WEIGHT[Evolution.ShipLaws.weight_class(float(genome.ship["size"]))]  # Heavier hulls live longer
	var longer: float = weight * min(2.0, Constants.NPC_LIFETIME_MAX_FACTOR)
	assert_almost_eq(Evolution.lifetime_of(life.uid), Constants.NPC_MAX_LIFETIME * longer, 0.01, "Two kills: twice as long (if on)")
	Evolution.game_time += Constants.NPC_MAX_LIFETIME * longer - 1.0
	assert_false(Evolution.on_docked(_body(life.uid)), "Not old yet")
	Evolution.live[life.uid].kills = 100
	assert_almost_eq(Evolution.lifetime_of(life.uid), weight * Constants.NPC_MAX_LIFETIME * Constants.NPC_LIFETIME_MAX_FACTOR, 0.01, "At most this long")


func test_presets_come_in_four_weights_per_role():
	var Exporter = load("res://src/core/evolution/preset_exporter.gd")
	assert_eq(Exporter.archetype("s-1.5|missile-raider|-"), "missile-raider light")
	assert_eq(Exporter.archetype("s+0.5|missile-raider|-"), "missile-raider medium")
	assert_eq(Exporter.archetype("s+1.5|missile-raider|-"), "missile-raider heavy")
	assert_eq(Exporter.archetype("s+2.5|missile-raider|-"), "missile-raider superheavy")


func test_proving_reflies_the_leading_unproven_of_each_archetype():
	var ids: Array = []
	var niches: Array = ["s+1.0|raider|long", "s+1.0|raider|mid", "s+1.5|raider|short", "s+1.5|raider|-", "s+1.5|drifter|-"]
	for i in range(niches.size()):
		var faction: String = "violet" if i == 1 else "verdant"
		var genome_id: String = Evolution._add_genome(Evolution.Genome.random_genome(), faction, "")
		Evolution.genomes[genome_id].lives = 10 if i == 0 else 3
		Evolution.genomes[genome_id].fitness_sum = 5.0 - i
		Evolution.pools[faction].cells[niches[i]] = genome_id
		ids.append(genome_id)
	var unproven: Array = Evolution._unproven("verdant")
	assert_eq(unproven, [ids[2]], "The top three raider heavies but the proven one and the other faction's; not the fourth, nor a drifter")
	assert_eq(Evolution._unproven("violet"), [ids[1]])



func test_a_frozen_world_flies_its_factions_archetypes_on_their_hulls():
	Evolution.new_run()
	Evolution.frozen = true
	var cells_before: String = to_json(Evolution.pools.verdant.cells)
	var record: Dictionary = Evolution.begin_life("verdant", "arena_verdant_haven")
	Evolution.frozen = false
	assert_eq(record.how, "archetype")
	assert_true(record.genome_id.begins_with("verdant-"), "Its own faction's (violet shares the initial)")
	var name: String = record.genome_id.split("-")[1]
	assert_true(FactionRoster.flies(TemplateDatabase.factions.verdant, name), "One it flies")
	var ship = TemplateDatabase.get_template(record.ship_template_id)
	var preset_ship = load(Constants.ARCHETYPE_SHIPS_DIR.plus_file("preset_ship_archetype_%s.tres" % name))
	assert_eq(ship.ship_scene.resource_path, preset_ship.ship_scene.resource_path, "On its archetype hull")
	var agent = load(Constants.ARCHETYPE_AGENTS_DIR.plus_file("agent_archetype_%s.tres" % name))
	assert_eq_deep(record.behavior, agent.genome.behavior)
	Evolution._end_life(record.uid, true, "")
	assert_eq(to_json(Evolution.pools.verdant.cells), cells_before, "Nothing archived")


func test_a_free_port_ships_life_ends_on_record_though_evolution_has_no_pool_for_it():
	Evolution.new_run()
	Evolution.frozen = true
	var record: Dictionary = Evolution.begin_life("freeport", "station_elace_home")
	Evolution.frozen = false
	var saved: Dictionary = Evolution.pools.duplicate(true)
	Evolution.pools.erase("freeport")
	assert_false(Evolution.pools.has("freeport"), "Not an evolved faction")
	var saved_log: Array = [Evolution.log_lives, Evolution.log_dir]
	Evolution.log_lives = true
	Evolution.log_dir = "user://test_evolution_logs/"
	var path: String = Evolution.log_dir + "run_%s.jsonl" % Evolution.run_id
	Directory.new().remove(path)
	Evolution._end_life(record.uid, true, "")
	Evolution.log_lives = saved_log[0]
	Evolution.log_dir = saved_log[1]
	Evolution.pools = saved
	var file := File.new()
	assert_eq(file.open(path, File.READ), OK, "Its life written to the log (the end of _end_life)")
	var text: String = file.get_as_text() if file.is_open() else ""
	file.close()
	Directory.new().remove(path)
	assert_string_contains(text, record.uid)


func test_every_flown_archetype_has_its_genome():
	for faction in TemplateDatabase.factions:
		for name in FactionRoster.mix(TemplateDatabase.factions[faction]):
			assert_ne(Evolution.archetype_genome(faction, name), "", "%s: %s" % [faction, name])


func test_play_flies_the_preset_file_and_evolution_only_placeholders():
	Evolution.frozen = true  # Play
	Evolution.new_run()
	var genome_id: String = Evolution.archetype_genome("verdant", "hornet")
	var built: Dictionary = Genome.build(Evolution.genomes[genome_id].genome, genome_id, "verdant")
	var preset = load(Constants.ARCHETYPE_SHIPS_DIR.plus_file("preset_ship_archetype_hornet.tres"))
	assert_eq(built.ship_template_id, "preset_ship_archetype_hornet", "Play: the preset ship itself")
	assert_eq_deep(built.fit, {"tools": preset.equipped_tools, "modules": preset.equipped_modules})
	var xeno_id: String = Evolution.archetype_genome("xenohive", "hornet")
	var xeno = TemplateDatabase.get_template(Genome.build(Evolution.genomes[xeno_id].genome, xeno_id, "xenohive").ship_template_id)
	assert_eq(xeno.ship_scene.resource_path, TemplateDatabase.factions.xenohive.ship_scene, "The xenohive's preset on its grown hull")
	assert_eq(xeno.hull_integrity, preset.hull_integrity, "and the preset's numbers")
	Evolution.frozen = false  # Evolution
	Evolution.new_run()
	for faction in ["verdant", "xenohive"]:
		var genome: Dictionary = Genome.random_genome()
		var ship = TemplateDatabase.get_template(Genome.build(genome, "T%s" % faction, faction).ship_template_id)
		assert_string_starts_with(ship.ship_scene.resource_path, Constants.PLACEHOLDER_HULLS_DIR, "Evolution: %s on a placeholder" % faction)


func test_a_play_save_holds_no_evolution_and_reloads_archetypes_from_their_presets():
	Evolution.frozen = true
	Evolution.new_run()
	assert_true(Evolution.pools.verdant.cells.empty(), "Play plants no seeds")
	var life: Dictionary = Evolution.begin_life("verdant", "verdant_haven")
	var data: Dictionary = Evolution.serialize()
	assert_false(data.has("genomes") or data.has("pools"), "No evolution tree in a play save")
	data.lives.append({"uid": "VE-99999", "faction": "verdant", "zone": "verdant_haven", "genome_id": "X123"})  # Not an archetype
	Evolution.deserialize(data)
	assert_eq(Evolution.resume.size(), 1, "Only the archetype's life flies again")
	assert_eq(Evolution.resume[0].genome_id, life.genome_id)
	assert_true(Evolution.genomes[life.genome_id].get("archetype", false), "read again from its preset")
	Evolution.frozen = false


class Assets extends Node:
	func get_ship_template(template_id: String) -> Resource:
		return TemplateDatabase.get_template(template_id)


func test_an_archetype_ship_spawns_in_its_factions_paint():
	Evolution.new_run()
	var saved_assets = GlobalRefs.asset_system
	GlobalRefs.asset_system = autofree(Assets.new())
	var genome_id: String = Evolution.archetype_genome("violet", "boar")
	var built: Dictionary = Genome.build(Evolution.genomes[genome_id].genome, genome_id, "violet")
	var root: Node = load(Constants.NPC_AGENT_SCENE_PATH).instance()
	add_child_autofree(root)
	var body = root.get_node(Constants.AGENT_BODY_NODE_NAME)
	body.initialize(load(Constants.NPC_BASE_TEMPLATE_PATH), {"agent_type": "npc", "template_id": "npc", "faction": "violet", "ship_template_id": built.ship_template_id, "fit": built.fit})
	var paint = load(TemplateDatabase.factions.violet.hull_material)
	var painted := 0
	var stack: Array = [body.get_node("Model")]
	while not stack.empty():
		var node: Node = stack.pop_back()
		stack += node.get_children()
		if node is MeshInstance and node.name.begins_with("Paint"):
			assert_eq(node.material_override, paint, node.name)
			painted += 1
	assert_gt(painted, 0, "Its hull wears violet")
	GlobalRefs.asset_system = saved_assets


func test_frozen_mode_tracks_renown_and_bounty_without_evolving():
	Evolution.frozen = true
	Evolution.new_run()
	var pools_before: String = to_json(Evolution.pools)
	var hunter: Dictionary = Evolution.begin_life("verdant", "verdant_haven")
	var prey: Dictionary = Evolution.begin_life("violet", "violet_haven")
	var hunter_body := _body(hunter.uid)
	var prey_body := _body(prey.uid)
	Evolution._on_agent_damaged(prey_body, 15.0, hunter_body)
	assert_almost_eq(float(Evolution.live[hunter.uid].damage_dealt), 15.0, 0.001, "Play mode tracks damage_dealt for renown")
	assert_false(Evolution.live[prey.uid].has("credit"), "Play mode skips damage credit table")
	Evolution.on_position(hunter_body)
	assert_false(Evolution.live[hunter.uid].get("events", {}).has("trespassed"), "Play mode skips territory tracking")
	var wreck := _body(prey.uid)
	wreck.bounty_paid = 200.0
	Evolution._on_agent_disabled(wreck)
	assert_false(Evolution.live.has(prey.uid))
	assert_eq(int(Evolution.live[hunter.uid].kills), 1, "Play mode tracks kills")
	assert_almost_eq(float(Evolution.live[hunter.uid].bounty), 200.0, 0.01, "Play mode tracks bounties")
	assert_eq(int(Evolution.totals.deaths), 1, "Play mode counts deaths")
	assert_eq(int(Evolution.genomes[prey.genome_id].lives), 0, "Play mode skips genome scoring/archiving")
	assert_eq(to_json(Evolution.pools), pools_before)
	Evolution.frozen = false


func test_benchmark_mode_spawns_archetypes_and_scores_fitness():
	Evolution.frozen = false
	Evolution.benchmark = true
	Evolution.new_run()
	var life: Dictionary = Evolution.begin_life("verdant", "verdant_haven")
	assert_false(life.empty(), "Benchmark spawns a faction archetype")
	assert_false(Evolution.frozen, "Benchmark keeps frozen off so scoring runs")
	var gid: String = str(life.genome_id)
	assert_true(Evolution.genomes.has(gid), "Archetype genome registered")
	Evolution._end_life(life.uid, false, "")
	assert_eq(int(Evolution.genomes[gid].lives), 1, "Benchmark records completed life and fitness")
	Evolution.benchmark = false


func test_plant_seeds_uses_faction_rosters_with_overrides():
	Evolution.frozen = false
	Evolution.new_run()
	for faction in Constants.EVO_FACTIONS:
		assert_gt(Evolution.pools[faction].cells.size(), 0, "%s seeded from FactionRoster" % faction)
	var found_raider_harpoon := false
	for niche in Evolution.pools.raiders.cells:
		var gid: String = Evolution.pools.raiders.cells[niche]
		var g: Dictionary = Evolution.genomes[gid].genome
		assert_ne(str(g.get("model", "")), "", "Seed has explicit model")
		assert_eq(str(g.get("job", "")), "hunt", "Raiders seed carries hunt job")
		for t in g.get("tools", []):
			if not t.empty() and t.kind == "harpoon":
				found_raider_harpoon = true
	assert_true(found_raider_harpoon, "Raiders seed applies add_parts harpoon override")


func test_layered_mutations_isolate_hull_loadout_and_behavior():
	Evolution.frozen = false
	Evolution.new_run()
	var gid: String = Evolution.pools.verdant.cells.values()[0]
	var base: Dictionary = Evolution.genomes[gid].genome
	var beh_mut: Dictionary = Genome.mutate(base, true, "behavior")
	assert_eq(beh_mut.get("mutated_layer", ""), "behavior")
	assert_eq_deep(beh_mut.ship, base.ship)
	assert_eq_deep(beh_mut.tools, base.tools)
	assert_eq_deep(beh_mut.modules, base.modules)
	var hull_mut: Dictionary = Genome.mutate(base, true, "hull")
	assert_eq(hull_mut.get("mutated_layer", ""), "hull")
	assert_eq_deep(hull_mut.behavior, base.behavior)
	assert_eq(str(hull_mut.get("model", "")), str(base.get("model", "")))
	var load_mut: Dictionary = Genome.mutate(base, true, "loadout")
	assert_eq(load_mut.get("mutated_layer", ""), "loadout")
	assert_eq_deep(load_mut.ship, base.ship)
	assert_eq_deep(load_mut.behavior, base.behavior)


func test_record_combat_follows_explicit_job():
	Evolution.frozen = false
	Evolution.new_run()
	var hunt_gid: String = Evolution.pools.raiders.cells.values()[0]
	var hunt_rec: Dictionary = Evolution._spawn_life_record("raiders", "arena_raider_den", {"genome_id": hunt_gid, "how": "refly", "job_override": "hunt"})
	assert_true(hunt_rec.combat, "hunt job is combat")
	var trade_gid := ""
	for gid in Evolution.pools.freeport.cells.values():
		if str(Evolution.genomes[gid].genome.get("job", "")) == "trade":
			trade_gid = gid
			break
	assert_ne(trade_gid, "", "Freeport seeds a trade genome")
	var trade_rec: Dictionary = Evolution._spawn_life_record("freeport", "station_arena_home", {"genome_id": trade_gid, "how": "refly", "job_override": "trade"})
	assert_false(trade_rec.combat, "trade job is not combat")


func test_raider_harpoon_overrides_fit_within_hull_tool_slots():
	Evolution.frozen = false
	Evolution.new_run()
	var seen_models := {}
	for niche in Evolution.pools.raiders.cells:
		var gid: String = Evolution.pools.raiders.cells[niche]
		var g: Dictionary = Evolution.genomes[gid].genome
		var model: String = str(g.get("model", ""))
		seen_models[model] = true
		var ship = load(Constants.ARCHETYPE_SHIPS_DIR.plus_file("preset_ship_archetype_%s.tres" % model))
		var max_tools: int = int(ship.tool_slots_small + ship.tool_slots_medium + ship.tool_slots_large)
		assert_true(g.tools.size() <= max_tools, "%s tools fit within %d slots" % [model, max_tools])
		var has_harpoon := false
		for t in g.tools:
			if not t.empty() and t.kind == "harpoon":
				has_harpoon = true
		if not (str(g.get("variant", "")) in ["spear", "salvo"]):
			assert_true(has_harpoon, "%s raider seed has harpoon within its slots" % model)
	assert_true(seen_models.has("hornet") and seen_models.has("boar") and seen_models.has("tiger") and seen_models.has("condor"))
	var rec := {
		"ship_template_id": "preset_ship_archetype_hornet",
		"fit": {"tools": ["preset_laser_light", "preset_cannon_light", "preset_cannon_light"], "modules": ["preset_power_cell_light"]},
		"add_parts": ["preset_harpoon"],
		"remove_parts": ["preset_cannon_light"],
	}
	Evolution._apply_fit_overrides(rec)
	assert_eq(rec.fit.tools.size(), 3, "Hornet fit stays within 3 tool slots")
	assert_true(Constants.HARPOON_TEMPLATE_ID in rec.fit.tools, "Harpoon placed in Hornet fit")


func test_evolution_apply_fit_overrides_adds_and_removes_parts():
	var record := {
		"fit": {"tools": ["preset_laser_light"], "modules": ["preset_power_cell_light"]},
		"add_parts": ["preset_harpoon"],
		"remove_parts": ["preset_power_cell_light"],
	}
	Evolution._apply_fit_overrides(record)
	assert_eq(record.fit.tools, ["preset_laser_light", "preset_harpoon"])
	assert_eq(record.fit.modules, [])
