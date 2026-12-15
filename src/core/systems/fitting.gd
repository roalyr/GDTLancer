# Fitting: the home station's store and refitting. It sells, at the station's prices (Market, with
# the player's standing with its faction), the part catalogue (PartCatalog: three of every kind,
# light, medium, heavy; bought into the home storage, fitted from there, sold back for half) and the
# archetypes' hulls (the current one is traded in for half its price). Every refit is applied to the
# ship at once (stats, mass, tools) and repairs it.
# Cargo is the one trade at every station, by the rules NPC traders trade by: docking never sells
# the hold, the player does, a unit or all at once, at the station's price for it
# (Market.commodity_sale_price: what it buys, its markup and the player's standing with its
# faction), salvage included; and buys what the station makes (Havens.sells: cargo_stock) at its
# price for it (Market.commodity_buy_price). A station that makes nothing sells no cargo.
# Returns "" on success or a message saying why not.

extends Reference

const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const HomePort = preload("res://src/core/systems/home_port.gd")
const Market = preload("res://src/core/systems/market.gd")
const PartCatalog = preload("res://src/core/systems/part_catalog.gd")
const Wages = preload("res://src/core/systems/wages.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const Standing = preload("res://src/core/systems/standing.gd")


static func is_home_storage_available() -> bool:
	return HomePort.is_home(GameState.player_docked_at)


static func is_available() -> bool:
	var loc: String = GameState.player_docked_at
	if HomePort.is_home(loc) or Havens.offers(loc, "shipyard"):
		return true
	var faction: String = Havens.faction_of(loc)
	return faction != "" and Standing.of(faction) >= Constants.STANDING_FRIENDLY


# Docked anywhere: the hold can be sold.
static func can_sell_cargo() -> bool:
	return GameState.player_docked_at != ""


# The faction of the station docked at ("" for none).
static func docked_faction() -> String:
	var tree = Engine.get_main_loop()
	if tree is SceneTree:
		for station in tree.get_nodes_in_group("dockable_station"):
			if station.get("location_id") == GameState.player_docked_at:
				return str(station.get("faction")) if station.get("faction") != null else ""
	return ""


# Parts the home station sells: the catalogue, nothing else.
static func catalog() -> Array:
	var ids: Array = []
	for part_id in PartCatalog.ids():
		if TemplateDatabase.get_template(part_id) != null:
			ids.append(part_id)
	ids.sort()
	return ids


static func _is_xenohive_ship(preset_id: String) -> bool:
	if preset_id.begins_with("preset_ship_archetype_xeno_"):
		return true
	var model: String = preset_id.trim_prefix("preset_ship_archetype_")
	for faction in TemplateDatabase.factions:
		var spec = TemplateDatabase.factions[faction]
		if not (spec is Dictionary):
			continue
		if bool(spec.get("alien_hud_color", false)) or str(faction) == Constants.XENOHIVE_FACTION:
			if model in FactionRoster.flown(spec) + FactionRoster.subcapital_archetypes(spec):
				return true
	return false


# Ships the station sells: at any shipyard (including HomePort), only the hulls flown by that
# station's faction. Xenohive hulls are never sold. Drafts are evolution's, not for sale.
static func ship_catalog() -> Array:
	var ids: Array = []
	var loc: String = GameState.player_docked_at
	var allowed := {}
	var unrestricted := false
	if Havens.offers(loc, "shipyard") or is_available() and not (loc == "" or (HomePort.is_home(loc) and Havens.spec(loc).empty())):
		var faction: String = Havens.faction_of(loc)
		if faction == "" or faction == Constants.XENOHIVE_FACTION:
			return ids
		var spec: Dictionary = TemplateDatabase.factions.get(faction, {})
		for name in FactionRoster.flown(spec) + FactionRoster.subcapital_archetypes(spec):
			allowed["preset_ship_archetype_" + str(name)] = true
		if allowed.empty():
			return ids
	elif loc == "" or (HomePort.is_home(loc) and Havens.spec(loc).empty()):
		unrestricted = true
	else:
		return ids
	for preset_id in TemplateDatabase.presets:
		if TemplateDatabase.presets[preset_id] is ShipTemplate and str(preset_id).begins_with("preset_ship_archetype_"):
			if _is_xenohive_ship(str(preset_id)):
				continue
			if unrestricted or allowed.has(preset_id):
				ids.append(preset_id)
	ids.sort()
	return ids


# Commodities the station docked at sells: what it makes (Havens.sells), as NPC traders buy there.
static func cargo_stock() -> Array:
	var ids: Array = []
	for commodity_id in Havens.sells(GameState.player_docked_at):
		if TemplateDatabase.assets_commodities.has(commodity_id):
			ids.append(commodity_id)
	ids.sort()
	return ids


# What one unit of `commodity_id` costs at the station docked at (0: it does not sell it).
static func cargo_price(commodity_id: String) -> int:
	return Market.commodity_buy_price(commodity_id, GameState.player_docked_at, docked_faction())


# What the docked (or home) station charges for a part or a hull (the player's standing with its faction counts).
static func price(part_id: String) -> int:
	var loc: String = GameState.player_docked_at if GameState.player_docked_at != "" else GameState.home_location_id
	var faction: String = docked_faction() if GameState.player_docked_at != "" else ""
	if faction == "":
		faction = Havens.faction_of(loc)
	return Market.price(_value(part_id), loc, faction)


# What it pays for a part or a traded-in hull.
static func sale_price(part_id: String) -> int:
	var loc: String = GameState.player_docked_at if GameState.player_docked_at != "" else GameState.home_location_id
	var faction: String = docked_faction() if GameState.player_docked_at != "" else ""
	if faction == "":
		faction = Havens.faction_of(loc)
	return Market.part_sale_price(_value(part_id), loc, faction)


# What the station docked at pays for a unit of cargo (0: it does not buy it).
static func cargo_sale_price(commodity_id: String) -> int:
	return Market.commodity_sale_price(commodity_id, GameState.player_docked_at, docked_faction())


static func _value(part_id: String) -> float:
	var part = TemplateDatabase.get_template(part_id)
	return float(part.base_value) if part != null and "base_value" in part else 0.0


static func part_name(part_id: String) -> String:
	var part = TemplateDatabase.get_template(part_id)
	if part is UtilityToolTemplate:
		return Strings.name_of(part.tool_name)
	if part is ModuleTemplate:
		return Strings.name_of(part.module_name)
	if part is ShipTemplate:
		return Strings.name_of(part.ship_model_name)
	if part is CommodityTemplate:
		return Strings.name_of(part.commodity_name) if "commodity_name" in part else part_id
	return part_id


static func buy(part_id: String) -> String:
	if not is_available():
		return Strings.t("fit.err.home_to_buy")
	var cost: int = price(part_id)
	if cost <= 0 or not part_id in catalog():
		return Strings.t("fit.err.not_for_sale")
	if GameState.player_bank < cost:
		return Strings.t("fit.err.not_enough", [cost])
	GameState.player_bank -= cost
	_add_to_storage(part_id, 1)
	EventBus.emit_signal("player_traded", "part")
	return ""


# What a new hull costs here: its price less half the current hull's (negative: a refund).
static func ship_cost(ship_id: String) -> int:
	return price(ship_id) - sale_price(GameState.player_ship_template_id)


# Swaps the player's hull for another. The fitted parts go to storage, the new hull comes with its
# own default fit (a preset's bare), repaired and docked here (and, as on any docking at home, its
# hold is banked).
static func buy_ship(ship_id: String) -> String:
	if not is_available():
		return Strings.t("fit.err.home_to_change_ship")
	if not (TemplateDatabase.get_template(ship_id) is ShipTemplate and ship_id in ship_catalog()):
		return Strings.t("fit.err.not_for_sale")
	if ship_id == GameState.player_ship_template_id:
		return Strings.t("fit.err.already_flying")
	var hull = TemplateDatabase.get_template(ship_id)
	var new_fit: Dictionary = ShipFit.empty_fit(hull) if TemplateDatabase.presets.has(ship_id) else {}
	var new_cap: int = int(ShipFit.compute_stats(hull, new_fit).get("cargo_capacity", 0))
	var cargo_used: int = 0
	for cid in GameState.player_cargo:
		cargo_used += int(GameState.player_cargo[cid])
	if cargo_used > new_cap:
		return Strings.t("fit.err.cargo_too_full")
	var cost: int = ship_cost(ship_id)
	if GameState.player_bank < cost:
		return Strings.t("fit.err.not_enough", [cost])
	var spawner = GlobalRefs.agent_spawner
	if not is_instance_valid(spawner) or not spawner.has_method("replace_player"):
		return Strings.t("fit.err.cannot_change_ship")
	GameState.player_bank -= cost
	for kind in ["tools", "modules"]:
		for part_id in GameState.player_fit.get(kind, []):
			if str(part_id) != "":
				_add_to_storage(str(part_id), 1)
	GameState.player_ship_template_id = ship_id
	GameState.player_fit = new_fit  # Bare, or the hull's default fit
	GameState.player_hull = -1.0  # Full
	GameState.player_hull_scars = []  # A new hull is unmarked
	spawner.replace_player()
	EventBus.emit_signal("player_traded", "ship")
	return ""


# One unit of a commodity into the hold, at the station's price.
static func buy_cargo(ship_body: Node, commodity_id: String) -> String:
	if not can_sell_cargo():
		return Strings.t("fit.err.dock_to_trade")
	var cost: int = cargo_price(commodity_id)
	if cost <= 0 or not commodity_id in cargo_stock():
		return Strings.t("fit.err.not_sold_here")
	if GameState.player_bank < cost:
		return Strings.t("fit.err.not_enough", [cost])
	if ship_body.add_cargo(commodity_id, 1) <= 0:
		return Strings.t("fit.err.hold_full")
	GameState.player_bank -= cost
	EventBus.emit_signal("player_traded", "cargo")
	return ""


# `units` of a commodity from the hold (-1: all of it), at the station's cargo price.
static func sell_cargo(ship_body: Node, commodity_id: String, units: int = 1) -> String:
	if not can_sell_cargo():
		return Strings.t("fit.err.dock_to_sell")
	var price: int = cargo_sale_price(commodity_id)
	if price <= 0:
		return Strings.t("fit.err.not_bought_here")
	var held: int = int(ship_body.cargo.get(commodity_id, 0))
	var taken: int = ship_body.remove_cargo(commodity_id, held if units < 0 else int(min(units, held))) if held > 0 else 0
	if taken <= 0:
		return Strings.t("fit.err.none_in_hold")
	GameState.player_bank += taken * price
	Wages.pay_player_escorts(ship_body, taken * price)
	EventBus.emit_signal("player_traded", "cargo")
	return ""


# The whole hold but the fuel, as the station buys it (Market.sell_hold). Returns {"banked", "units"}.
static func sell_hold(ship_body: Node) -> Dictionary:
	if not can_sell_cargo():
		return {"banked": 0, "units": 0}
	var sold: Dictionary = Market.sell_hold(ship_body, GameState.player_docked_at, docked_faction())
	Wages.pay_player_escorts(ship_body, int(sold.get("banked", 0)))
	if int(sold.get("units", 0)) > 0:
		EventBus.emit_signal("player_traded", "cargo")
	return sold


static func sell(part_id: String) -> String:
	if not is_available():
		return Strings.t("fit.err.home_to_sell")
	if int(GameState.player_storage.get(part_id, 0)) <= 0:
		return Strings.t("fit.err.not_in_storage")
	_add_to_storage(part_id, -1)
	GameState.player_bank += sale_price(part_id)
	EventBus.emit_signal("player_traded", "part")
	return ""


# Fits a stored part into the first free slot that takes it.
static func fit_part(ship_body: Node, part_id: String) -> String:
	if not is_available():
		return Strings.t("fit.err.home_to_refit")
	if int(GameState.player_storage.get(part_id, 0)) <= 0:
		return Strings.t("fit.err.not_in_storage")
	var ship = ship_body.ship_template
	var fit: Dictionary = ship_body.fit.duplicate(true)
	var part = TemplateDatabase.get_template(part_id)
	if part is UtilityToolTemplate:
		var slot: int = ShipFit.free_tool_slot(ship, fit, part_id)
		if slot < 0:
			return Strings.t("fit.err.no_tool_slot", [Strings.t("size." + str(part.mount_size))])
		fit.tools[slot] = part_id
	elif part is ModuleTemplate:
		if not ShipFit.module_fits_slot(part, ShipFit.module_slot_size(ship)):
			return Strings.t("fit.err.too_big", [Strings.t("size." + str(ShipFit.module_slot_size(ship)))])
		var slot: int = ShipFit.free_module_slot(fit)
		if slot < 0:
			return Strings.t("fit.err.no_module_slot")
		fit.modules[slot] = part_id
	else:
		return Strings.t("fit.err.unknown_part")
	_add_to_storage(part_id, -1)
	_apply(ship_body, fit)
	return ""


# kind is "tools" or "modules".
static func unfit(ship_body: Node, kind: String, slot: int) -> String:
	if not is_available():
		return Strings.t("fit.err.home_to_refit")
	var fit: Dictionary = ship_body.fit.duplicate(true)
	if slot < 0 or slot >= fit[kind].size() or fit[kind][slot] == "":
		return Strings.t("fit.err.slot_empty")
	var next_fit: Dictionary = fit.duplicate(true)
	next_fit[kind][slot] = ""
	var next_stats: Dictionary = ShipFit.compute_stats(ship_body.ship_template, next_fit)
	if ship_body.has_method("cargo_units") and ship_body.cargo_units() > float(next_stats.cargo_capacity):
		return Strings.t("fit.err.cargo_wont_fit")
	_add_to_storage(fit[kind][slot], 1)
	_apply(ship_body, next_fit)
	return ""


static func _apply(ship_body: Node, fit: Dictionary) -> void:
	ship_body.apply_fit(fit)
	var loc: String = GameState.player_docked_at if GameState.player_docked_at != "" else GameState.home_location_id
	HomePort.service(ship_body, loc)


static func _add_to_storage(part_id: String, units: int) -> void:
	var count: int = int(GameState.player_storage.get(part_id, 0)) + units
	if count > 0:
		GameState.player_storage[part_id] = count
	else:
		GameState.player_storage.erase(part_id)
