# Evolution: the evolving NPCs' gene pools (they live from the havens of Constants EVO_SECTOR_ID, the arena: SectorLayout), their lives, and the record of every life (see Constants
# EVOLUTION). Each faction has its own pool: an archive of niches (Genome.niche), each
# holding the best genome found for it. A spawn (begin_life) picks a niche softly by fitness and
# flies its genome again or a mutant; the life's end (death or retirement) scores the genome and
# may make it its niche's best. In proving mode (Constants EVO_PROVING) it mostly re-flies the leading
# genomes of each archetype until they have enough lives to be presets (_unproven).
# Two modes (GameStateManager.mode), their data apart:
# - Play, the game (`frozen`): evolves nothing and knows no evolution tree. Its havens fly the
#   presets, the picked archetypes (database/compiled/archetypes/; which, by FactionRoster), as
#   their preset files say (Genome.build: the preset ship, its fit and model); no pools, no seeds, no life
#   log, and a save holds only the NPCs flying, by archetype (read again from the presets on load).
# - Evolution, the arena (tools/evolution_sim.gd, its own process and save; the tests too): the
#   pools evolve, every ship on its family's placeholder hull.
# Saved with the game (serialize / deserialize).
# Console: lines start with "EVO " (Constants EVO_LOG_LEVEL), a report every EVO_REPORT_INTERVAL.
# File: every finished life in full, one JSON line each, under Constants EVO_LOG_DIR.

extends Node

const Genome = preload("res://src/core/evolution/genome.gd")
const PresetExporter = preload("res://src/core/evolution/preset_exporter.gd")
const Market = preload("res://src/core/systems/market.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const Wages = preload("res://src/core/systems/wages.gd")
const ShipLaws = preload("res://src/core/systems/ship_laws.gd")
const PilotLevel = preload("res://src/core/systems/pilot_level.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const SAVE_VERSION = 1

var run_id: String = ""  # Names the log file; a new game starts a new run
var game_time: float = 0.0  # s of simulated time with the havens populated
var real_time: float = 0.0  # s of wall-clock time with the havens populated
var totals: Dictionary = {}  # "births", "deaths", "retired"
var pools: Dictionary = {}  # Faction -> {"cells": {niche: genome id}, "lives": lives ended}
var genomes: Dictionary = {}  # Genome id -> {"genome", "faction", "parent", "born", "lives", "fitness_sum", "kills", "deaths", "earned"}
var live: Dictionary = {}  # NPC uid -> life record (see begin_life)
var resume: Array = []  # Life records of NPCs saved or left behind with the sector: they fly again first
var _next_uid: int = 0
var _next_genome: int = 0
var _bodies: Dictionary = {}  # NPC uid -> its AgentBody
var _report_due: float = 0.0
var active: bool = false  # Havens populated (AgentSystem); time only counts then
var frozen: bool = Constants.EVO_WORLD_FROZEN  # Havens fly the archetypes, nothing evolves (see above)
var log_lives: bool = true  # Writes the life log (off in tests: GUT pre-run hook)
var log_dir: String = Constants.EVO_LOG_DIR  # Where it goes (a run with a save folder of its own: tools/evolution_sim.gd keeps it there)
var island: int = 0  # One of several runs side by side (tools/evolution_sim.gd --island, IslandMerge): its new genomes' ids end "i<island>", so none clash


func _ready():
	pause_mode = Node.PAUSE_MODE_STOP
	new_run()
	EventBus.connect("agent_damaged", self, "_on_agent_damaged")
	EventBus.connect("agent_disabled", self, "_on_agent_disabled")
	EventBus.connect("agent_despawning", self, "_on_agent_despawning")


func _physics_process(delta: float) -> void:
	if not active or live.empty():
		return
	game_time += delta
	if frozen:
		return
	real_time += delta / max(Engine.time_scale, 0.001)
	if game_time >= _report_due:
		_report_due = game_time + Constants.EVO_REPORT_INTERVAL
		print_report()


# --- Runs ---

func new_run() -> void:
	var now: Dictionary = OS.get_datetime()
	run_id = "%04d%02d%02d_%02d%02d%02d" % [now.year, now.month, now.day, now.hour, now.minute, now.second]
	game_time = 0.0
	real_time = 0.0
	totals = {"births": 0, "deaths": 0, "retired": 0}
	pools = {}
	for faction in Constants.EVO_FACTIONS:
		pools[faction] = {"cells": {}, "lives": 0}
	genomes = {}
	live = {}
	resume = []
	_bodies = {}
	_next_uid = 0
	_next_genome = 0
	_report_due = Constants.EVO_REPORT_INTERVAL
	if not frozen:
		plant_seeds()  # Play has no evolution tree


# Puts each starting design into its faction's pool from FactionRoster entries (falling back to
# Constants EVO_SEEDS when a faction has no roster), where its niche is still empty.
# Returns how many were planted.
func plant_seeds() -> int:
	var planted := 0
	var ShipDesignScript = load("res://schema/ship_design.gd")
	var PartCatalogScript = load("res://src/core/systems/part_catalog.gd")
	for faction in Constants.EVO_FACTIONS:
		if not pools.has(faction):
			pools[faction] = {"cells": {}, "lives": 0}
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		var roster_entries: Array = FactionRoster.entries(spec)
		if not roster_entries.empty():
			for entry in roster_entries:
				var arch: String = str(entry.get("archetype", ""))
				planted += _seed_archetype(faction, arch, str(entry.get("job", "")), entry, ShipDesignScript, PartCatalogScript)
			for sub_arch in FactionRoster.subcapital_archetypes(spec):
				planted += _seed_archetype(faction, str(sub_arch), "", {}, ShipDesignScript, PartCatalogScript)
			continue
		for spec_seed in Constants.EVO_SEEDS.get(faction, []):
			var genome: Dictionary = Genome.seed_genome(spec_seed)
			var niche: String = Genome.niche(genome)
			if not pools[faction].cells.has(niche):
				pools[faction].cells[niche] = _add_genome(genome, faction, "")
				planted += 1
	return planted


func _seed_archetype(faction: String, arch: String, job_override: String, entry: Dictionary, ShipDesignScript, PartCatalogScript) -> int:
	var path: String = Constants.ARCHETYPE_AGENTS_DIR.plus_file("agent_archetype_%s.tres" % arch)
	var agent = load(path) if ResourceLoader.exists(path) else null
	if agent == null or agent.genome.empty():
		return 0
	var genome: Dictionary = agent.genome.duplicate(true)
	genome["model"] = arch
	var variant: String = str(entry.get("variant", ""))
	if variant != "":
		genome["variant"] = variant
	genome["hull_line"] = str(agent.get("hull_line")) if agent.get("hull_line") != null else ""
	genome["weight_class"] = str(agent.get("weight_class")) if agent.get("weight_class") != null else ""
	var job: String = job_override
	if job == "" and agent.get("default_role") != null:
		job = str(agent.get("default_role"))
	genome["job"] = job
	genome["mutated_layer"] = "seed"
	if not genome.has("behavior"):
		genome["behavior"] = Genome.default_behavior()
	var beh = entry.get("behavior", {})
	if beh is Dictionary:
		for gene in beh:
			genome.behavior[gene] = float(beh[gene])
	for rem_id in entry.get("remove_parts", []):
		for group in ["tools", "modules"]:
			var idx: int = ShipDesignScript._index_of(genome.get(group, []), str(rem_id))
			if idx >= 0:
				genome[group][idx] = {}
				break
	for add_id in entry.get("add_parts", []):
		var part: Dictionary = ShipDesignScript.part_of(str(add_id))
		if not part.empty():
			var group: String = "tools" if PartCatalogScript.SPECIAL_TOOLS.has(part.kind) or part.kind in PartCatalogScript.TOOL_KINDS else "modules"
			if not genome.has(group):
				genome[group] = []
			_place_genome_part(genome[group], part)
	var niche: String = Genome.niche(genome)
	if pools[faction].cells.has(niche):
		return 0
	pools[faction].cells[niche] = _add_genome(genome, faction, "")
	return 1


# A new era of rules: every genome's record starts over (lives, fitness, kills), so what is measured
# from now on is not mixed with fitness earned under the old rules. The genomes and niches stay.
func new_era() -> void:
	for genome_id in genomes:  # A faction with nowhere to trade keeps no trade gene (_add_genome)
		var entry: Dictionary = genomes[genome_id]
		if float(entry.genome.get("behavior", {}).get("trade", 0.0)) > 0.0 and not Havens.trades(str(entry.faction)):
			entry.genome.behavior.trade = 0.0
	_rekey_cells()
	for genome_id in genomes:
		var entry: Dictionary = genomes[genome_id]
		for key in ["lives", "kills", "deaths", "earned", "bounty", "time", "spent"]:
			entry[key] = 0.0 if key in ["bounty", "time", "spent"] else 0
		entry.fitness_sum = 0.0
		entry.fitness_sq = 0.0
	_log(1, "EVO NEW ERA: %d genomes start over, %d seeds planted" % [genomes.size(), plant_seeds()])


# The archive under the niches as Genome.niche names them now (they were made coarser): each cell's
# genome moves to its new niche, the fitter of the old era taking a niche several land in.
func _rekey_cells() -> void:
	for faction in pools:
		var cells: Dictionary = pools[faction].cells
		var rekeyed := {}
		for niche in cells:
			var genome_id: String = cells[niche]
			if not genomes.has(genome_id):
				continue
			var new_niche: String = Genome.niche(genomes[genome_id].genome)
			if not rekeyed.has(new_niche) or ranked_fitness(genome_id) > ranked_fitness(rekeyed[new_niche]):
				rekeyed[new_niche] = genome_id
		if rekeyed.size() != cells.size():
			_log(1, "EVO NICHES %s: %d cells become %d" % [faction, cells.size(), rekeyed.size()])
		pools[faction].cells = rekeyed


func serialize() -> Dictionary:
	var lives: Array = resume.duplicate(true)
	for uid in live:
		var record: Dictionary = live[uid].duplicate(true)
		var body = _bodies.get(uid)
		if is_instance_valid(body) and body.get("cargo") is Dictionary:
			record["cargo"] = body.cargo.duplicate()  # Its hold flies on with it (a trader's goods, a miner's ore)
		lives.append(record)
	if frozen:  # Play: the NPCs flying, by archetype; no genomes, no pools
		var delivered := {}
		for faction in pools:
			if float(pools[faction].get("delivered", 0.0)) > 0.0:
				delivered[faction] = float(pools[faction].delivered)
		return {
			"version": SAVE_VERSION, "play": true, "run_id": run_id, "game_time": game_time, "real_time": real_time,
			"totals": totals.duplicate(), "lives": lives, "next_uid": _next_uid, "delivered": delivered,
		}
	return {
		"version": SAVE_VERSION, "run_id": run_id, "game_time": game_time, "real_time": real_time,
		"totals": totals.duplicate(), "pools": pools.duplicate(true), "genomes": genomes.duplicate(true),
		"lives": lives, "next_uid": _next_uid, "next_genome": _next_genome,
	}


func deserialize(data: Dictionary) -> bool:
	new_run()
	if int(data.get("version", 0)) != SAVE_VERSION:
		return false
	if frozen:
		return _deserialize_play(data)
	run_id = str(data.get("run_id", run_id))
	game_time = float(data.get("game_time", 0.0))
	real_time = float(data.get("real_time", 0.0))
	totals = data.get("totals", totals)
	pools = data.get("pools", pools)
	for faction in Constants.EVO_FACTIONS:
		if not pools.has(faction):
			pools[faction] = {"cells": {}, "lives": 0}
	genomes = data.get("genomes", {})
	for genome_id in genomes:
		Genome.retire_parts(genomes[genome_id].genome)  # Capacitor modules became power cells
	resume = data.get("lives", [])
	if island > 1:  # Ships in flight when an island segment began fly on island 1 only: flown on every island, each copy was scored
		resume = []
	for record in resume:
		record.zone = _haven_for(str(record.get("faction", "")), str(record.get("zone", "")))  # The arenas' zones became havens
	_next_uid = int(data.get("next_uid", 0))
	_next_genome = int(data.get("next_genome", genomes.size()))
	plant_seeds()
	_report_due = game_time + Constants.EVO_REPORT_INTERVAL
	_log(1, "EVO RESUMED run %s at t=%.0fs: %d lives ended, %d genomes, %d ships to fly again" % [run_id, game_time, lives_ended(), genomes.size(), resume.size()])
	return true


# Lives ended so far (the evolution's cycles).
func lives_ended() -> int:
	return int(totals.get("deaths", 0)) + int(totals.get("retired", 0))


# For the save summary.
func summary() -> Dictionary:
	var niches := 0
	for faction in pools:
		niches += pools[faction].cells.size()
	return {"game_time": game_time, "real_time": real_time, "lives": lives_ended(), "births": int(totals.get("births", 0)), "niches": niches, "genomes": genomes.size()}


# Live records move to `resume` (their ships left with the sector); they fly again on its return.
func suspend_all() -> void:
	for uid in live:
		resume.append(live[uid])
	live = {}
	_bodies = {}


# Resumes a specific suspended life record by `uid` (used by SectorSnapshot on exact restore).
func resume_life(uid: String) -> Dictionary:
	if uid == "":
		return {}
	for i in range(resume.size()):
		if str(resume[i].get("uid", "")) == uid:
			var record: Dictionary = resume[i]
			resume.remove(i)
			_start(record)
			return record
	return {}


# --- Lives ---

# A new life for a haven slot: a saved one for this faction and zone if there is one, otherwise a
# genome from the pool. Returns the life record ("uid", "genome_id", "ship_template_id", "fit",
# "behavior", "skill", ...) or {} if none.
func begin_life(faction: String, zone_id: String) -> Dictionary:
	for i in range(resume.size()):
		var saved: Dictionary = resume[i]
		if saved.get("subcapital", false) or saved.get("how", "") == "subcapital":
			continue
		if saved.get("faction") == faction and saved.get("zone") == zone_id and genomes.has(saved.get("genome_id", "")):
			resume.remove(i)
			_start(saved)
			_log(2, "EVO BACK %s %s zone=%s age=%.0fs" % [saved.uid, saved.genome_id, zone_id, game_time - float(saved.born)])
			return saved
	var pick: Dictionary = _pick_archetype(faction, zone_id) if frozen else _pick_genome(faction, _preferred_role(faction, zone_id))
	if pick.empty():
		return {}  # Play: a faction that flies nothing
	return _spawn_life_record(faction, zone_id, pick)


func begin_subcapital_life(faction: String, zone_id: String, archetype_name: String) -> Dictionary:
	for i in range(resume.size()):
		var saved: Dictionary = resume[i]
		if not (saved.get("subcapital", false) or saved.get("how", "") == "subcapital"):
			continue
		if saved.get("faction") == faction and saved.get("zone") == zone_id and genomes.has(saved.get("genome_id", "")):
			resume.remove(i)
			saved["subcapital"] = true
			_start(saved)
			return saved
	var pick: Dictionary = {}
	if frozen:
		var genome_id: String = archetype_genome(faction, archetype_name)
		if genome_id == "":
			return {}
		pick = {
			"genome_id": genome_id,
			"how": "subcapital",
			"subcapital": true,
			"level": -1,
			"skill": Constants.SUBCAPITAL_SKILL,
		}
	else:
		pick = _pick_subcapital_genome(faction, archetype_name)
		if pick.empty():
			return {}
		pick["subcapital"] = true
	return _spawn_life_record(faction, zone_id, pick)


func _spawn_life_record(faction: String, zone_id: String, pick: Dictionary) -> Dictionary:
	var genome_id: String = pick.genome_id
	var entry: Dictionary = genomes[genome_id]
	var prefix: String = TemplateDatabase.factions.get(faction, {}).get("name", faction).substr(0, 2).to_upper()
	var record := {
		"uid": "%s-%05d%s" % [prefix, _next_uid, ("i%d" % island if island > 0 else "")], "faction": faction, "zone": zone_id, "genome_id": genome_id,
		"parent": entry.parent, "how": pick.how, "born": game_time, "skill": float(pick.get("skill", rand_range(0.3, 0.8))),
		"cost": Genome.cost(entry.genome), "hull_value": Genome.hull_value(entry.genome), "kills": 0, "victims": [], "earned": 0, "bounty": 0.0, "spent": 0.0,
		"damage_dealt": 0.0, "damage_taken": 0.0, "docks": 0,
	}
	if bool(pick.get("subcapital", false)) or str(pick.get("how", "")) == "subcapital":
		record["subcapital"] = true
	if pick.has("level"):  # Play: the pilot came first, its hull by its level (-1: unranked sub-capital or unrated)
		record.level = int(pick.level)
		if not pick.has("skill"):
			record.skill = Constants.SUBCAPITAL_SKILL if record.level == -1 else PilotLevel.skill_for(record.level)
	if str(pick.get("job_override", "")) != "":
		record["job_override"] = str(pick.job_override)
	var add_parts = pick.get("add_parts", [])
	if add_parts is Array and not add_parts.empty():
		record["add_parts"] = add_parts.duplicate()
	var remove_parts = pick.get("remove_parts", [])
	if remove_parts is Array and not remove_parts.empty():
		record["remove_parts"] = remove_parts.duplicate()
	var b_ovr = pick.get("behavior_override", {})
	if b_ovr is Dictionary and not b_ovr.empty():
		record["behavior_override"] = b_ovr.duplicate(true)
	_next_uid += 1
	totals.births = int(totals.get("births", 0)) + 1
	_start(record)
	_log(2, "EVO BIRTH %s %s (%s from %s) zone=%s niche=%s cost=%.0f skill=%.2f %s" % [
		record.uid, genome_id, pick.how, entry.parent if entry.parent != "" else "-", zone_id,
		Genome.niche(entry.genome), record.cost, record.skill, Genome.describe(entry.genome)])
	return record


func _start(record: Dictionary) -> void:
	var entry: Dictionary = genomes[record.genome_id]
	if frozen and not record.has("level"):  # Play, a life from an older save: a level its hull allows
		record.level = PilotLevel.roll(PilotLevel.least_for_weight(niche_weight(Genome.niche(entry.genome))))
		record.skill = PilotLevel.skill_for(record.level)
	var built: Dictionary = Genome.build(entry.genome, record.genome_id, record.faction)
	record.ship_template_id = built.ship_template_id
	record.fit = built.fit
	record["variant"] = str(entry.genome.get("variant", ""))
	_apply_fit_overrides(record)
	var behavior: Dictionary = entry.genome.get("behavior", Genome.default_behavior()).duplicate(true)
	var overrides: Dictionary = record.get("behavior_override", {})
	for gene in overrides:
		behavior[gene] = float(overrides[gene])
	record.behavior = behavior
	var job_tag: String = str(record.get("job_override", ""))
	if job_tag == "":
		job_tag = str(entry.genome.get("job", ""))
	if job_tag != "":
		record.combat = job_tag in ["patrol", "escort", "hunt"]
	elif str(entry.genome.get("hull_line", "")) != "":
		record.combat = str(entry.genome.get("hull_line", "")) == "combat"
	else:
		record.combat = Genome.is_combat_role(Genome.niche(entry.genome))
	live[record.uid] = record


# A play save: the NPCs flying again, each on its archetype as the presets say now (a life on
# anything else, or an archetype its faction no longer flies, is dropped).
func _deserialize_play(data: Dictionary) -> bool:
	run_id = str(data.get("run_id", run_id))
	game_time = float(data.get("game_time", 0.0))
	real_time = float(data.get("real_time", 0.0))
	totals = data.get("totals", totals)
	_next_uid = int(data.get("next_uid", 0))
	var saved_delivered: Dictionary = data.get("delivered", {})
	for faction in saved_delivered:
		if not pools.has(faction):
			pools[faction] = {"cells": {}, "lives": 0}
		pools[faction]["delivered"] = float(saved_delivered[faction])
	for record in data.get("lives", []):
		var faction: String = str(record.get("faction", ""))
		var rest: String = str(record.get("genome_id", "")).trim_prefix(faction + "-")
		var dash: int = rest.find("-")
		var arch: String = rest.substr(0, dash) if dash >= 0 else rest
		var variant: String = rest.substr(dash + 1) if dash >= 0 else ""
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		if not FactionRoster.flies(spec, arch) and not (arch in FactionRoster.subcapital_archetypes(spec)):
			continue
		if archetype_genome(faction, arch, variant) == record.genome_id:
			var resolved_zone: String = _haven_for(faction, str(record.get("zone", "")))
			if resolved_zone == "":
				continue
			record.zone = resolved_zone
			resume.append(record)
	_report_due = game_time + Constants.EVO_REPORT_INTERVAL
	return true


func attach_body(uid: String, body: Node) -> void:
	_bodies[uid] = body
	var record: Dictionary = live.get(uid, {})
	for commodity_id in record.get("cargo", {}):  # A life resumed from a save: its hold as it was
		if commodity_id != Constants.FUEL_COMMODITY and body.has_method("add_cargo"):
			body.add_cargo(str(commodity_id), int(record.cargo[commodity_id]))
	record.erase("cargo")


# Extra drones a xenohive has grown from what its drones brought home (Constants XENOHIVE_*).
func grown_drones(faction: String) -> int:
	if not bool(TemplateDatabase.factions.get(faction, {}).get("hive_growth", false)):
		return 0
	var delivered: float = float(pools.get(faction, {}).get("delivered", 0.0))
	return int(min(Constants.XENOHIVE_DRONES_MAX, floor(delivered / Constants.XENOHIVE_MASS_PER_DRONE)))


# The life was resolved off-screen for a while (Offscreen): it is logged but not scored.
func mark_offscreen(uid: String) -> void:
	if live.has(uid):
		live[uid]["offscreen"] = true


# A trader docked at `location_id` buys its next cargo (Market.best_trade): as much as its hold takes
# and its wallet pays for. The cost counts as spent (fitness: what the cargo fetches, less this).
func trade_buy(body: Node, location_id: String) -> int:
	var uid: String = str(body.get("evo_uid"))
	if not live.has(uid):
		return 0
	var trade: Dictionary = Market.best_trade(location_id, str(body.faction))
	if trade.empty():
		return 0
	var record: Dictionary = live[uid]
	if record.has("cargo"):
		return 0  # A life resumed from a save: its own hold comes back (attach_body), it buys none on top
	var price: int = int(trade.price)
	var afford: int = int(floor(max(wallet_of(uid), 0.0) / max(price, 1)))
	var units: int = body.add_cargo(str(trade.commodity), min(afford, body.get_free_cargo()))
	if units <= 0:
		return 0
	record.spent = float(record.get("spent", 0.0)) + units * price
	record.cargo_cost = float(record.get("cargo_cost", 0.0)) + units * price  # What its goods cost: its escorts share the margin
	note(uid, "bought")
	_log(2, "EVO TRADE %s bought %d %s at %d WP for %s (%d each there)" % [uid, units, trade.commodity, price, trade.to, int(trade.sale)])
	return units


func get_record(uid: String) -> Dictionary:
	return live.get(uid, {})


# Docked at one of its stations: sells the hold, repairs. Returns true if the ship retires here
# (Constants NPC_MAX_LIFETIME): its life ends, and the caller removes it.
func on_docked(body: Node, location_id: String = "") -> bool:
	var uid: String = str(body.get("evo_uid"))
	if not live.has(uid):
		return false
	var record: Dictionary = live[uid]
	var sale: Dictionary = Market.hold_value(body, location_id)  # At the station's cargo price, as the player; what it buys (Havens)
	var value: int = int(sale.value)
	var units: int = int(sale.units)
	var held: int = 0
	for commodity_id in body.cargo:
		held += int(body.cargo[commodity_id]) if commodity_id != Constants.FUEL_COMMODITY else 0
	var goods_cost: float = float(record.get("cargo_cost", 0.0)) * (float(units) / max(held, 1))  # Of what it sells now (traders)
	var delivered: float = float(sale.mass)
	for commodity_id in sale.sold:
		body.remove_cargo(commodity_id, int(body.cargo.get(commodity_id, 0)))
	var pool: Dictionary = pools.get(record.faction, {})
	pool["delivered"] = float(pool.get("delivered", 0.0)) + delivered
	var hull_max: float = max(float(body.hull_max), 1.0)
	var repaired: float = body.repair_hull() if Havens.offers(location_id, "repair") else 0.0
	var repair_cost: float = Constants.EVO_REPAIR_COST_SHARE * float(record.get("hull_value", record.cost)) * repaired / hull_max
	var utility: bool = Havens.offers(location_id, "rearm_utility")
	var weapons: bool = Havens.offers(location_id, "rearm_weapons")
	if utility or weapons:
		repair_cost += _rearm(uid, body, utility, weapons)
	var ai = body.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)
	var escorts: int = ai.get_escorts().size() if ai != null and ai.has_method("get_escorts") else 0
	var escort_share: int = Wages.pay_escorts(body, int(max(value - goods_cost, 0.0)))  # Its escorts' share of the sale (a trader's: of its margin)
	var is_wing: bool = ai != null and ai.has_method("player_role") and ai.player_role() == "wing"
	var wing_share: int = 0
	if is_wing:
		wing_share = Wages.pay_wing_member_income(body, int(max(value - goods_cost - escort_share, 0.0)))
	if record.has("cargo_cost"):
		record.cargo_cost = max(float(record.cargo_cost) - goods_cost, 0.0)
	value -= escort_share + wing_share
	var wage: int = 0
	if record.get("combat", false) and Havens.faction_of(location_id) == record.faction:
		wage = Wages.patrol_wage(record.faction, body.get_value(), Wages.take_patrol_time(body, record.faction))
		if wage > 0:
			value += wage
			note(uid, "wage_paid")
	record.earned = int(record.earned) + value
	record.spent = float(record.get("spent", 0.0)) + repair_cost
	record.docks = int(record.docks) + 1
	_log(2, "EVO DOCK %s sold %d units for %d WP (life total %d), repaired %.0f hull for %.0f WP, age %.0fs, escorts %d took %d, wage %d" % [uid, units, value, record.earned, repaired, repair_cost, game_time - float(record.born), escorts, escort_share, wage])
	if is_wing:
		return false  # Wingmen never retire while flying with the player
	if game_time - float(record.born) >= lifetime_of(uid):
		_end_life(uid, false, "")
		return true
	return false


# Lances, rounds and decoys used are bought anew at their value; returns what that cost.
func _rearm(uid: String, body: Node, utility: bool = true, weapons: bool = true) -> float:
	var cost := 0.0
	var rearmed := false
	if utility:
		for lance in (body.get_lances() if body.has_method("get_lances") else []):
			var lances: int = lance.restock()
			cost += lances * float(lance.lance.nail_value)
			rearmed = rearmed or lances > 0
		if rearmed:
			note(uid, "rearmed")
		if body.has_method("restock_decoys"):
			cost += body.restock_decoys() * Constants.LAW_DECOY_VALUE
		if body.has_method("restock_repair_kits"):
			cost += body.restock_repair_kits() * Constants.LAW_REPAIRER_KIT_VALUE
	if weapons:
		var tools = body.get_node_or_null("ToolController")
		if tools != null and tools.has_method("restock_ammo"):
			var added: Dictionary = tools.restock_ammo()
			for index in added:
				cost += int(added[index]) * float(tools.get_tool(index).round_value)
			if not added.empty():
				note(uid, "reloaded")
	return cost


# `amount` WP into a life's takings (an escort's share: Wages), with its `event` noted.
func pay(uid: String, amount: int, event: String = "") -> void:
	if not live.has(uid) or amount <= 0:
		return
	live[uid].earned = int(live[uid].earned) + amount
	if event != "":
		note(uid, event)


# A run-and-chase event in a life, counted in its record and log: "fled" (broke off or ran),
# "held_fire" (ran without shooting back), "escaped" (docked while running), "let_go" (let a
# runner go), "spared" (was let go).
func note(uid: String, event: String) -> void:
	if not live.has(uid):
		return
	var record: Dictionary = live[uid]
	var events: Dictionary = record.get("events", {})
	events[event] = int(events.get(event, 0)) + 1
	record.events = events
	_log(2, "EVO %s %s" % [event.to_upper().replace("_", " "), uid])


# One lance charge at a ship ended (ShipControllerAI._end_charge_log): an EVO CHARGE line, for checking
# the cost a charge is started on (pred, per pass) against what it cost (lost).
func log_charge(uid: String, c: Dictionary) -> void:
	_log(1, "EVO CHARGE %s pred=%.0f lost=%.0f hull=%.0f/%.0f throws=%d hits=%d dealt=%.0f killed=%d died=%d ward=%d on_me=%d distracted=%d why=%s" % [
		uid, c.pred, c.lost, c.hull, c.hull_max, c.throws, c.hits, c.dealt, int(c.killed), int(c.died), int(c.ward), int(c.on_me), c.distracted, c.why])


func is_old(uid: String) -> bool:
	return live.has(uid) and game_time - float(live[uid].born) >= lifetime_of(uid)


# --- Rank: renown within a group (a faction's ships living from one haven; Constants RENOWN_*) ---

static func renown_of(record: Dictionary) -> float:
	return Constants.RENOWN_PER_KILL * int(record.get("kills", 0)) \
		+ Constants.RENOWN_PER_ASSIST * int(record.get("events", {}).get("assisted", 0)) \
		+ Constants.RENOWN_PER_DAMAGE * float(record.get("damage_dealt", 0.0))


# How long it flies before it retires: longer the more renown it has won.
func lifetime_of(uid: String) -> float:
	var record: Dictionary = live.get(uid, {})
	var renown: float = renown_of(record)
	var weight: float = 1.0
	var entry: Dictionary = genomes.get(str(record.get("genome_id", "")), {})
	if entry.has("genome"):
		weight = float(Constants.NPC_LIFETIME_BY_WEIGHT.get(ShipLaws.weight_class(float(entry.genome.ship["size"])), 1.0))
	return weight * Constants.NPC_MAX_LIFETIME * min(Constants.NPC_LIFETIME_MAX_FACTOR, 1.0 + renown * Constants.NPC_LIFETIME_PER_RENOWN)


# The group's lives, most renowned first (the older first on a tie).
func group_of(faction: String, zone_id: String) -> Array:
	var group: Array = []
	for uid in live:
		if live[uid].faction == faction and live[uid].zone == zone_id:
			group.append(uid)
	group.sort_custom(self, "_ranks_above")
	return group


func _ranks_above(a: String, b: String) -> bool:
	var renown_a: float = renown_of(live[a])
	var renown_b: float = renown_of(live[b])
	if renown_a != renown_b:
		return renown_a > renown_b
	return float(live[a].born) < float(live[b].born)


# 1 for the first in its group; 0 if not a live evolving NPC.
func rank_of(uid: String) -> int:
	if not live.has(uid):
		return 0
	return group_of(live[uid].faction, live[uid].zone).find(uid) + 1


# The group's leader, if it has one out flying: the first, with RENOWN_LEADER_MIN renown and someone
# to lead.
func leader_of(faction: String, zone_id: String) -> Node:
	var group: Array = group_of(faction, zone_id)
	if group.size() < 2 or renown_of(live[group[0]]) < Constants.RENOWN_LEADER_MIN:
		return null
	var body = _bodies.get(group[0])
	if not is_instance_valid(body) or body.get("is_docked") or body.get("is_wreck"):
		return null
	return body


func _on_agent_damaged(body, amount, source) -> void:
	var victim_uid: String = str(body.get("evo_uid")) if is_instance_valid(body) and body.get("evo_uid") != null else ""
	var source_uid: String = ""
	if is_instance_valid(source):
		source_uid = str(source.get("evo_uid")) if source.get("evo_uid") != null and str(source.get("evo_uid")) != "" else ("player" if source.has_method("is_player") and source.is_player() else ("platform:%s" % source.faction if source.get("is_platform") else ""))  # A station's guns: "platform:<faction>" ("platform:" neutral)
	if live.has(source_uid):
		live[source_uid].damage_dealt = float(live[source_uid].damage_dealt) + float(amount)
		if not frozen and live.has(victim_uid) and live[victim_uid].faction != live[source_uid].faction and float(body.get("hull_max")) > 0.0:
			var share: float = min(float(amount), float(body.hull_max)) / float(body.hull_max)
			var credit: Dictionary = live[victim_uid].get("credit", {})  # Paid out if it dies (_end_life)
			credit[source_uid] = float(credit.get(source_uid, 0.0)) + share * float(live[victim_uid].cost)
			live[victim_uid]["credit"] = credit
	if live.has(victim_uid):
		live[victim_uid].damage_taken = float(live[victim_uid].damage_taken) + float(amount)
		if source_uid != "":  # Radiation and the like credit no one and keep the last attacker's credit
			live[victim_uid].last_hit_by = source_uid


func _on_agent_disabled(body) -> void:
	if not is_instance_valid(body) or body.get("evo_uid") == null:
		return
	var uid: String = str(body.evo_uid)
	if not live.has(uid):
		return
	var killer: String = str(live[uid].get("last_hit_by", ""))
	if not frozen:
		_note_territory_death(uid, body, killer)
	if live.has(killer):
		var bounty: float = float(body.get("bounty_paid")) if body.get("bounty_paid") != null else 0.0  # Bounty.on_kill
		live[killer].kills = int(live[killer].kills) + 1
		live[killer].victims.append(uid)
		live[killer].bounty = float(live[killer].bounty) + bounty
		_log(2, "EVO KILL %s killed %s (zone %s), bounty %.0f WP" % [killer, uid, live[uid].zone, bounty])
	_end_life(uid, true, killer)


# --- Territory (the xenohive's): who comes in, who falls where. Notes only, for the records ---

var _inside := {}  # uid -> the territorial faction whose territory it is in now


# The territorial faction (FactionTemplate.territory) whose hive `point` is within, or "".
func territory_at(point: Vector3) -> String:
	if not is_inside_tree():
		return ""
	for station in get_tree().get_nodes_in_group("faction_station"):
		var owner: String = str(station.get("faction"))
		var radius: float = float(TemplateDatabase.factions.get(owner, {}).get("territory", 0.0))
		if radius > 0.0 and point.distance_to(station.global_transform.origin) <= radius:
			return owner
	return ""


# A flying ship counted (BeaconNetwork's tick): coming into another faction's territory notes
# "trespassed" in its life.
func on_position(body: Node) -> void:
	if frozen:
		return
	var uid: String = str(body.get("evo_uid"))
	if not live.has(uid):
		return
	var owner: String = territory_at(body.global_transform.origin)
	if owner == str(body.get("faction")):
		owner = ""
	if owner != "" and str(_inside.get(uid, "")) != owner:
		note(uid, "trespassed")
	if owner == "":
		_inside.erase(uid)
	else:
		_inside[uid] = owner


# Where a ship fell, for a territorial faction's records: its own fall at home or abroad, an
# intruder falls trespassing, and a hive ship that kills one there "defended_hive".
func _note_territory_death(uid: String, body: Node, killer: String) -> void:
	_inside.erase(uid)
	if not body is Spatial:
		return
	var owner: String = territory_at(body.global_transform.origin)
	var faction: String = str(live[uid].faction)
	if TemplateDatabase.factions.get(faction, {}).get("territory", 0.0) > 0.0:
		note(uid, "fell_at_home" if owner == faction else "fell_abroad")
	elif owner != "":
		note(uid, "fell_trespassing")
		if live.has(killer) and str(live[killer].faction) == owner:
			note(killer, "defended_hive")


# A ship that leaves without dying (sector unloaded, game reset): it flies again later.
func _on_agent_despawning(body) -> void:
	if not is_instance_valid(body) or body.get("evo_uid") == null:
		return
	var uid: String = str(body.evo_uid)
	if live.has(uid):
		resume.append(live[uid])
		live.erase(uid)
		_bodies.erase(uid)


# Fitness: return on cost, (earned + bounties - repairs - upkeep) / cost, less 1 if the ship was lost.
# A combat niche's also counts the enemy value it destroyed (Constants EVO_COMBAT_EXCHANGE_WEIGHT):
# what it took from the other side against what it cost its own; only ships that died count.
static func fitness_of(record: Dictionary, died: bool, age: float) -> float:
	var takings: float = net_of(record, age)
	if record.get("combat", false):
		takings += Constants.EVO_COMBAT_EXCHANGE_WEIGHT * float(record.get("destroyed", 0.0))
	return takings / max(float(record.cost), 1.0) - (1.0 if died else 0.0)


# A life's takings so far (WP): earned + bounties - repairs - upkeep.
static func net_of(record: Dictionary, age: float) -> float:
	var upkeep: float = Constants.EVO_UPKEEP_PER_HOUR * max(float(record.cost), 1.0) * age / 3600.0
	return float(record.earned) + float(record.bounty) - float(record.get("spent", 0.0)) - upkeep


# What a live evolving pilot has (WP): its stake (Constants EVO_PILOT_STAKE_SHARE) plus its takings.
func wallet_of(uid: String) -> float:
	if not live.has(uid):
		return 0.0
	var record: Dictionary = live[uid]
	return Constants.EVO_PILOT_STAKE_SHARE * float(record.cost) + net_of(record, game_time - float(record.born))


func _end_life(uid: String, died: bool, killer: String) -> void:
	var record: Dictionary = live[uid]
	live.erase(uid)
	_bodies.erase(uid)
	_inside.erase(uid)
	totals[("deaths" if died else "retired")] = int(totals.get("deaths" if died else "retired", 0)) + 1
	if frozen:
		return
	if died:  # Its attackers still flying get the value they took off it (at most its cost each)
		var credit: Dictionary = record.get("credit", {})
		for attacker in credit:
			if live.has(attacker):
				live[attacker].destroyed = float(live[attacker].get("destroyed", 0.0)) + min(float(credit[attacker]), float(record.cost))
	if not died and float(record.get("cargo_cost", 0.0)) > 0.0:
		record.earned = int(record.earned) + int(record.cargo_cost)  # Retired with goods unsold: its faction keeps them, at what they cost
		record.cargo_cost = 0.0
	var age: float = game_time - float(record.born)
	var fitness: float = fitness_of(record, died, age)
	var entry: Dictionary = genomes.get(record.genome_id, {})
	var verdict: String = ""
	if record.get("offscreen", false):
		verdict = "OFFSCREEN: not scored"  # Partly resolved by Offscreen's rules, not flown
	elif not entry.empty():
		entry.lives = int(entry.lives) + 1
		entry.fitness_sum = float(entry.fitness_sum) + fitness
		entry.fitness_sq = float(entry.get("fitness_sq", 0.0)) + fitness * fitness
		entry.kills = int(entry.kills) + int(record.kills)
		entry.deaths = int(entry.deaths) + (1 if died else 0)
		entry.earned = int(entry.earned) + int(record.earned)
		entry.bounty = float(entry.get("bounty", 0.0)) + float(record.get("bounty", 0.0))
		entry.time = float(entry.get("time", 0.0)) + age
		entry.spent = float(entry.get("spent", 0.0)) + float(record.get("spent", 0.0))
		verdict = "archetype: not archived" if entry.get("archetype", false) else _place_in_archive(record.genome_id)
	if pools.has(record.faction):  # Not the factions evolution leaves out (EVO_FACTIONS: the free port)
		pools[record.faction].lives = int(pools[record.faction].lives) + 1
	_log(1, "EVO %s %s %s zone=%s age=%.0fs kills=%d earned=%d bounty=%.0f spent=%.0f dealt=%.0f taken=%.0f docks=%d %s renown=%.0f cost=%.0f fitness=%+.2f genome_mean=%+.2f (n=%d) %s%s" % [
		"DEATH" if died else "RETIRE", uid, record.genome_id, record.zone, age, record.kills, record.earned, record.bounty,
		record.get("spent", 0.0), record.damage_dealt, record.damage_taken, record.docks, to_json(record.get("events", {})), renown_of(record), record.cost, fitness, shrunk_fitness(record.genome_id),
		int(entry.get("lives", 0)), verdict, (" killer=" + killer) if killer != "" else ""])
	_write_life(record, died, killer, fitness, age)
	_prune_genomes()


# Fitness mean, shrunk toward 0 by Constants EVO_PRIOR_LIVES (one lucky life proves little).
func shrunk_fitness(genome_id: String) -> float:
	var entry: Dictionary = genomes.get(genome_id, {})
	if entry.empty():
		return 0.0
	return float(entry.fitness_sum) / (float(entry.lives) + Constants.EVO_PRIOR_LIVES)


# The cautious estimate (PresetExporter.ranked: the mean less its standard error) that niches,
# proving and presets rank by; selection weights use the plain shrunk mean.
func ranked_fitness(genome_id: String) -> float:
	var entry: Dictionary = genomes.get(genome_id, {})
	return PresetExporter.ranked(entry) if not entry.empty() else 0.0


# Takes the genome's niche if it is empty or the genome now beats its best. Returns a note.
func _place_in_archive(genome_id: String) -> String:
	var entry: Dictionary = genomes[genome_id]
	var cells: Dictionary = pools[entry.faction].cells
	var niche: String = Genome.niche(entry.genome)
	var best: String = str(cells.get(niche, ""))
	if best == genome_id:
		return "holds " + niche
	if best == "" or not genomes.has(best):
		cells[niche] = genome_id
		return "NEW NICHE " + niche
	if ranked_fitness(genome_id) > ranked_fitness(best):
		cells[niche] = genome_id
		return "TAKES " + niche + " from " + best
	return "below best of " + niche


# `zone_id` if it is one of the sector's populated havens that `faction` lives from, otherwise the
# first such haven (a saved life from before, or from a zone that is gone). The sector: evolution's
# (EVO_SECTOR_ID), or the game's home (a frozen world's).
func _haven_for(faction: String, zone_id: String) -> String:
	var first := ""
	var sectors: Array = TemplateDatabase.sector_layouts.keys() if frozen else [Constants.EVO_SECTOR_ID]
	for sector_id in sectors:
		for haven in Havens.populated(sector_id):
			if not haven.ships.has(faction):
				continue
			if haven.id == zone_id:
				return zone_id
			if first == "":
				first = haven.id
	return first


# A haven can favour a role (HavenMarker prefer_role, prefer_share): this spawn picks
# among that role's niches only, if the pool has any. Returns the role, or "".
func _preferred_role(faction: String, zone_id: String) -> String:
	var haven: Dictionary = Havens.spec(zone_id)
	if haven.has("prefer_role") and randf() < float(haven.get("prefer_share", 0.0)):
		var role: String = "|%s|" % haven.prefer_role
		for niche in pools.get(faction, {}).get("cells", {}):
			if niche.find(role) >= 0:
				return role
	return ""


# A frozen world's spawn (FactionRoster.pick): a pilot by the faction's pilot_shares, then one of the
# archetypes of its archetype_shares that level flies (a zone's preferred role as often as it asks).
# {"genome_id", "how", "level"}; {} if the faction flies nothing.
func _pick_archetype(faction: String, zone_id: String) -> Dictionary:
	var haven: Dictionary = Havens.spec(zone_id)
	var picked: Dictionary = FactionRoster.pick(TemplateDatabase.factions.get(faction, {}), str(haven.get("prefer_role", "")), float(haven.get("prefer_share", 0.0)))
	if picked.empty():
		return {}
	var genome_id: String = archetype_genome(faction, picked.name, str(picked.get("variant", "")))
	if genome_id == "":
		return {}
	return {
		"genome_id": genome_id,
		"how": "archetype",
		"level": picked.level,
		"job_override": str(picked.get("job", "")),
		"behavior_override": picked.get("behavior", {}),
		"add_parts": picked.get("add_parts", []).duplicate(),
		"remove_parts": picked.get("remove_parts", []).duplicate(),
	}


static func _place_genome_part(slots: Array, part: Dictionary) -> void:
	for i in range(slots.size()):
		if slots[i].empty():
			slots[i] = part
			return
	if slots.size() > 0:
		slots[slots.size() - 1] = part
	else:
		slots.append(part)


static func _apply_fit_overrides(record: Dictionary) -> void:
	var fit: Dictionary = record.get("fit", {})
	if fit.empty():
		return
	var ship = TemplateDatabase.get_template(str(record.get("ship_template_id", "")))
	var max_tools: int = int(ship.tool_slots_small + ship.tool_slots_medium + ship.tool_slots_large) if ship is ShipTemplate else 0
	var max_modules: int = int(ship.module_slots) if ship is ShipTemplate else 0
	var tools: Array = fit.get("tools", [])
	var modules: Array = fit.get("modules", [])
	for part_id in record.get("remove_parts", []):
		var pid: String = str(part_id)
		var ti: int = tools.find(pid)
		if ti >= 0:
			if max_tools > 0:
				tools[ti] = ""
			else:
				tools.remove(ti)
		else:
			var mi: int = modules.find(pid)
			if mi >= 0:
				if max_modules > 0:
					modules[mi] = ""
				else:
					modules.remove(mi)
	for part_id in record.get("add_parts", []):
		var pid: String = str(part_id)
		var tmpl = TemplateDatabase.get_template(pid)
		if pid == Constants.HARPOON_TEMPLATE_ID or pid == Constants.SCANNER_TEMPLATE_ID or pid == Constants.FUEL_PROC_TEMPLATE_ID or (tmpl != null and tmpl.get("tool_type") != null):
			_place_fit_part(tools, pid, max_tools)
		elif tmpl != null:
			_place_fit_part(modules, pid, max_modules)
	fit["tools"] = tools
	fit["modules"] = modules


static func _place_fit_part(slots: Array, part_id: String, max_slots: int) -> void:
	var empty_idx: int = slots.find("")
	if empty_idx >= 0:
		slots[empty_idx] = part_id
	elif max_slots <= 0 or slots.size() < max_slots:
		slots.append(part_id)
	elif slots.size() > 0:
		slots[slots.size() - 1] = part_id


# The genome id an archetype flies as for `faction` ("verdant-fighter_light"), registered from its
# template's genome (AgentTemplate.genome) the first time; "" if there is none.
func archetype_genome(faction: String, name: String, variant: String = "") -> String:
	var genome_id: String = "%s-%s-%s" % [faction, name, variant] if variant != "" else "%s-%s" % [faction, name]
	if genomes.has(genome_id):
		return genome_id
	var path: String = Constants.ARCHETYPE_AGENTS_DIR.plus_file("agent_archetype_%s.tres" % name)
	var agent = load(path) if ResourceLoader.exists(path) else null
	if agent == null or agent.genome.empty():
		printerr("Evolution: no archetype genome for ", name)
		return ""
	var genome: Dictionary = agent.genome.duplicate(true)
	genome["model"] = name  # Its placeholder hull (Genome.build)
	if variant != "":
		genome["variant"] = variant
	genomes[genome_id] = {"genome": genome, "faction": faction, "parent": "", "born": game_time, "lives": 0, "fitness_sum": 0.0, "kills": 0, "deaths": 0, "earned": 0, "bounty": 0.0, "time": 0.0, "spent": 0.0, "archetype": true}
	return genome_id


# A spawn's genome. Its family first (Genome.family; drifters only when there is nothing else), then
# a weight class among the family's (ShipLaws.weight_class), each as likely as the others whatever
# their fitness, so every family and weight keeps evolving (fitness is return on cost, which favours
# small hulls: picked by it, the big ones starved); within them, a leading genome short of its proving
# lives (by family), or a parent picked by fitness, re-flown or mutated. A zone's preferred `role`
# (the sector's layout scene) takes the family's place.
func _pick_genome(faction: String, role: String = "") -> Dictionary:
	var pool: Dictionary = pools[faction]
	var family: String = "" if role != "" else _pick_family(pool)
	var by_weight := {}  # Weight class -> the cells' genome ids
	var target_line: String = FactionRoster._hull_line_for(role) if role != "" else ""
	for niche in pool.cells:
		if genomes.has(pool.cells[niche]) and niche_weight(niche) != Constants.SUBCAPITAL_WEIGHT_CLASS:
			var g: Dictionary = genomes[pool.cells[niche]].genome
			var role_ok: bool = role == "" or niche.find(role) >= 0 or (target_line != "" and str(g.get("hull_line", "")) == target_line)
			if role_ok and (family == "" or Genome.family(niche) == family):
				var weight_class: String = niche_weight(niche)
				if not by_weight.has(weight_class):
					by_weight[weight_class] = []
				by_weight[weight_class].append(pool.cells[niche])
	var cells: Array = by_weight.values()[randi() % by_weight.size()] if not by_weight.empty() else []
	if Constants.EVO_PROVING and role == "" and not cells.empty() and randf() < Constants.EVO_PROVE_REFLY_CHANCE:
		var unproven: Array = []
		for genome_id in _unproven(faction):
			var u_niche: String = Genome.niche(genomes[genome_id].genome)
			if niche_weight(u_niche) != Constants.SUBCAPITAL_WEIGHT_CLASS and (family == "" or Genome.family(u_niche) == family):
				unproven.append(genome_id)
		if not unproven.empty():
			var u_id: String = unproven[randi() % unproven.size()]
			return {"genome_id": u_id, "how": "refly", "job_override": str(genomes[u_id].genome.get("job", ""))}
	var immigrant_chance: float = 0.0 if Constants.EVO_PROVING or role != "" else Constants.EVO_IMMIGRANT_CHANCE
	if cells.empty() or randf() < immigrant_chance:
		var imm_id: String = _add_genome(Genome.random_genome(), faction, "")
		return {"genome_id": imm_id, "how": "immigrant", "job_override": str(genomes[imm_id].genome.get("job", ""))}
	var weights: Array = []
	var total := 0.0
	for genome_id in cells:
		var weight: float = exp(clamp(shrunk_fitness(genome_id) / Constants.EVO_SELECTION_TEMPERATURE, -30.0, 30.0))
		weights.append(weight)
		total += weight
	var roll: float = randf() * total
	var parent: String = cells.back()
	for i in range(cells.size()):
		roll -= weights[i]
		if roll <= 0.0:
			parent = cells[i]
			break
	if randf() < Constants.EVO_REFLY_CHANCE:
		return {"genome_id": parent, "how": "refly", "job_override": str(genomes[parent].genome.get("job", ""))}
	var behavior_on: bool = int(pool.lives) >= Constants.EVO_BEHAVIOR_START_LIVES
	var child_id: String = _add_genome(Genome.mutate(genomes[parent].genome, behavior_on), faction, parent)
	return {"genome_id": child_id, "how": "mutant", "job_override": str(genomes[child_id].genome.get("job", ""))}


func _pick_subcapital_genome(faction: String, archetype_name: String) -> Dictionary:
	var pool: Dictionary = pools.get(faction, {})
	var cells: Array = []
	for niche in pool.get("cells", {}):
		var gid: String = pool.cells[niche]
		if genomes.has(gid) and niche_weight(niche) == Constants.SUBCAPITAL_WEIGHT_CLASS and str(genomes[gid].genome.get("model", "")) == archetype_name:
			cells.append(gid)
	if cells.empty():
		var fallback_id: String = archetype_genome(faction, archetype_name)
		if fallback_id == "":
			return {}
		return {
			"genome_id": fallback_id,
			"how": "subcapital",
			"level": -1,
			"skill": Constants.SUBCAPITAL_SKILL,
			"job_override": str(genomes[fallback_id].genome.get("job", "")),
		}
	var weights: Array = []
	var total := 0.0
	for gid in cells:
		var w: float = exp(clamp(shrunk_fitness(gid) / Constants.EVO_SELECTION_TEMPERATURE, -30.0, 30.0))
		weights.append(w)
		total += w
	var roll: float = randf() * total
	var parent: String = cells.back()
	for i in range(cells.size()):
		roll -= weights[i]
		if roll <= 0.0:
			parent = cells[i]
			break
	var refly_unproven: bool = Constants.EVO_PROVING and int(genomes[parent].lives) < Constants.EVO_PROVE_LIVES and randf() < Constants.EVO_PROVE_REFLY_CHANCE
	if refly_unproven or randf() < Constants.EVO_REFLY_CHANCE:
		return {
			"genome_id": parent,
			"how": "refly",
			"level": -1,
			"skill": Constants.SUBCAPITAL_SKILL,
			"job_override": str(genomes[parent].genome.get("job", "")),
		}
	var behavior_on: bool = int(pool.get("lives", 0)) >= Constants.EVO_BEHAVIOR_START_LIVES
	var child_id: String = _add_genome(Genome.mutate(genomes[parent].genome, behavior_on), faction, parent)
	return {
		"genome_id": child_id,
		"how": "mutant",
		"level": -1,
		"skill": Constants.SUBCAPITAL_SKILL,
		"job_override": str(genomes[child_id].genome.get("job", "")),
	}


# A niche's weight class, from its size class ("s+1.5|...").
static func niche_weight(niche: String) -> String:
	return PresetExporter.weight_class(float(niche.split("|")[0].substr(1)))


# One of the pool's families, each as likely ("" if it has no niches yet); drifters (unarmed, no
# harpoon: no use as presets) only if there is nothing else.
func _pick_family(pool: Dictionary) -> String:
	var families: Array = []
	for niche in pool.cells:
		if niche_weight(niche) == Constants.SUBCAPITAL_WEIGHT_CLASS:
			continue
		var family: String = Genome.family(niche)
		if genomes.has(pool.cells[niche]) and not family in families:
			families.append(family)
	if families.size() > 1:
		families.erase("drifter")
	return families[randi() % families.size()] if not families.empty() else ""


# Proving mode: this faction's niche bests that rank among the fittest EVO_PROVE_PER_ARCHETYPE of their
# archetype (both factions' pools as one, as the presets are picked) and have fewer than EVO_PROVE_LIVES lives.
func _unproven(faction: String) -> Array:
	var ranked: Dictionary = {}  # Archetype -> [[fitness, genome id]]
	for pool_faction in pools:
		var cells: Dictionary = pools[pool_faction].cells
		for niche in cells:
			if genomes.has(cells[niche]) and niche.find("|drifter|") < 0:
				var kind: String = PresetExporter.archetype(niche)
				if not ranked.has(kind):
					ranked[kind] = []
				ranked[kind].append([ranked_fitness(cells[niche]), cells[niche]])
	var unproven: Array = []
	for kind in ranked:
		var picks: Array = ranked[kind]
		picks.sort_custom(self, "_fitter_first")
		for i in range(min(Constants.EVO_PROVE_PER_ARCHETYPE, picks.size())):
			var entry: Dictionary = genomes[picks[i][1]]
			if entry.faction == faction and int(entry.lives) < Constants.EVO_PROVE_LIVES:
				unproven.append(picks[i][1])
	return unproven


func _add_genome(genome: Dictionary, faction: String, parent: String) -> String:
	if float(genome.get("behavior", {}).get("trade", 0.0)) > 0.0 and not Havens.trades(faction):
		genome.behavior.trade = 0.0  # Nowhere to trade: no trader niche for this faction
	var genome_id: String = "%s%d" % [faction.substr(0, 1).to_upper(), _next_genome] + ("i%d" % island if island > 0 else "")
	_next_genome += 1
	genomes[genome_id] = {"genome": genome, "faction": faction, "parent": parent, "born": game_time, "lives": 0, "fitness_sum": 0.0, "kills": 0, "deaths": 0, "earned": 0, "bounty": 0.0, "time": 0.0, "spent": 0.0}
	return genome_id


# Past Constants EVO_GENOME_MEMORY, forgets the oldest genomes that are no niche's best and not flying.
func _prune_genomes() -> void:
	if genomes.size() <= Constants.EVO_GENOME_MEMORY:
		return
	var keep := {}
	for faction in pools:
		for niche in pools[faction].cells:
			keep[pools[faction].cells[niche]] = true
	for record in live.values() + resume:
		keep[record.genome_id] = true
	var ids: Array = genomes.keys()
	var excess: int = genomes.size() - Constants.EVO_GENOME_MEMORY
	for genome_id in ids:  # Insertion order: oldest first
		if excess <= 0:
			break
		if not keep.has(genome_id):
			genomes.erase(genome_id)
			TemplateDatabase.evolved.erase("evo_ship_" + genome_id)
			excess -= 1


# --- Logging ---

func _log(level: int, line: String) -> void:
	if frozen:
		return
	if Constants.EVO_LOG_LEVEL >= level:
		print("[%s] %s" % [_clock(), line])


func _clock() -> String:
	var h: int = int(game_time) / 3600
	var m: int = (int(game_time) % 3600) / 60
	var s: int = int(game_time) % 60
	return "%d:%02d:%02d" % [h, m, s]


func _write_life(record: Dictionary, died: bool, killer: String, fitness: float, age: float) -> void:
	if not log_lives or frozen:  # Life logs are evolution's
		return
	var dir := Directory.new()
	if not dir.dir_exists(log_dir):
		dir.make_dir_recursive(log_dir)
	var path: String = log_dir + "run_%s.jsonl" % run_id
	var file := File.new()
	var err: int = file.open(path, File.READ_WRITE) if file.file_exists(path) else file.open(path, File.WRITE)
	if err != OK:
		return
	file.seek_end()
	var entry: Dictionary = genomes.get(record.genome_id, {})
	var line := {
		"t": game_time, "uid": record.uid, "faction": record.faction, "zone": record.zone, "genome_id": record.genome_id,
		"parent": record.parent, "how": record.get("how", ""), "died": died, "killer": killer, "age": age,
		"kills": record.kills, "victims": record.victims, "earned": record.earned, "bounty": record.bounty, "spent": record.get("spent", 0.0),
		"damage_dealt": record.damage_dealt, "damage_taken": record.damage_taken, "destroyed": record.get("destroyed", 0.0), "docks": record.docks, "events": record.get("events", {}),
		"cost": record.cost, "skill": record.skill, "fitness": fitness,
		"model": str(entry.get("genome", {}).get("model", "")),
		"job": str(entry.get("genome", {}).get("job", "")),
		"mutated_layer": str(entry.get("genome", {}).get("mutated_layer", "")),
		"niche": Genome.niche(entry.genome) if not entry.empty() else "", "genome": entry.get("genome", {}),
	}
	file.store_line(to_json(line))
	file.close()


# The state of both pools: their best niches, part and size spread. Printed every report interval.
func print_report() -> void:
	print("[%s] EVO REPORT ===== run %s  sim %.2f h  wall %.2f h  births %d  deaths %d  retired %d  flying %d  genomes %d =====" % [
		_clock(), run_id, game_time / 3600.0, real_time / 3600.0, int(totals.births), int(totals.deaths), int(totals.retired), live.size(), genomes.size()])
	for faction in pools:
		var pool: Dictionary = pools[faction]
		var ranked: Array = []
		for niche in pool.cells:
			var genome_id: String = pool.cells[niche]
			if genomes.has(genome_id):
				ranked.append([ranked_fitness(genome_id), niche, genome_id])
		ranked.sort_custom(self, "_fitter_first")
		print("[%s] EVO REPORT %s: %d niches, %d lives ended, behaviour %s" % [_clock(), faction, ranked.size(), int(pool.lives),
			"evolving" if int(pool.lives) >= Constants.EVO_BEHAVIOR_START_LIVES else "fixed until %d lives" % Constants.EVO_BEHAVIOR_START_LIVES])
		var roles := {}
		var parts := {}
		for i in range(ranked.size()):
			var entry: Dictionary = genomes[ranked[i][2]]
			var role: String = ranked[i][1].split("|")[1]
			roles[role] = int(roles.get(role, 0)) + 1
			for part in entry.genome.tools + entry.genome.modules:
				if not part.empty():
					var key: String = "%s %s" % [part.kind, ["", "light", "medium", "heavy"][clamp(int(part.type), 0, 3)]]
					parts[key] = int(parts.get(key, 0)) + 1
			if i < 8:
				print("[%s] EVO REPORT   #%d %-22s %s fit %+.2f n=%d kills=%d deaths=%d earned=%d  %s" % [_clock(), i + 1, ranked[i][1], ranked[i][2],
					ranked[i][0], int(entry.lives), int(entry.kills), int(entry.deaths), int(entry.earned), Genome.describe(entry.genome)])
		print("[%s] EVO REPORT   roles %s  parts %s" % [_clock(), to_json(roles), to_json(parts)])
	_print_role_economy()


func _print_role_economy() -> void:
	var by_role := {}
	for genome_id in genomes:
		var entry: Dictionary = genomes[genome_id]
		var lives: int = int(entry.get("lives", 0))
		var t: float = float(entry.get("time", 0.0))
		if lives <= 0 or t <= 0.0 or not (entry.get("genome") is Dictionary):
			continue
		var niche_parts: PoolStringArray = Genome.niche(entry.genome).split("|")
		var role: String = niche_parts[1] if niche_parts.size() > 1 else str(entry.genome.get("job", "unknown"))
		if not by_role.has(role):
			by_role[role] = {"lives": 0, "deaths": 0, "time": 0.0, "earned": 0.0, "spent": 0.0, "cost_time": 0.0}
		var bucket: Dictionary = by_role[role]
		bucket.lives += lives
		bucket.deaths += int(entry.get("deaths", 0))
		bucket.time += t
		bucket.earned += float(entry.get("earned", 0.0)) + float(entry.get("bounty", 0.0))
		bucket.spent += float(entry.get("spent", 0.0))
		bucket.cost_time += Genome.cost(entry.genome) * t
	if by_role.empty():
		return
	print("[%s] EVO REPORT   role economy:" % _clock())
	var keys: Array = by_role.keys()
	keys.sort()
	for role in keys:
		var b: Dictionary = by_role[role]
		var hours: float = b.time / 3600.0
		if hours <= 0.0:
			continue
		var surv: float = 100.0 * float(b.lives - b.deaths) / float(max(b.lives, 1))
		var avg_cost: float = b.cost_time / b.time
		var gross_wph: float = b.earned / hours
		var op_net_wph: float = (b.earned - b.spent) / hours
		var roi_h: float = op_net_wph / avg_cost if avg_cost > 0.0 else 0.0
		var payback: String = "%.1fh" % (avg_cost / op_net_wph) if op_net_wph > 0.0 else "never"
		print("[%s] EVO REPORT     %-16s n=%d surv=%.0f%% cost=%.0f gross=%+.0f/h op_net=%+.0f/h (%.2fx/h, payback %s)" % [
			_clock(), role, b.lives, surv, avg_cost, gross_wph, op_net_wph, roi_h, payback])


func _fitter_first(a: Array, b: Array) -> bool:
	return a[0] > b[0]
