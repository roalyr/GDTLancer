# AssetSystem: ship template lookup for the player and NPCs.

extends Node
class_name AssetSystem


func _ready():
	GlobalRefs.set_asset_system(self)


func get_ship_template(ship_template_id: String) -> ShipTemplate:
	if ship_template_id == "":
		return null
	if TemplateDatabase.assets_ships.has(ship_template_id):
		return TemplateDatabase.assets_ships[ship_template_id]
	var other = TemplateDatabase.presets.get(ship_template_id, TemplateDatabase.evolved.get(ship_template_id))
	if other is ShipTemplate:
		return other
	var at_pos: int = ship_template_id.find("@")
	if at_pos > 0:
		var base_id: String = ship_template_id.substr(0, at_pos)
		var faction_id: String = ship_template_id.substr(at_pos + 1)
		var base_tmpl = get_ship_template(base_id)
		if base_tmpl is ShipTemplate:
			var own = base_tmpl.duplicate()
			own.template_id = ship_template_id
			var spec: Dictionary = TemplateDatabase.factions.get(faction_id, {})
			var is_placeholder: bool = own.ship_scene == null or own.ship_scene.resource_path.begins_with(Constants.PLACEHOLDER_HULLS_DIR)
			if str(spec.get("ship_scene", "")) != "" and is_placeholder:
				own.ship_scene = load(spec.ship_scene)
			TemplateDatabase.register_evolved(own)
			return own
	return null


func get_player_ship_template() -> ShipTemplate:
	return get_ship_template(GameState.player_ship_template_id)
