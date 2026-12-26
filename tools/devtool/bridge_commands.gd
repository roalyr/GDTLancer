# BridgeCommands: what the development tool (tools/dev.py) asks of Godot, one method per command,
# each taking and returning plain data (JSON-safe; values with no JSON form travel as
# {"$": type, "text": var2str(value)}, Colors and Vector3s also as "v": [...]). bridge.gd runs these
# over stdin/stdout; the tests call them directly. Godot reads and writes every file, so what the
# tool saves is what the editor would.
# Resources: ping, schema, read, write, create (fields: a script's exported variables; a
# ShaderMaterial's shader and shader parameters; a theme's entries, a font's or a style's own). Scenes: scene_nodes, scene_write, scene_add,
# scene_remove (nodes and their fields, translation included), world_scene, scene_instance,
# sector_map; sectors and bodies as files: layout_new, sector_new, sector_clone, body_new, body_remove. Views: archetypes,
# factions, parts, economy, galaxy, look. Checks: validate, models, sound_slots, check_script. user_dir.

extends Reference

const Validator = preload("res://src/core/validation/content_validator.gd")
const FactionRoster = preload("res://src/core/systems/faction_roster.gd")
const ModelCheck = preload("res://src/scenes/game_world/models/model_check.gd")
const SoundBank = preload("res://src/core/sound/sound_bank.gd")
const TscnText = preload("res://tools/devtool/tscn_text.gd")
const PartCatalog = preload("res://src/core/systems/part_catalog.gd")
const SectorMaker = preload("res://tools/devtool/sector_maker.gd")
const ShipFit = preload("res://src/core/systems/ship_fit.gd")
const Havens = preload("res://src/core/systems/havens.gd")
const SectorEconomy = preload("res://src/core/validation/sector_economy.gd")
const EDITABLE = PROPERTY_USAGE_SCRIPT_VARIABLE | PROPERTY_USAGE_EDITOR
const SHADER_PARAM = "shader_param/"
const TRANSLATION = "translation"
const ROTATION = "rotation_degrees"  # As the Godot inspector shows it: degrees about x, y, z
const ROTATION_FIELD = {"name": ROTATION, "type": "Vector3", "hint": 0, "hint_name": "", "hint_string": "",
	"default": {"$": "Vector3", "v": [0.0, 0.0, 0.0]}, "comment": "Its turn, degrees about x, y, z (as the Godot editor's rotation)"}
const MAIN_SCENE = "res://scenes/levels/game_world/main_game_scene.tscn"
const MUSIC_NODE = "AmbientMusic"
const PART_DIRS = {"parts": Constants.PARTS_DIR, "commodities": Constants.COMMODITIES_DIR}  # The part catalogue (PartCatalog) and the goods
const SHADERS_DIR = "res://assets/art/shaders/"
const SOUND_KIND_NOTES = {"world": "Heard where it happens", "loop": "A loop a ship carries while it applies (import it with Loop on)",
	"ui": "Heard as it is, wherever the player is", "ambient": "Heard as it is, a loop while it lasts (import it with Loop on)"}  # SoundBank.SLOTS kinds, before each slot's own note
const PATTERNS_DIR = "res://assets/art/textures/paint_patterns/"
const LOOK_USAGE = PROPERTY_USAGE_STORAGE | PROPERTY_USAGE_EDITOR  # A theme's, a font's or a style's saved fields
const LOOK_NOTES = {  # Notes on the UI theme's fonts' and styles' fields: a name, or a prefix ending in _
	"size": "Letter height, px", "use_filter": "Smooth the letters when scaled", "use_mipmaps": "Smooth the letters when drawn small",
	"outline_size": "Outline around the letters, px", "outline_color": "The outline's colour", "extra_spacing_": "Space added, px",
	"font_data": "The typeface (a .ttf or .otf)",
	"bg_color": "The fill", "draw_center": "Fill drawn (off: the border alone)", "content_margin_": "Space inside before the contents, px (-1: none; a plain Panel ignores it)",
	"border_width_": "Border, px", "border_color": "The border's colour", "border_blend": "Border fades into the fill",
	"corner_radius_": "Corner rounding, px", "corner_detail": "Segments per rounded corner", "expand_margin_": "Drawn this far outside, px",
	"shadow_": "Drop shadow", "anti_aliasing": "Smooth edges", "skew": "Slant (x, y)",
	"default_font": "The font of anything with no font of its own",
}
const HINT_NAMES = {
	PROPERTY_HINT_NONE: "", PROPERTY_HINT_RANGE: "range", PROPERTY_HINT_EXP_RANGE: "range", PROPERTY_HINT_ENUM: "enum",
	PROPERTY_HINT_FLAGS: "flags", PROPERTY_HINT_FILE: "file", PROPERTY_HINT_DIR: "dir", PROPERTY_HINT_GLOBAL_FILE: "file",
	PROPERTY_HINT_RESOURCE_TYPE: "resource", PROPERTY_HINT_MULTILINE_TEXT: "multiline", PROPERTY_HINT_COLOR_NO_ALPHA: "color_no_alpha",
}
const TYPE_NAMES = {
	TYPE_NIL: "Nil", TYPE_BOOL: "bool", TYPE_INT: "int", TYPE_REAL: "float", TYPE_STRING: "String",
	TYPE_VECTOR2: "Vector2", TYPE_RECT2: "Rect2", TYPE_VECTOR3: "Vector3", TYPE_TRANSFORM2D: "Transform2D",
	TYPE_PLANE: "Plane", TYPE_QUAT: "Quat", TYPE_AABB: "AABB", TYPE_BASIS: "Basis", TYPE_TRANSFORM: "Transform",
	TYPE_COLOR: "Color", TYPE_NODE_PATH: "NodePath", TYPE_RID: "RID", TYPE_OBJECT: "Object",
	TYPE_DICTIONARY: "Dictionary", TYPE_ARRAY: "Array", TYPE_RAW_ARRAY: "PoolByteArray",
	TYPE_INT_ARRAY: "PoolIntArray", TYPE_REAL_ARRAY: "PoolRealArray", TYPE_STRING_ARRAY: "PoolStringArray",
	TYPE_VECTOR2_ARRAY: "PoolVector2Array", TYPE_VECTOR3_ARRAY: "PoolVector3Array", TYPE_COLOR_ARRAY: "PoolColorArray",
}
const SCENE_ASSETS = "SceneAssets"  # Where a sector scene keeps what it places (bodies, belts, its layout)
const SectorLayoutScript = preload("res://src/scenes/game_world/sector_layout/sector_layout.gd")


# Runs `command` with `args`: {"ok": true, "result": ...} or {"ok": false, "error": text}.
func handle(command: String, args: Dictionary) -> Dictionary:
	if not has_method("cmd_" + command):
		return {"ok": false, "error": "No command '%s'" % command}
	var result = call("cmd_" + command, args)
	if result is Dictionary and result.has("error"):
		return {"ok": false, "error": result.error}
	return {"ok": true, "result": result}


func cmd_ping(_args: Dictionary) -> Dictionary:
	return {"godot": Engine.get_version_info().string}


# --- Resources ---

# The editable fields of the resource at `path` (or of the script at `script`), in order:
# [{name, type, hint, hint_name, hint_string, default, comment}].
func cmd_schema(args: Dictionary):
	var target = null
	if str(args.get("script", "")) != "":
		var script = load(str(args.script))
		target = script.new() if script is Script else null
	else:
		target = _fresh(str(args.get("path", "")))
	if target == null:
		return {"error": "Nothing to describe at %s" % args}
	var script: Script = target.get_script()
	var out := {"script": script.resource_path if script != null else "", "class": _class_of(target), "fields": fields_of(target)}
	if target is Node:
		target.free()
	return out


# The resource at `path`: its class and field values.
func cmd_read(args: Dictionary):
	var resource = _fresh(str(args.get("path", "")))
	if resource == null:
		return {"error": "Cannot load %s" % args.get("path", "")}
	var script: Script = resource.get_script()
	return {"path": str(args.path), "class": _class_of(resource), "script": script.resource_path if script != null else "",
		"values": values_of(resource)}


# Sets `values` on the resource at `path` and saves it; then its rules (ContentValidator.for_file):
# {"problems": [...], "new": [...]} (new: not there before the save).
func cmd_write(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var resource = _fresh(path)
	if resource == null:
		return {"error": "Cannot load %s" % path}
	var before: Array = _texts(Validator.for_file(path))
	var error: String = set_values(resource, args.get("values", {}))
	if error != "":
		return {"error": error}
	if ResourceSaver.save(path, resource) != OK:
		return {"error": "Saving %s failed" % path}
	return _checked(path, before)


# A new resource at `path` (never over a file): of `script`, or a copy of `copy_from`; with `values`.
func cmd_create(args: Dictionary):
	var path: String = str(args.get("path", ""))
	if path == "" or File.new().file_exists(path):
		return {"error": "%s exists already (or no path)" % path}
	var resource: Resource = null
	if str(args.get("copy_from", "")) != "":
		var source = _fresh(str(args.copy_from))
		resource = source.duplicate() if source != null else null
	elif str(args.get("script", "")) != "":
		var script = load(str(args.script))
		resource = script.new() if script is Script else null
	if resource == null:
		return {"error": "Nothing to make %s from" % path}
	var error: String = set_values(resource, args.get("values", {}))
	if error != "":
		return {"error": error}
	Directory.new().make_dir_recursive(path.get_base_dir())
	if ResourceSaver.save(path, resource) != OK:
		return {"error": "Saving %s failed" % path}
	return _checked(path, [])


# --- Scenes ---

# Every node of the scene at `path` (its own, not those of scenes placed in it):
# [{node, name, parent, type, script, fields, values}]; node is its path from the root (".").
func cmd_scene_nodes(args: Dictionary):
	var root: Node = _edit_instance(str(args.get("path", "")))
	if root == null:
		return {"error": "Cannot open %s" % args.get("path", "")}
	var out: Array = []
	for node in _own_nodes(root):
		var script: Script = node.get_script()
		out.append({
			"node": str(root.get_path_to(node)), "name": node.name,
			"parent": str(root.get_path_to(node.get_parent())) if node != root else "",
			"type": node.get_class(), "script": script.resource_path if script != null else "",
			"fields": fields_of(node), "values": values_of(node),
		})
	root.free()
	return out


# Sets `values` on node `node` of the scene at `path` and saves the scene; then its rules. Only
# the lines of the values that changed change (TscnText).
func cmd_scene_write(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var root: Node = _edit_instance(path)
	if root == null:
		return {"error": "Cannot open %s" % path}
	var node_path: String = str(args.get("node", ""))
	var node: Node = root.get_node_or_null(node_path)
	var old_text: String = _read_text(path)
	var doc = TscnText.new(old_text)
	if node == null or doc.find_node(node_path) == null:
		return _freed(root, {"error": "%s has no node of its own at %s" % [path, node_path]})
	var before: Array = _texts(Validator.for_file(path))
	var error: String = _set_in_text(doc, node_path, node, args.get("values", {}))
	root.free()
	if error != "":
		return {"error": error}
	return _save_text_checked(path, old_text, doc.text(), before)


# A new node `name` under `parent` of the scene at `path`: a `type` (default Position3D) with
# `script` (a res:// path, or none), its fields set to `values`. A taken name gets a number.
# Returns its path as "node".
func cmd_scene_add(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var old_text: String = _read_text(path)
	if old_text == "":
		return {"error": "Cannot open %s" % path}
	var doc = TscnText.new(old_text)
	var parent: String = str(args.get("parent", "."))
	if parent != "." and doc.find_node(parent) == null:
		return {"error": "%s has no node %s" % [path, parent]}
	var type: String = str(args.get("type", "Position3D"))
	var probe = ClassDB.instance(type)
	if not probe is Node:
		return {"error": "No node type %s" % type}
	var script_path: String = str(args.get("script", ""))
	if script_path != "":
		probe.set_script(load(script_path))
	var added: String = doc.add_node(parent, str(args.get("name", "Marker")), type, doc.ext_id(script_path, "Script") if script_path != "" else -1)
	var before: Array = _texts(Validator.for_file(path))
	var error: String = _set_in_text(doc, added, probe, args.get("values", {}))
	probe.free()
	if error != "":
		return {"error": error}
	var result = _save_text_checked(path, old_text, doc.text(), before)
	if result is Dictionary and not result.has("error"):
		result["node"] = added
	return result


# Removes node `node` (and what is under it) from the scene at `path`.
func cmd_scene_remove(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var old_text: String = _read_text(path)
	var doc = TscnText.new(old_text)
	var node_path: String = str(args.get("node", ""))
	if node_path in ["", "."] or not doc.remove_node(node_path):
		return {"error": "%s: no node %s to remove" % [path, node_path]}
	doc.drop_unused_resources()
	return _save_text_checked(path, old_text, doc.text(), _texts(Validator.for_file(path)))


# Renames node `node` in the scene at `path` to `name` (updating any child parent paths).
func cmd_scene_rename(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var node_path: String = str(args.get("node", ""))
	var new_name: String = str(args.get("name", "")).strip_edges()
	var old_text: String = _read_text(path)
	if old_text == "":
		return {"error": "Cannot open %s" % path}
	var doc = TscnText.new(old_text)
	var renamed: String = doc.rename_node(node_path, new_name)
	if renamed == "":
		return {"error": "Cannot rename %s to '%s' (empty, invalid, or name already taken)" % [node_path, new_name]}
	var result = _save_text_checked(path, old_text, doc.text(), _texts(Validator.for_file(path)))
	if result is Dictionary and not result.has("error"):
		result["node"] = renamed
	return result


# Previews compiled stats for a PartDesign (without writing to disk).
func cmd_part_preview(args: Dictionary):
	var PartDesignScript = load("res://schema/part_design.gd")
	var design = PartDesignScript.new()
	if str(args.get("path", "")) != "" and ResourceLoader.exists(str(args.path)):
		var loaded = _fresh(str(args.path))
		if loaded != null and loaded.get_script() == PartDesignScript:
			design = loaded.duplicate()
	if args.has("kind"):
		design.kind = str(args.kind)
	if args.has("variant_type"):
		design.variant_type = int(args.variant_type)
	if args.has("law_genes") and args.law_genes is Dictionary:
		var genes := {}
		for k in args.law_genes:
			genes[str(k)] = float(args.law_genes[k])
		design.law_genes = genes
	if args.has("overrides") and args.overrides is Dictionary:
		design.overrides = decode(args.overrides)
	var compiled = design.compile()
	if compiled == null:
		return {"error": "Could not compile part preview"}
	var out := {
		"id": str(compiled.template_id),
		"kind": str(design.kind),
		"variant_type": int(design.variant_type),
		"mass": float(compiled.get("mass")) if compiled.get("mass") != null else 0.0,
		"base_value": int(compiled.get("base_value")) if compiled.get("base_value") != null else 0,
		"internal": bool(compiled.get("internal")) if compiled.get("internal") != null else false,
	}
	if compiled is UtilityToolTemplate:
		out.merge({
			"name": compiled.tool_name,
			"mount_size": compiled.mount_size,
			"damage": float(compiled.damage),
			"cycle_time": float(compiled.cycle_time),
			"dps": _tool_dps(compiled),
			"optimal_range": float(compiled.optimal_range),
			"power_per_cycle": float(compiled.power_per_cycle),
			"ammo": int(compiled.ammo),
		})
	elif compiled is ModuleTemplate:
		out.merge({
			"name": compiled.module_name,
			"stat_modifiers": encode(compiled.stat_modifiers),
			"lance": encode(compiled.lance),
		})
	return out


# Moves node `node` (and what is under it) up (direction < 0) or down (direction > 0) among its
# siblings in the scene at `path`. With `placed_only`, only placed sector-scene items reorder.
func cmd_scene_move(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var node_path: String = str(args.get("node", ""))
	var direction: int = int(args.get("direction", 0))
	var placed_only: bool = bool(args.get("placed_only", false))
	var old_text: String = _read_text(path)
	if old_text == "":
		return {"error": "Cannot open %s" % path}
	var only_siblings: Array = []
	if placed_only:
		var root: Node = _edit_instance(path)
		if root == null:
			return {"error": "Cannot open %s" % path}
		for item in _placed_things(root):
			only_siblings.append(item.node)
		root.free()
	var doc = TscnText.new(old_text)
	if not doc.move_node(node_path, direction, only_siblings):
		return {"moved": false, "problems": [], "node": node_path}
	var result = _save_text_checked(path, old_text, doc.text(), _texts(Validator.for_file(path)))
	if result is Dictionary and not result.has("error"):
		result["moved"] = true
		result["node"] = node_path
	return result


# The things a sector scene places (SceneAssets' children but the layout): each {node, name,
# parent, kind ("star", "planet", "moon", "belt", "object"), scene (the scene it instances, "" none),
# x, y, z (m), radius (a body's size, a belt's reach; m), fields, values (its place only: what it is
# made of is its own scene's, for the Godot editor)}.
func cmd_world_scene(args: Dictionary):
	var root: Node = _edit_instance(str(args.get("path", "")))
	if root == null:
		return {"error": "Cannot open %s" % args.get("path", "")}
	var out: Array = _placed_things(root)
	root.free()
	return out


static func _placed_things(root: Node) -> Array:
	var out: Array = []
	var assets: Node = root.get_node_or_null(SCENE_ASSETS)
	if assets == null:
		return out
	for node in assets.get_children():
		if not node is Spatial or node.owner != root or node.get_script() == SectorLayoutScript:
			continue
		var origin: Vector3 = _origin(node)
		var fields: Array = [fields_of(node)[0], ROTATION_FIELD]  # Its place and its turn
		out.append({"node": str(root.get_path_to(node)), "name": node.name, "parent": SCENE_ASSETS, "kind": _thing_kind(node),
			"scene": node.filename, "x": origin.x, "y": origin.y, "z": origin.z, "radius": _thing_radius(node),
			"fields": fields, "values": {TRANSLATION: encode(node.translation), ROTATION: encode(_degrees(node))}})
	return out


# A Spatial's rotation in degrees, without float dust (90 rather than 89.999992).
static func _degrees(node: Spatial) -> Vector3:
	var turn: Vector3 = node.rotation_degrees
	return Vector3(stepify(turn.x, 0.001), stepify(turn.y, 0.001), stepify(turn.z, 0.001))


static func _thing_kind(node: Node) -> String:
	if node.has_method("get_apparent_radius"):
		if node.get("is_star"):
			return "star"
		return "moon" if (node.name + node.filename).to_lower().find("moon") >= 0 else "planet"
	for child in node.get_children():
		if child.get_script() != null and child.get_script().resource_path.ends_with("asteroid.gd"):
			return "belt"
	return "object"


static func _thing_radius(node: Node) -> float:
	if node.has_method("get_apparent_radius"):
		var shape = node.get_node_or_null("CollisionShape")
		if shape != null and shape.shape is SphereShape:
			return shape.shape.radius * max(node.scale.x, max(node.scale.y, node.scale.z))
		return 0.0
	var reach := 0.0
	for child in node.get_children():
		if child is Spatial:
			reach = max(reach, (node.transform.basis.xform(child.transform.origin)).length())
	return reach


# A new instance of `scene` named `name` under `parent` (default SceneAssets) of the scene at
# `path`, at `values`' translation; then its rules. Returns its path as "node".
func cmd_scene_instance(args: Dictionary):
	var path: String = str(args.get("path", ""))
	var scene: String = str(args.get("scene", ""))
	var old_text: String = _read_text(path)
	if old_text == "":
		return {"error": "Cannot open %s" % path}
	if not ResourceLoader.exists(scene) or not load(scene) is PackedScene:
		return {"error": "No scene %s" % scene}
	var doc = TscnText.new(old_text)
	var parent: String = str(args.get("parent", SCENE_ASSETS))
	if doc.find_node(parent) == null:
		return {"error": "%s has no node %s" % [path, parent]}
	var added: String = doc.add_instance(parent, str(args.get("name", "Thing")), scene)
	var probe: Node = load(scene).instance()
	var before: Array = _texts(Validator.for_file(path))
	var values: Dictionary = args.get("values", {})
	var place := {}
	for key in [TRANSLATION, ROTATION]:
		if values.has(key):
			place[key] = values[key]
	var error: String = _set_in_text(doc, added, probe, place)
	probe.free()
	if error != "":
		return {"error": error}
	var result = _save_text_checked(path, old_text, doc.text(), before)
	if result is Dictionary and not result.has("error"):
		result["node"] = added
	return result


# Sectors and bodies as files (SectorMaker; named by SectorNames, so they keep the sector rules).
# Each takes `sector`; `dir` and `locations` (the sectors' and locations' folders) only in tests.
# The result is the checked sector scene's ({"path", "problems", "new"}) with what was made:
# "files" (written), "deleted", "node" (a new body's path in the sector scene).
#   layout_new  a layout for a sector with a scene and none (groups, an entry beacon)
#   sector_new  a new sector: folder, empty scene, layout, location
#   sector_clone  `sector` copied as `to`: bodies, scene, layout (its own haven ids), location (no connections)
#   body_new    `kind` (star, planet, moon, belt), a copy of the body scene `from`, named by the
#               rules (a moon of planet `of`, a belt's `word`), placed at `values`' translation
#   body_remove  the body `node` out of the sector scene, and its folder if it was the sector's
func cmd_layout_new(args: Dictionary):
	return _made(args, SectorMaker.new_layout(_sectors_dir(args), _locations_dir(args), str(args.get("sector", ""))))


func cmd_sector_new(args: Dictionary):
	return _made(args, SectorMaker.new_sector(_sectors_dir(args), _locations_dir(args), str(args.get("sector", ""))))


func cmd_sector_clone(args: Dictionary):
	var made: Dictionary = SectorMaker.clone_sector(_sectors_dir(args), _locations_dir(args), str(args.get("sector", "")), str(args.get("to", "")))
	return _made(args, made)


func cmd_body_new(args: Dictionary):
	var at = decode(args.get("values", {}).get(TRANSLATION, {"$": "Vector3", "v": [0, 0, 0]}))
	return _made(args, SectorMaker.new_body(_sectors_dir(args), str(args.get("sector", "")), str(args.get("kind", "")), str(args.get("from", "")),
		at if at is Vector3 else Vector3.ZERO, str(args.get("of", "")), str(args.get("word", ""))))


func cmd_body_remove(args: Dictionary):
	return _made(args, SectorMaker.remove_body(_sectors_dir(args), str(args.get("sector", "")), str(args.get("node", ""))))


static func _sectors_dir(args: Dictionary) -> String:
	return str(args.get("dir", Constants.SECTORS_SCENES_DIR))


static func _locations_dir(args: Dictionary) -> String:
	return str(args.get("locations", Validator.LOCATIONS_DIR))


func _made(_args: Dictionary, made: Dictionary):
	if made.has("error"):
		return made
	var result: Dictionary = _checked(made.scene, [])
	for key in made:
		if key != "scene":
			result[key] = made[key]
	return result


# A sector from above and from the side: the things its scene places (as world_scene, their node
# paths marked "@") and its layout's markers, each {name, kind, x, y, z, radius, node, faction,
# attached_to}: x, y, z in m, an attached marker's from its body; radius a marker's reach (0: none
# set); node a marker's path in its layout; faction its owner's ("" none). Beacons' kind is
# "beacon_marker" with "beacon" their own kind (patrol, field, landmark, entry); plus the play area.
func cmd_sector_map(args: Dictionary):
	var sector: String = str(args.get("sector", ""))
	var out: Array = []
	var bodies := {}
	var scene_root: Node = _edit_instance(Constants.SECTORS_SCENES_DIR.plus_file(sector).plus_file(sector + ".tscn"))
	if scene_root != null:
		for thing in _placed_things(scene_root):
			bodies[thing.node] = Vector3(thing.x, thing.y, thing.z)
			out.append({"name": thing.name, "kind": thing.kind, "x": thing.x, "y": thing.y, "z": thing.z, "radius": thing.radius,
				"node": "@" + thing.node, "faction": "", "attached_to": ""})
		scene_root.free()
	var layout_root: Node = _edit_instance(Validator.layout_files().get(sector, ""))
	if layout_root != null:
		if layout_root.get("play_radius") != null:
			out.append({"name": "play area", "kind": "play_area", "x": 0.0, "y": 0.0, "z": 0.0, "radius": float(layout_root.play_radius),
				"node": "", "faction": "", "attached_to": ""})
		for node in _own_nodes(layout_root):
			if node is Spatial and node.get_script() != null and node != layout_root:
				var origin: Vector3 = _origin(node)
				var attached: String = str(node.get("attached_to")) if node.get("attached_to") != null else ""
				if attached != "" and bodies.has(attached):
					origin += bodies[attached]
				var radius = node.get("radius")
				var faction = node.get("faction") if node.get("faction") != null else node.get("owner_faction")
				var item := {"name": node.name, "kind": node.get_script().resource_path.get_file().get_basename(), "x": origin.x, "y": origin.y,
					"z": origin.z, "radius": float(radius) if typeof(radius) in [TYPE_INT, TYPE_REAL] else 0.0,
					"node": str(layout_root.get_path_to(node)), "faction": str(faction) if faction != null else "", "attached_to": attached}
				if node.get("kind") != null and item.kind == "beacon_marker":
					item["beacon"] = str(node.kind)
					if item.radius == 0.0:
						item.radius = Constants.BEACON_TRAFFIC_RADIUS
				out.append(item)
		layout_root.free()
	return out


# --- Views ---

# Every archetype as the game flies it: {"ranges": EVO_BEHAVIOR_RANGES, "archetypes": [{name,
# pilot, ship (paths), role, temperament, traits, lives, fitness, skill, behavior, scene, length (m),
# value, hull, cargo, slots, mass (fitted, kg), top_speed, burst_speed (afterburner), accel (m/s2),
# power, regen, signature, gun_dps (weapons as an observer counts them; ToolController), parts:
# [{id, name, kind}], flown_by: [faction ids], character: {path, name, summary, genes, shares,
# add_parts, remove_parts, base_genes (the base's value of each tweaked gene), base_shares (likewise),
# base_origin} or {} without one (ShipDesign)}]}.
func cmd_archetypes(_args: Dictionary):
	var rosters := {}  # Archetype -> factions that fly it (regular mix + timed subcapitals via FactionRoster)
	for faction_path in Validator.faction_files().values():
		var faction = _fresh(faction_path)
		var spec: Dictionary = faction.to_spec()
		for name in FactionRoster.mix(spec):
			if not rosters.has(name):
				rosters[name] = []
			if not faction.template_id in rosters[name]:
				rosters[name].append(faction.template_id)
		for name in FactionRoster.subcapital_archetypes(spec):
			if not rosters.has(name):
				rosters[name] = []
			if not faction.template_id in rosters[name]:
				rosters[name].append(faction.template_id)
	var out: Array = []
	for name in Validator.archetype_names():
		var pilot_path: String = Validator._archetype_agent_path(name)
		var pilot = _fresh(pilot_path)
		var ship_path: String = Constants.ARCHETYPE_SHIPS_DIR.plus_file(pilot.ship_template_id + ".tres")
		var ship = _fresh(ship_path)
		if ship == null:
			out.append({"name": name, "pilot": pilot_path, "ship": ship_path, "error": "no ship"})
			continue
		for part_id in Array(ship.equipped_tools) + Array(ship.equipped_modules):
			var known = TemplateDatabase.get_template(part_id)
			var part = _part(part_id)
			if part != null and (known == null or known.resource_path == part.resource_path):
				TemplateDatabase.register_evolved(part)  # As the game finds them (Genome.preset_build); fresh from the file
		var stats: Dictionary = ShipFit.compute_stats(ship, ShipFit.default_fit(ship))
		var drag: float = max(stats.mass * Constants.LINEAR_DRAG, 0.001)
		var parts: Array = []
		var gun_dps := 0.0
		for part_id in Array(ship.equipped_tools) + Array(ship.equipped_modules):
			var part = _part(part_id)
			var part_name: String = part_id
			var kind := "?"
			if part is UtilityToolTemplate:
				part_name = part.tool_name
				kind = part.tool_type
				gun_dps += _tool_dps(part)
			elif part != null:
				part_name = str(part.get("module_name")) if part.get("module_name") != null else part_id
				kind = "module"
			parts.append({"id": part_id, "name": part_name, "kind": kind})
		out.append({
			"name": name, "pilot": pilot_path, "ship": ship_path,
			"model_name": ship.model_name, "hull_line": ship.hull_line, "hull_class": ship.hull_class,
			"weight_class": ship.weight_class, "default_role": ship.default_role,
			"role": pilot.role, "temperament": pilot.temperament, "traits": Array(pilot.traits),
			"lives": pilot.lives, "fitness": pilot.fitness, "skill": pilot.skill, "behavior": pilot.behavior,
			"scene": ship.ship_scene.resource_path if ship.ship_scene != null else "",
			"length": float(ship.model_scale) * Constants.SHIP_MODEL_LENGTH, "value": ship.base_value,
			"hull": stats.hull, "cargo": stats.cargo_capacity,
			"slots": [ship.tool_slots_small, ship.tool_slots_medium, ship.tool_slots_large, ship.module_slots],
			"mass": stats.mass, "top_speed": stats.linear_thrust / drag,
			"burst_speed": (stats.linear_thrust + stats.afterburner_thrust) / drag, "accel": stats.linear_thrust / max(stats.mass, 0.001),
			"power": stats.power_capacity, "regen": stats.power_regen, "signature": stats.signature,
			"gun_dps": gun_dps, "parts": parts, "flown_by": rosters.get(name, []), "character": _character(name),
		})
	return {"ranges": Constants.EVO_BEHAVIOR_RANGES, "archetypes": out}


# Every faction with what the generic form cannot show: {"factions": [{id, path, name, color,
# enemies, at_war (either side's list), pilot_shares, archetype_shares, mix (archetype -> share of its
# spawns: FactionRoster), flags..., paint (albedo of its hull material),
# havens: [{sector, layout, node, id, name, ships}]}], "archetypes": [names]}.
func cmd_factions(_args: Dictionary):
	var specs := {}
	var paths: Dictionary = Validator.faction_files()
	for id in paths:
		specs[id] = _fresh(paths[id])
	var havens := {}
	var layouts: Dictionary = Validator.layout_files()
	for sector in layouts:
		var root: Node = _edit_instance(layouts[sector])
		if root == null:
			continue
		for node in _own_nodes(root):
			if node.get_script() != null and node.get_script().resource_path.ends_with("haven_marker.gd"):
				if not havens.has(node.faction):
					havens[node.faction] = []
				havens[node.faction].append({"sector": sector, "layout": layouts[sector], "node": str(root.get_path_to(node)),
					"id": node.haven_id, "name": node.display_name, "ships": encode(node.ships)})
		root.free()
	var out: Array = []
	var ids: Array = specs.keys()
	ids.sort()
	for id in ids:
		var faction = specs[id]
		var at_war: Array = []
		var at_rival: Array = []
		for other in ids:
			if other != id and (other in faction.enemies or id in specs[other].enemies):
				at_war.append(other)
			if other != id and (other in faction.rivals or id in specs[other].rivals):
				at_rival.append(other)
		var paint = _fresh(faction.hull_material) if faction.hull_material != "" else null
		var entry: Dictionary = values_of(faction)
		var spec: Dictionary = faction.to_spec()
		if entry.get("archetype_shares", {}).empty():
			entry["archetype_shares"] = FactionRoster.archetype_shares(spec)
		entry["id"] = id
		entry["path"] = paths[id]
		entry["at_war"] = at_war
		entry["at_rival"] = at_rival
		entry["mix"] = FactionRoster.mix(spec)  # Archetype -> share of its havens' spawns
		entry["subcapital_archetypes"] = FactionRoster.subcapital_archetypes(spec)
		entry["variant_previews"] = _variant_previews(spec)
		entry["paint"] = encode(paint.get_shader_param("albedo")) if paint is ShaderMaterial else null
		entry["havens"] = havens.get(id, [])
		out.append(entry)
	return {"factions": out, "archetypes": Validator.archetype_names(), "neutral_havens": havens.get("", [])}


# Every weapon, module (the part catalogue, database/compiled/parts/: three of each kind) and
# commodity, with its numbers and where it is used: {"weapons": [...], "modules": [...],
# "commodities": [...], "starts": [{path, id, ship, location, bank, storage}]}.
# Each item: {id, path, name, origin ("catalogue" or "stock"), value, mass, used_by: [...], ...}.
func cmd_parts(_args: Dictionary):
	var used := {}
	var ship_paths: Array = Validator._files_in(Constants.ARCHETYPE_SHIPS_DIR, ".tres")
	for path in ship_paths:
		var ship = _fresh(path)
		if ship == null:
			continue
		var label: String = str(ship.template_id).trim_prefix("preset_ship_archetype_")
		for part_id in Array(ship.equipped_tools) + Array(ship.equipped_modules):
			_note_use(used, part_id, label)
		for commodity_id in ship.salvage_yield:
			_note_use(used, commodity_id, "salvage of " + label)
	var starts: Array = []
	for path in Validator._files_in(Constants.GAME_STARTS_DIR, ".tres"):
		var start = _fresh(path)
		for item_id in start.starting_storage:
			_note_use(used, item_id, "start " + start.template_id)
		starts.append({"path": path, "id": start.template_id, "ship": start.player_ship_template, "location": start.player_starting_location,
			"bank": start.starting_bank, "storage": encode(start.starting_storage)})
	var layouts: Dictionary = Validator.layout_files()
	for sector in layouts:
		var root: Node = _edit_instance(layouts[sector])
		if root == null:
			continue
		for node in _own_nodes(root):
			if node.get_script() != null and node.get_script().resource_path.ends_with("haven_marker.gd"):
				for commodity_id in node.buys:
					_note_use(used, commodity_id, "bought at " + node.haven_id)
				for commodity_id in node.sells:
					_note_use(used, commodity_id, "sold at " + node.haven_id)
		root.free()
	var out := {"weapons": [], "modules": [], "commodities": [], "starts": starts, "trade": _trade_routes()}
	var paths: Array = []
	for kind in PART_DIRS:
		for path in Validator._files_in(PART_DIRS[kind], ".tres"):
			paths.append([kind, path, "catalogue" if kind == "parts" else "stock"])
	for entry in paths:
		var item = _fresh(entry[1])
		if item == null:
			continue
		var row := {"id": item.template_id, "path": Validator.part_design_path(item.template_id) if entry[0] == "parts" else entry[1],
			"origin": entry[2], "value": item.get("base_value"), "used_by": used.get(item.template_id, [])}
		if item is UtilityToolTemplate:
			row.merge({"name": item.tool_name, "type": item.tool_type, "mount": item.mount_size, "internal": item.internal, "mass": item.mass, "damage": item.damage,
				"cycle": item.cycle_time, "dps": _tool_dps(item), "range": item.optimal_range, "ammo": item.ammo, "power": item.power_per_cycle})
			out.weapons.append(row)
		elif item is ModuleTemplate:
			row.merge({"name": item.module_name, "kind": item.module_kind, "internal": item.internal, "mass": item.mass, "effects": encode(item.stat_modifiers),
				"lance": not item.lance.empty()})
			out.modules.append(row)
		elif item is CommodityTemplate:
			row.merge({"name": item.commodity_name, "mass": item.unit_mass})
			out.commodities.append(row)
	return out


# How the game looks, as files: {"shaders": [{path, materials: [paths], scenes: [that name it]}], "paints": [{faction,
# kind ("hull"/"station"), material, albedo, pattern, strength}], "patterns": [{path, used_by}],
# "music": {scene, node, stream, fields, values}}.
func cmd_look(_args: Dictionary):
	var by_shader := {}
	var by_texture := {}
	for path in _files_under("res://assets/", ".tres"):
		var material = _fresh(path)
		if not material is ShaderMaterial or material.shader == null:
			continue
		var shader_path: String = material.shader.resource_path
		if not by_shader.has(shader_path):
			by_shader[shader_path] = []
		by_shader[shader_path].append(path)
		var texture = material.get_shader_param("detail_texture")
		if texture is Texture:
			if not by_texture.has(texture.resource_path):
				by_texture[texture.resource_path] = []
			by_texture[texture.resource_path].append(path)
	var scene_texts := {}
	for path in _files_under("res://scenes/", ".tscn") + _files_under("res://assets/", ".tscn"):
		scene_texts[path] = _read_text(path)
	var shaders: Array = []
	for path in Validator._files_in(SHADERS_DIR, ".gdshader"):
		var scenes: Array = []
		for scene in scene_texts:
			if scene_texts[scene].find('"%s"' % path) >= 0:
				scenes.append(scene)
		shaders.append({"path": path, "materials": by_shader.get(path, []), "scenes": scenes})
	var paints: Array = []
	var factions: Dictionary = Validator.faction_files()
	var ids: Array = factions.keys()
	ids.sort()
	for id in ids:
		var faction = _fresh(factions[id])
		for kind in ["hull", "station"]:
			var material_path: String = faction.get(kind + "_material")
			var material = _fresh(material_path) if material_path != "" else null
			var texture = material.get_shader_param("detail_texture") if material is ShaderMaterial else null
			paints.append({"faction": id, "kind": kind, "material": material_path,
				"albedo": encode(material.get_shader_param("albedo")) if material is ShaderMaterial else null,
				"pattern": texture.resource_path if texture is Texture else "",
				"strength": material.get_shader_param("detail_paint_strength") if material is ShaderMaterial else 0.0})
	var patterns: Array = []
	for path in Validator._files_in(PATTERNS_DIR, ".png"):
		patterns.append({"path": path, "used_by": by_texture.get(path, [])})
	var music := {"scene": MAIN_SCENE, "node": MUSIC_NODE}
	var root: Node = _edit_instance(MAIN_SCENE)
	if root != null:
		var player: Node = root.get_node_or_null(MUSIC_NODE)
		if player != null:
			music["stream"] = player.stream.resource_path if player.stream != null else ""
			music["fields"] = fields_of(player)
			music["values"] = values_of(player)
		root.free()
	return {"shaders": shaders, "paints": paints, "patterns": patterns, "music": music}


# Where Godot keeps user:// on this machine (evolution's save and logs are there).
func cmd_user_dir(_args: Dictionary):
	return {"path": OS.get_user_data_dir()}


# Every trade a haven offers: one row per commodity a haven sells and another haven of its sector
# buys, as the game prices them (Market, SectorEconomy) for a stranger (standing 0): {commodity,
# name, mass (kg a unit), sector, from, from_name, to, to_name, layout, node (the seller's marker),
# buy, sale (WP a unit with both markups at 0), worst, best (the margin with the markups against it
# and for it, Constants.PRICE_MARKUP_MAX), km (between the havens), factions (NPC factions welcome
# at both ends, Havens.welcome)}.
func _trade_routes() -> Array:
	var routes: Array = []
	var layouts: Dictionary = Validator.layout_files()
	for sector in layouts:
		routes += _sector_routes(sector, layouts[sector], _sector_havens(sector, layouts[sector]))
	return routes


func _sector_routes(sector: String, layout: String, havens: Array) -> Array:
	var factions := _faction_specs()
	var faction_ids: Array = factions.keys()
	faction_ids.sort()
	var goods: Dictionary = Validator.commodities()
	var out: Array = []
	for route in SectorEconomy.routes(havens, goods):
		var seller: Dictionary = havens[route.from]
		var buyer: Dictionary = havens[route.to]
		var welcome: Array = []
		for faction in faction_ids:
			if Havens.welcome_at(faction, seller.faction, factions) and Havens.welcome_at(faction, buyer.faction, factions):
				welcome.append(faction)
		var item: Dictionary = goods[route.commodity]
		route.merge({"name": item.name, "mass": item.mass, "sector": sector, "from": seller.id, "from_name": seller.name,
			"to": buyer.id, "to_name": buyer.name, "layout": layout, "node": seller.node, "km": seller.at.distance_to(buyer.at) / 1000.0,
			"factions": welcome}, true)
		out.append(route)
	return out


func _faction_specs() -> Dictionary:
	var factions := {}
	var faction_paths: Dictionary = Validator.faction_files()
	for id in faction_paths:
		var faction = _fresh(faction_paths[id])
		if faction != null:
			factions[id] = faction.to_spec()
	return factions


# Every sector in database/locations/ for the galaxy overview: {"sectors": [{id, path, name,
# sector_type, global_position ([x, y, z]), connections, traffic_weight, mineral_density,
# danger_level, has_layout, layout, havens}]}.
func cmd_galaxy(_args: Dictionary):
	var layouts: Dictionary = Validator.layout_files()
	var out: Array = []
	var paths: Array = Validator._files_in(Validator.LOCATIONS_DIR, ".tres")
	for path in paths:
		var loc = _fresh(path)
		if not loc is LocationTemplate:
			continue
		var sector_id: String = str(loc.template_id)
		var layout_path: String = str(layouts.get(sector_id, ""))
		var haven_count := 0
		if layout_path != "":
			var root: Node = _edit_instance(layout_path)
			if root != null:
				for node in _own_nodes(root):
					if node.get_script() != null and node.get_script().resource_path.ends_with("haven_marker.gd"):
						haven_count += 1
				root.free()
		var pos: Vector3 = loc.global_position
		out.append({
			"id": sector_id,
			"path": path,
			"name": str(loc.location_name),
			"sector_type": str(loc.sector_type),
			"global_position": [pos.x, pos.y, pos.z],
			"connections": Array(loc.connections),
			"traffic_weight": float(loc.traffic_weight),
			"mineral_density": float(loc.mineral_density),
			"danger_level": int(loc.danger_level),
			"has_layout": layout_path != "",
			"layout": layout_path,
			"havens": haven_count,
		})
	out.sort_custom(self, "_sort_by_id")
	return {"sectors": out}


static func _sort_by_id(a: Dictionary, b: Dictionary) -> bool:
	return str(a.get("id", "")) < str(b.get("id", ""))


# Per-entry spawn share and fitted stat preview for a faction's roster (FactionRoster + ShipFit).
func _variant_previews(spec: Dictionary) -> Array:
	var pool: Array = FactionRoster.entries(spec)
	if pool.empty():
		return []
	var shares: Array = []
	for _i in range(pool.size()):
		shares.append(0.0)
	if bool(spec.get("unrated_pilots", false)):
		var total := 0.0
		for i in range(pool.size()):
			var wclass: String = FactionRoster._meta(pool[i].archetype).weight_class
			var w: float = 0.0 if wclass == Constants.SUBCAPITAL_WEIGHT_CLASS else float(pool[i].share)
			shares[i] = w
			total += w
		if total > 0.0:
			for i in range(pool.size()):
				shares[i] /= total
	else:
		var levels: Array = FactionRoster.pilot_shares(spec)
		var level_total := 0.0
		for s in levels:
			level_total += float(s)
		if level_total > 0.0:
			for level in range(levels.size()):
				if float(levels[level]) <= 0.0:
					continue
				var odds: Array = FactionRoster._entry_odds_for(pool, level)
				var odd_total := 0.0
				for w in odds:
					odd_total += float(w)
				if odd_total <= 0.0:
					continue
				var lweight: float = float(levels[level]) / level_total
				for i in range(pool.size()):
					shares[i] += lweight * float(odds[i]) / odd_total
	var out: Array = []
	for i in range(pool.size()):
		var entry: Dictionary = pool[i]
		var arch: String = str(entry.archetype)
		var row := {
			"archetype": arch,
			"variant": str(entry.get("variant", "")),
			"job": str(entry.get("job", "")),
			"share": float(entry.get("share", 0.0)),
			"spawn_share": float(shares[i]),
			"behavior": entry.get("behavior", {}).duplicate(true),
			"add_parts": entry.get("add_parts", []).duplicate(),
			"remove_parts": entry.get("remove_parts", []).duplicate(),
			"hull": 0.0,
			"top_speed": 0.0,
			"gun_dps": 0.0,
			"cargo": 0,
			"mass": 0.0,
			"warnings": [],
		}
		var ship_path: String = Constants.ARCHETYPE_SHIPS_DIR.plus_file("preset_ship_archetype_%s.tres" % arch)
		var ship = _fresh(ship_path)
		if ship == null or not (ship is ShipTemplate):
			row.warnings.append("missing ship template for %s" % arch)
			out.append(row)
			continue
		for pid in Array(ship.equipped_tools) + Array(ship.equipped_modules):
			if pid != "":
				var known = TemplateDatabase.get_template(pid)
				var part = _part(pid)
				if part != null and (known == null or known.resource_path == part.resource_path):
					TemplateDatabase.register_evolved(part)
		var fit: Dictionary = ShipFit.default_fit(ship)
		var tools: Array = Array(fit.get("tools", []))
		var modules: Array = Array(fit.get("modules", []))
		var max_tools: int = int(ship.tool_slots_small + ship.tool_slots_medium + ship.tool_slots_large)
		var max_modules: int = int(ship.module_slots)
		var hull_slot_size: String = "large" if ship.weight_class in ["heavy", "superheavy", "subcapital"] else ("medium" if ship.weight_class == "medium" else "small")
		var size_rank := {"small": 0, "medium": 1, "large": 2}
		for rem_raw in row.remove_parts:
			var rem_id: String = str(rem_raw)
			var ti: int = tools.find(rem_id)
			if ti >= 0:
				if max_tools > 0:
					tools[ti] = ""
				else:
					tools.remove(ti)
			else:
				var mi: int = modules.find(rem_id)
				if mi >= 0:
					if max_modules > 0:
						modules[mi] = ""
					else:
						modules.remove(mi)
				else:
					row.warnings.append("remove '%s' not on base %s" % [rem_id, arch])
		for add_raw in row.add_parts:
			var add_id: String = str(add_raw)
			var part = _part(add_id)
			if part == null:
				row.warnings.append("unknown part '%s'" % add_id)
				continue
			var known = TemplateDatabase.get_template(add_id)
			if known == null or known.resource_path == part.resource_path:
				TemplateDatabase.register_evolved(part)
			var is_tool: bool = add_id == Constants.HARPOON_TEMPLATE_ID or add_id == Constants.SCANNER_TEMPLATE_ID or part is UtilityToolTemplate
			if is_tool and part.get("mount_size") != null:
				var ms: String = str(part.mount_size)
				if size_rank.get(ms, 0) > size_rank.get(hull_slot_size, 0):
					row.warnings.append("add '%s' exceeds %s slot size" % [add_id, hull_slot_size])
			elif not is_tool:
				var mod_size: String = "large" if add_id.ends_with("_heavy") else ("medium" if add_id.ends_with("_medium") else "small")
				if size_rank.get(mod_size, 0) > size_rank.get(hull_slot_size, 0):
					row.warnings.append("add '%s' exceeds %s slot size" % [add_id, hull_slot_size])
			var slots: Array = tools if is_tool else modules
			var max_slots: int = max_tools if is_tool else max_modules
			var empty_idx: int = slots.find("")
			if empty_idx >= 0:
				slots[empty_idx] = add_id
			elif max_slots <= 0 or slots.size() < max_slots:
				slots.append(add_id)
			elif slots.size() > 0:
				slots[slots.size() - 1] = add_id
				row.warnings.append("add '%s' overwrote a %s slot" % [add_id, "tool" if is_tool else "module"])
		fit["tools"] = tools
		fit["modules"] = modules
		var stats: Dictionary = ShipFit.compute_stats(ship, fit)
		var drag: float = max(float(stats.mass) * Constants.LINEAR_DRAG, 0.001)
		var dps := 0.0
		for pid in tools:
			if pid != "":
				var tpart = _part(pid)
				if tpart is UtilityToolTemplate:
					dps += _tool_dps(tpart)
		row.hull = float(stats.hull)
		row.mass = float(stats.mass)
		row.top_speed = float(stats.linear_thrust) / drag
		row.gun_dps = dps
		row.cargo = int(stats.cargo_capacity)
		out.append(row)
	return out


# A sector's havens as specs (HavenMarker.to_spec) with "node" (the marker's path) and "at" (where it
# is in the sector, bodies placed: sector_map).
func _sector_havens(sector: String, layout: String) -> Array:
	var places := {}
	for thing in cmd_sector_map({"sector": sector}):
		places[thing.node] = Vector3(thing.x, thing.y, thing.z)
	var root: Node = _edit_instance(layout)
	if root == null:
		return []
	var havens: Array = []
	for node in _own_nodes(root):
		if node.get_script() != null and node.get_script().resource_path.ends_with("haven_marker.gd"):
			var at: String = str(root.get_path_to(node))
			var spec: Dictionary = node.to_spec(places.get(at, _origin(node)))
			spec["node"] = at
			spec["at"] = places.get(at, _origin(node))
			havens.append(spec)
	root.free()
	return havens


# One sector's market (SectorEconomy; the dev tool's economy view, tools/devtool/economy.py): {sector,
# layout, havens: [{id, name, faction, node, at ([x, y, z] m), sells: {commodity: WP}, buys: {commodity:
# WP}}], commodities: [{id, name, value, mass, sold_at, bought_at}], routes (_trade_routes' rows),
# problems (SectorEconomy.problems: kind, haven, commodity, hard, text), ships (every archetype as the
# game flies it: {id, name, mass (kg, fitted, empty), thrust (N), hold (units), value (WP)}), and the
# rules the view prices with: drag, dock_time, markup_max, standing_share, sell_share, min_margin}.
func cmd_economy(args: Dictionary):
	var layouts: Dictionary = Validator.layout_files()
	var sector: String = str(args.get("sector", ""))
	if not layouts.has(sector):
		return {"error": "No sector %s (sectors: %s)" % [sector, PoolStringArray(layouts.keys()).join(", ")]}
	var havens: Array = _sector_havens(sector, layouts[sector])
	var goods: Dictionary = Validator.commodities()
	var ids: Array = goods.keys()
	ids.sort()
	var rows: Array = []
	for haven in havens:
		var sells := {}
		var buys := {}
		for id in ids:
			var value: float = float(goods[id].value)
			if SectorEconomy.charge(haven, id, value) > 0.0:
				sells[id] = int(round(SectorEconomy.charge(haven, id, value)))
			if SectorEconomy.pays(haven, id, value) > 0.0:
				buys[id] = int(round(SectorEconomy.pays(haven, id, value)))
		rows.append({"id": haven.id, "name": haven.name, "faction": haven.faction, "node": haven.node,
			"at": [haven.at.x, haven.at.y, haven.at.z], "sells": sells, "buys": buys})
	var commodities: Array = []
	for id in ids:
		var sold_at: Array = []
		var bought_at: Array = []
		for row in rows:
			if row.sells.has(id):
				sold_at.append(row.id)
			if row.buys.has(id):
				bought_at.append(row.id)
		commodities.append({"id": id, "name": goods[id].name, "value": goods[id].value, "mass": goods[id].mass,
			"sold_at": sold_at, "bought_at": bought_at})
	return {"sector": sector, "layout": layouts[sector], "havens": rows, "commodities": commodities,
		"routes": _sector_routes(sector, layouts[sector], havens),
		"problems": SectorEconomy.problems(havens, goods, sector == Constants.EVO_SECTOR_ID),
		"practice": sector == Constants.EVO_SECTOR_ID, "ships": _economy_ships(),
		"drag": Constants.LINEAR_DRAG, "dock_time": Constants.HAVEN_DOCK_TIME, "markup_max": Constants.PRICE_MARKUP_MAX,
		"standing_share": Constants.PRICE_STANDING_SHARE, "sell_share": Constants.PRICE_CARGO_SELL_SHARE,
		"min_margin": SectorEconomy.MIN_MARGIN_SHARE, "must_pay_in_sector": SectorEconomy.STOCK_MUST_PAY_IN_SECTOR,
		"patrol_wage_share": Constants.PATROL_WAGE_SHARE_PER_HOUR, "bounty_war_share": Constants.BOUNTY_WAR_SHARE,
		"bounty_post_share": Constants.BOUNTY_POST_SHARE, "escort_share": Constants.ESCORT_SHARE,
		"repair_cost_share": Constants.EVO_REPAIR_COST_SHARE, "part_sell_share": Constants.PRICE_PART_SELL_SHARE,
		"mining_chunk_max": Constants.MINING_CHUNK_MAX}


# Every archetype as the game flies it (its preset's fit, ShipFit): {id (the archetype, e.g.
# trader_medium), mass (kg fitted, hold empty), thrust (N), hold (units), value (WP: hull and parts, as
# Agent values a ship)}.
func _economy_ships() -> Array:
	var out: Array = []
	for path in Validator._files_in(Constants.ARCHETYPE_SHIPS_DIR, ".tres"):
		var ship = _fresh(path)
		if not ship is ShipTemplate:
			continue
		var value: float = float(ship.base_value)
		for part_id in Array(ship.equipped_tools) + Array(ship.equipped_modules):
			var known = TemplateDatabase.get_template(part_id)
			var part = _part(part_id)
			if part != null and (known == null or known.resource_path == part.resource_path):
				TemplateDatabase.register_evolved(part)  # As the game finds them (cmd_archetypes); its stats count it
			if part != null and part.get("base_value") != null:
				value += float(part.base_value)
		var stats: Dictionary = ShipFit.compute_stats(ship, {"tools": ship.equipped_tools, "modules": ship.equipped_modules})
		out.append({"id": ship.template_id.trim_prefix("preset_ship_archetype_"), "mass": stats.mass, "thrust": stats.linear_thrust,
			"hold": int(stats.cargo_capacity), "value": int(round(value))})
	return out


static func _note_use(table: Dictionary, id: String, user: String) -> void:
	if not table.has(id):
		table[id] = []
	if not user in table[id]:
		table[id].append(user)


static func _files_under(dir_path: String, suffix: String) -> Array:
	var out: Array = Validator._files_in(dir_path, suffix)
	var dir := Directory.new()
	if dir.open(dir_path) != OK:
		return out
	dir.list_dir_begin(true, true)
	var name: String = dir.get_next()
	while name != "":
		if dir.current_is_dir():
			out += _files_under(dir_path.plus_file(name) + "/", suffix)
		name = dir.get_next()
	return out


static func _part(part_id: String) -> Resource:
	var path: String = Constants.PARTS_DIR.plus_file(part_id + ".tres")
	return _fresh(path) if ResourceLoader.exists(path) else TemplateDatabase.get_template(part_id)


# A weapon's damage per second as ToolController counts it with a full magazine.
static func _tool_dps(tool_template) -> float:
	if tool_template.cycle_time <= 0.0:
		return 0.0
	var rate: float = tool_template.damage / tool_template.cycle_time
	match tool_template.tool_type:
		"laser":
			return rate
		"missile":
			return min(rate, tool_template.damage * tool_template.ammo / Constants.AI_MISSILE_FIGHT_TIME) * Constants.AI_MISSILE_HIT_SHARE
		"cannon":
			return rate * Constants.AI_CANNON_HIT_SHARE if tool_template.ammo > 0 else 0.0
	return 0.0


# --- Checks ---

# Problems: of one `file`, one `section`, or all; with `sections`, the sections' names (slowest last).
func cmd_validate(args: Dictionary):
	if args.has("sections"):
		var names: Array = Validator.SECTIONS.duplicate()
		names.erase("models")
		return names + ["models"]
	if args.has("file"):
		return Validator.for_file(str(args.file))
	if args.has("section"):
		return Validator.section(str(args.section))
	return Validator.all()


# Every ship, station, equipment, ordnance, effect, prefab, and rock model, with who uses it and its model check:
# {"ships": {scene: {"users": [...], "problems": [...]}}, "stations": {...}, "equipment": {...}, "ordnance": {...},
# "effects": {...}, "prefabs": {...}, "rocks": {...}}.
func cmd_models(_args: Dictionary):
	var used: Dictionary = Validator.models_in_use()
	var out := {"ships": {}, "stations": {}, "equipment": {}, "ordnance": {}, "effects": {}, "prefabs": {}}
	for kind in ["ships", "stations"]:
		var dirs: Array = ["res://scenes/prefabs/ships/", "res://scenes/prefabs/ships/placeholders/"] if kind == "ships" \
			else ["res://scenes/prefabs/station/", "res://scenes/prefabs/station/placeholders/"]
		var scenes := {}
		for dir_path in dirs:
			for path in Validator._files_in(dir_path, ".tscn"):
				if _is_model_scene(path, kind):
					scenes[path] = true
		for path in used[kind]:
			scenes[path] = true
		for path in scenes:
			var problems: Array = ModelCheck.ship_problems(path) if kind == "ships" else ModelCheck.station_problems(path)
			out[kind][path] = {"users": used[kind].get(path, []), "problems": problems}
			if kind == "ships":
				out[kind][path]["carries"] = ModelCheck.ship_summary(path)  # Nozzles by direction, hardpoints
	var part_ids: Array = PartCatalog.ids()
	var part_kinds: Array = Constants.PART_FORMS.keys()
	part_kinds.sort()
	for pkind in part_kinds:
		var users: Array = []
		var exact: String = "preset_" + str(pkind)
		var prefix: String = exact + "_"
		for pid in part_ids:
			if pid == exact or str(pid).begins_with(prefix):
				users.append(pid)
		if users.empty():
			users.append("ShipModel.mount_parts")
		out.equipment["part_form:" + str(pkind)] = {
			"name": str(pkind),
			"placeholder": true,
			"script": "res://src/autoload/Constants.gd",
			"users": users,
			"problems": [],
		}
	out.ordnance["ordnance:missile"] = {
		"name": "missile",
		"script": "res://src/core/agents/components/missile.gd",
		"users": ["missile.gd (in-flight body)"],
		"problems": [],
	}
	out.ordnance["ordnance:lance"] = {
		"name": "lance",
		"script": "res://src/core/agents/components/lance_controller.gd",
		"users": ["lance_controller.gd (seated & loose lance)"],
		"problems": [],
	}
	out.ordnance["ordnance:shell"] = {
		"name": "shell",
		"script": "res://src/core/agents/components/shell.gd",
		"users": ["shell.gd (cannon tracer)"],
		"problems": [],
	}
	out.ordnance["ordnance:decoy"] = {
		"name": "decoy",
		"script": "res://src/core/agents/components/decoy.gd",
		"users": ["decoy.gd (flare)"],
		"problems": [],
	}
	var effect_paths: Array = Validator._files_in("res://scenes/prefabs/effects/", ".tscn")
	var prefab_paths: Array = []
	for dir_path in ["res://scenes/prefabs/navigation/", "res://scenes/prefabs/ambient/", "res://scenes/prefabs/celestial/"]:
		for path in Validator._files_in(dir_path, ".tscn"):
			prefab_paths.append(path)
	var all_prefab_paths: Array = effect_paths.duplicate()
	for p in prefab_paths:
		all_prefab_paths.append(p)
	var prefab_users: Dictionary = _scene_users(all_prefab_paths)
	for path in effect_paths:
		out.effects[path] = {"users": prefab_users.get(path, []), "problems": []}
	for path in prefab_paths:
		out.prefabs[path] = {"users": prefab_users.get(path, []), "problems": []}
	out["rocks"] = {}  # Every rock model: the asteroid fields' (Constants.FIELD_ROCK_MODELS), and the scenes that place it
	var placed: Dictionary = _rock_scenes()
	for path in Validator._files_in("res://assets/models/rocks/", ".glb"):
		var users: Array = ["asteroid fields"] if path in Constants.FIELD_ROCK_MODELS else []
		for scene in placed.get(path, []):
			users.append(scene.get_file().get_basename())
		out.rocks[path] = {"users": users, "problems": []}
	for path in Constants.FIELD_ROCK_MODELS:
		if not out.rocks.has(path):
			out.rocks[path] = {"users": ["asteroid fields"], "problems": ["Listed in FIELD_ROCK_MODELS, but there is no such file"]}
	return out


# Prefab scene path -> scripts/scenes referencing it (excluding res://src/tests/).
static func _scene_users(target_paths: Array) -> Dictionary:
	var out := {}
	if target_paths.empty():
		return out
	for p in target_paths:
		out[p] = []
	_scan_scene_refs("res://src", ".gd", target_paths, out, "res://src/tests/")
	_scan_scene_refs("res://scenes", ".tscn", target_paths, out, "")
	return out


static func _scan_scene_refs(dir_path: String, ext: String, target_paths: Array, out: Dictionary, skip_prefix: String) -> void:
	if skip_prefix != "" and dir_path.begins_with(skip_prefix.trim_suffix("/")):
		return
	var dir := Directory.new()
	if dir.open(dir_path) != OK:
		return
	dir.list_dir_begin(true, true)
	var name: String = dir.get_next()
	while name != "":
		var path: String = dir_path.plus_file(name)
		if dir.current_is_dir():
			if skip_prefix == "" or not path.begins_with(skip_prefix.trim_suffix("/")):
				_scan_scene_refs(path, ext, target_paths, out, skip_prefix)
		elif name.ends_with(ext):
			var text: String = Validator._text_of(path)
			for target in target_paths:
				if target != path and text.find(target) >= 0:
					if not path in out[target]:
						out[target].append(path)
		name = dir.get_next()
	dir.list_dir_end()


# Rock model path -> the scenes under scenes/ that place it (belts and the like), read as text.
static func _rock_scenes(dir_path: String = "res://scenes", out: Dictionary = {}) -> Dictionary:
	var dir := Directory.new()
	if dir.open(dir_path) != OK:
		return out
	dir.list_dir_begin(true, true)
	var name: String = dir.get_next()
	while name != "":
		var path: String = dir_path.plus_file(name)
		if dir.current_is_dir():
			_rock_scenes(path, out)
		elif name.ends_with(".tscn"):
			var text: String = Validator._text_of(path)
			var at: int = text.find("res://assets/models/rocks/")
			while at >= 0:
				var end: int = text.find("\"", at)
				var rock: String = text.substr(at, end - at)
				if not out.has(rock):
					out[rock] = []
				if not path in out[rock]:
					out[rock].append(path)
				at = text.find("res://assets/models/rocks/", end)
		name = dir.get_next()
	return out


# The sound bank's slots plus AmbientMusic and sector music tracks: [{slot, kind, path ("" empty), loops}].
func cmd_sound_slots(_args: Dictionary):
	var bank = _fresh(Validator.SOUND_BANK_PATH)
	var out: Array = []
	for slot in SoundBank.SLOTS:
		var stream = bank.get(slot) if bank != null else null
		out.append({"slot": slot, "kind": SoundBank.SLOTS[slot], "path": stream.resource_path if stream is AudioStream else "",
			"loops": Validator.stream_loops(stream) if stream is AudioStream else false})
	var main_root: Node = _edit_instance(MAIN_SCENE)
	if main_root != null:
		var music: Node = main_root.get_node_or_null(MUSIC_NODE)
		if music != null:
			for prop in ["stream", "danger_stream", "combat_stream"]:
				var mstream = music.get(prop)
				if mstream is AudioStream:
					out.append({"slot": "music." + prop, "kind": "ambient", "path": mstream.resource_path,
						"loops": Validator.stream_loops(mstream)})
		main_root.free()
	for loc_path in Validator._files_in(Validator.LOCATIONS_DIR, ".tres"):
		var loc = _fresh(loc_path)
		if not loc is LocationTemplate:
			continue
		for prop in ["music_calm", "music_danger", "music_combat"]:
			var lstream = loc.get(prop)
			if lstream is AudioStream:
				out.append({"slot": "%s.%s" % [loc.template_id, prop], "kind": "ambient", "path": lstream.resource_path,
					"loops": Validator.stream_loops(lstream)})
	return out


# Whether `source` (GDScript text) compiles: {"ok": bool}. Godot prints the parse error itself (the
# tool shows Godot's output).
func cmd_check_script(args: Dictionary):
	var script := GDScript.new()
	script.source_code = str(args.get("source", ""))
	return {"ok": script.reload() == OK}


# --- Fields and values ---

# The editable fields of `target` (a resource or node): its script's exported variables; a
# ShaderMaterial's shader and shader parameters; a Spatial's translation first.
static func fields_of(target: Object) -> Array:
	var fields: Array = []
	if target is Spatial:
		fields.append({"name": TRANSLATION, "type": "Vector3", "hint": 0, "hint_name": "", "hint_string": "",
			"default": encode(Vector3.ZERO), "comment": "Its place, m (x, y, z; y is up)"})
		if target.get_script() != null and target.get_script().resource_path.ends_with("haven_marker.gd"):
			fields.append(ROTATION_FIELD)  # Its station's turn
	if target is AudioStreamPlayer or target is AudioStreamPlayer3D:
		fields.append({"name": "stream", "type": "Object", "hint": PROPERTY_HINT_RESOURCE_TYPE, "hint_name": "resource",
			"hint_string": "AudioStream", "default": null, "comment": "What it plays (music: an .ogg or .mp3 that loops)"})
	if target is ShaderMaterial:
		fields.append({"name": "shader", "type": "Object", "hint": PROPERTY_HINT_RESOURCE_TYPE, "hint_name": "resource",
			"hint_string": "Shader", "default": null, "comment": "The shader (assets/art/shaders/)"})
		if target.shader != null:
			var comments: Dictionary = _shader_comments(target.shader)
			for param in VisualServer.shader_get_param_list(target.shader.get_rid()):
				fields.append({"name": SHADER_PARAM + param.name, "type": TYPE_NAMES.get(param.type, str(param.type)), "hint": param.hint,
					"hint_name": HINT_NAMES.get(param.hint, ""), "hint_string": param.hint_string, "default": null,
					"comment": comments.get(param.name, "")})
		return fields
	if target is Theme or target is Font or target is StyleBox:
		return _look_fields(target)
	var script: Script = target.get_script()
	if script == null:
		return fields
	var probe = script.new()  # Its defaults (a node's too: freed below)
	var comments: Dictionary = _comments(script)
	if script.resource_path == SoundBank.resource_path:
		for slot in SoundBank.SLOTS:
			var kind: String = SoundBank.SLOTS[slot]
			comments[slot] = SOUND_KIND_NOTES.get(kind, kind) + (": " + comments[slot] if comments.has(slot) else "")
	var shown_when: Dictionary = _shown_when(script)
	for property in script.get_script_property_list():
		if property.usage & EDITABLE != EDITABLE:
			continue
		var field := {
			"name": property.name, "type": TYPE_NAMES.get(property.type, str(property.type)),
			"hint": property.hint, "hint_name": HINT_NAMES.get(property.hint, ""), "hint_string": property.hint_string,
			"default": encode(probe.get(property.name)) if probe != null else null, "comment": comments.get(property.name, ""),
		}
		if shown_when.has(property.name):
			field["when"] = shown_when[property.name]  # It applies only with these values of other fields
		fields.append(field)
	if probe is Node:
		probe.free()
	return fields


# The UI theme's files (assets/themes/, ContentValidator.theme): a theme's entries, as Godot saves
# them (<Type>/<colors|fonts|styles|constants|icons>/<name>; a named look's <Look>/base_type is the
# plain control it changes, and its note names the files that use it); a font's or a style's fields.
static func _look_fields(target: Resource) -> Array:
	var fields: Array = []
	var probe = null if target is Theme else ClassDB.instance(target.get_class())  # Its defaults
	var users: Dictionary = Validator.looks_in_use() if target is Theme else {}
	for property in target.get_property_list():
		var name: String = property.name
		if property.usage & LOOK_USAGE != LOOK_USAGE or name == "script" or name.begins_with("resource_") or name.begins_with("fallback/"):
			continue
		var comment: String = ""
		for key in LOOK_NOTES:
			if name == key or (key.ends_with("_") and name.begins_with(key)):
				comment = LOOK_NOTES[key]
		if name.ends_with("/base_type"):
			var look: String = name.get_slice("/", 0)
			comment = "A named look on %s; used by %s" % [target.get(name), PoolStringArray(users[look]).join(", ") if users.has(look) else "nothing yet"]
		fields.append({"name": name, "type": TYPE_NAMES.get(property.type, str(property.type)), "hint": property.hint,
			"hint_name": HINT_NAMES.get(property.hint, ""), "hint_string": property.hint_string,
			"default": encode(probe.get(name)) if probe != null else null, "comment": comment})
	return fields


# The script's SHOWN_WHEN (field -> {other field: [values]} or {other field: {"not": [values]}}),
# its base scripts' under it.
static func _shown_when(script: Script) -> Dictionary:
	var out := {}
	while script != null:
		var rules = script.get_script_constant_map().get("SHOWN_WHEN", {})
		for name in rules:
			if not out.has(name):
				out[name] = rules[name]
		script = script.get_base_script()
	return out


static func values_of(target: Object) -> Dictionary:
	var values := {}
	for field in fields_of(target):
		values[field.name] = encode(_degrees(target) if field.name == ROTATION else target.get(field.name))
	return values


# Sets `values` (encoded) on `target`; "" or what was wrong.
static func set_values(target: Object, values: Dictionary) -> String:
	var types := {}
	for field in fields_of(target):
		types[field.name] = field.type
	for name in values:
		if not types.has(name):
			return "No field '%s'" % name
		var value = match_types(decode(values[name]), target.get(name))
		match types[name]:
			"float":
				value = float(value) if typeof(value) in [TYPE_INT, TYPE_REAL] else value
			"int":
				value = int(value) if typeof(value) in [TYPE_INT, TYPE_REAL] else value
			"PoolStringArray":
				value = PoolStringArray(value) if value is Array else value
			"PoolIntArray":
				value = PoolIntArray(value) if value is Array else value
			"PoolRealArray":
				value = PoolRealArray(value) if value is Array else value
		target.set(name, value)
	return ""


# `value` as JSON text, numbers as Godot writes them into files (to_json() rounds to 6 decimals, so a
# value read and written back would change).
static func json(value) -> String:
	match typeof(value):
		TYPE_NIL:
			return "null"
		TYPE_BOOL:
			return "true" if value else "false"
		TYPE_INT:
			return str(value)
		TYPE_REAL:
			if is_nan(value) or is_inf(value):
				return "null"
			var text: String = var2str(value)
			return text if "." in text or "e" in text else text + ".0"
		TYPE_STRING:
			return to_json(value)
		TYPE_ARRAY:
			var items: PoolStringArray = []
			for item in value:
				items.append(json(item))
			return "[" + items.join(",") + "]"
		TYPE_DICTIONARY:
			var pairs: PoolStringArray = []
			for key in value:
				pairs.append(to_json(str(key)) + ":" + json(value[key]))
			return "{" + pairs.join(",") + "}"
	return json(encode(value))


static func encode(value):
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_REAL, TYPE_STRING:
			return value
		TYPE_ARRAY, TYPE_STRING_ARRAY, TYPE_INT_ARRAY, TYPE_REAL_ARRAY:
			var out: Array = []
			for item in value:
				out.append(encode(item))
			return out
		TYPE_DICTIONARY:
			var plain := true
			for key in value:
				plain = plain and typeof(key) == TYPE_STRING
			if plain:
				var out := {}
				for key in value:
					out[key] = encode(value[key])
				return out
			return {"$": "Dictionary", "text": var2str(value)}
		TYPE_COLOR:
			return {"$": "Color", "text": var2str(value), "v": [value.r, value.g, value.b, value.a]}
		TYPE_VECTOR3:
			return {"$": "Vector3", "text": var2str(value), "v": [value.x, value.y, value.z]}
		TYPE_OBJECT:
			if value is Resource:
				return {"$": "Resource", "path": value.resource_path, "class": value.get_class()}
			return {"$": "Object", "text": str(value)}
	return {"$": TYPE_NAMES.get(typeof(value), "Variant"), "text": var2str(value)}


static func decode(value):
	if value is Array:
		var out: Array = []
		for item in value:
			out.append(decode(item))
		return out
	if value is Dictionary:
		if not value.has("$"):
			var out := {}
			for key in value:
				out[key] = decode(value[key])
			return out
		match value["$"]:
			"Color":
				if value.has("v"):
					return Color(value.v[0], value.v[1], value.v[2], value.v[3] if value.v.size() > 3 else 1.0)
			"Vector3":
				if value.has("v"):
					return Vector3(value.v[0], value.v[1], value.v[2])
			"Resource":
				return load(value.path) if str(value.get("path", "")) != "" else null
			"int":
				return int(value.get("v", 0))
		return str2var(str(value.get("text", "null")))
	return value


# `value` with its numbers given the types they had in `like` (the field's value before), all the
# way down: JSON has one number type, and Godot reads every number as a float. A new array item
# takes the type of the array's first; a new key, of any other's.
static func match_types(value, like):
	if typeof(value) == TYPE_REAL and typeof(like) == TYPE_INT and value == floor(value):
		return int(value)
	if typeof(value) == TYPE_INT and typeof(like) == TYPE_REAL:
		return float(value)
	if value is Array and (like is Array or typeof(like) in [TYPE_INT_ARRAY, TYPE_REAL_ARRAY]):
		var out: Array = []
		for index in range(value.size()):
			out.append(match_types(value[index], like[min(index, like.size() - 1)] if like.size() > 0 else null))
		return out
	if value is Dictionary and like is Dictionary:
		var out := {}
		var any = like.values()[0] if like.size() > 0 else null
		for key in value:
			out[key] = match_types(value[key], like.get(key, any))
		return out
	return value


# --- Helpers ---

func _checked(path: String, before: Array) -> Dictionary:
	TemplateDatabase._factions.clear()  # Read again on next use
	TemplateDatabase._sector_layouts.clear()
	var problems: Array = Validator.for_file(path)
	var fresh: Array = []
	for problem in problems:
		if not "%s: %s" % [problem.file, problem.problem] in before:
			fresh.append(problem)
	return {"path": path, "problems": problems, "new": fresh}


# Sets `values` (encoded) on the node at `node_path` in `doc`, as text: `node` (the node as loaded,
# or a new one) gives each field's type, current value and default. A value the file does not set
# and that equals the default stays unset, as Godot would leave it; one it sets is rewritten in place.
static func _set_in_text(doc, node_path: String, node: Node, values: Dictionary) -> String:
	var types := {}
	for field in fields_of(node):
		types[field.name] = field.type
	if node is Spatial:
		types[ROTATION] = "Vector3"  # Any placed thing can turn
	var defaults: Object = null
	if node.get_script() != null:
		defaults = node.get_script().new()
	var error := ""
	for name in values:
		if not types.has(name):
			error = "No field '%s'" % name
			break
		var current = node.translation if name == TRANSLATION else node.get(name)
		var value = match_types(decode(values[name]), current)
		if types[name] == "float" and typeof(value) == TYPE_INT:
			value = float(value)
		elif types[name] == "int" and typeof(value) == TYPE_REAL:
			value = int(value)
		var key: String = name
		var default = defaults.get(name) if defaults != null else null
		if name in [TRANSLATION, ROTATION]:  # Both are the transform line: set on the node, so a move and a turn add up
			node.set(name, value)
			key = "transform"
			value = node.transform
			default = Transform()
		var text: String = _value_text(doc, value)
		if text == "!":
			error = "%s: only a resource saved in a file can be set (%s)" % [name, value]
			break
		var existing: String = doc.get_property(node_path, key)
		var is_default: bool = var2str(value) == var2str(default) and not (value is Resource)
		if existing == text or (existing == "" and is_default):
			continue  # As it was; or unset, and its default holds
		doc.set_property(node_path, key, "" if is_default else text)  # Back to the default: the line goes
	if defaults is Node:
		defaults.free()
	doc.drop_unused_resources()
	return error


# A value's text in a scene file ("!" when it cannot be written there).
static func _value_text(doc, value) -> String:
	if value is Resource:
		if value.resource_path == "" or value.resource_path.find("::") >= 0:
			return "!"
		var type: String = value.get_class()
		for base in ["PackedScene", "Script", "Texture", "AudioStream", "Material"]:
			if ClassDB.is_parent_class(type, base):
				type = base
				break
		return "ExtResource( %d )" % doc.ext_id(value.resource_path, type)
	return var2str(value)


# Writes `new_text` to the scene at `path` and loads it again; if it does not load, puts `old_text`
# back. Then its rules.
func _save_text_checked(path: String, old_text: String, new_text: String, before: Array):
	if new_text == old_text:
		return _checked(path, before)
	_write_text(path, new_text)
	var loaded = ResourceLoader.load(path, "", true)
	var instance: Node = loaded.instance() if loaded is PackedScene else null
	if instance == null:
		_write_text(path, old_text)
		return {"error": "The edited %s did not load; left as it was" % path}
	instance.free()
	return _checked(path, before)


static func _read_text(path: String) -> String:
	var file := File.new()
	if file.open(path, File.READ) != OK:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


static func _write_text(path: String, text: String) -> void:
	var file := File.new()
	file.open(path, File.WRITE)
	file.store_string(text)
	file.close()


static func _freed(root: Node, result):
	root.free()
	return result


static func _edit_instance(path: String) -> Node:
	if path == "" or not ResourceLoader.exists(path):
		return null
	var packed = ResourceLoader.load(path, "", true)
	return packed.instance(PackedScene.GEN_EDIT_STATE_INSTANCE) if packed is PackedScene else null


# The scene's own nodes (the root and what it owns), parents before children.
static func _own_nodes(root: Node) -> Array:
	var out: Array = []
	var queue: Array = [root]
	while not queue.empty():
		var node: Node = queue.pop_front()
		if node == root or node.owner == root:
			out.append(node)
		for child in node.get_children():
			queue.append(child)
	return out


# A node's place in its scene's space (it is not in the tree, so no global_transform).
static func _origin(node: Spatial) -> Vector3:
	var origin: Vector3 = node.transform.origin
	var parent = node.get_parent()
	while parent is Spatial:
		origin = parent.transform.xform(origin)
		parent = parent.get_parent()
	return origin


static func _texts(problems: Array) -> Array:
	var out: Array = []
	for problem in problems:
		out.append("%s: %s" % [problem.file, problem.problem])
	return out


static func _fresh(path: String) -> Resource:
	return ResourceLoader.load(path, "", true) if path != "" and ResourceLoader.exists(path) else null


# Whether the scene at `path` is a model (its root a ShipModel, or a StationModel), not a scene
# models go into (FactionStation) or anything else kept beside them.
static func _is_model_scene(path: String, kind: String) -> bool:
	var scene = load(path)
	if not scene is PackedScene:
		return false
	var root: Node = scene.instance()
	var base: Script = load("res://src/scenes/game_world/models/ship_model.gd" if kind == "ships" else "res://src/scenes/game_world/models/station_model.gd")
	var script: Script = root.get_script()
	root.free()
	while script != null:
		if script == base:
			return true
		script = script.get_base_script()
	return false


# Field name -> its note, through the script's base scripts: the comment after it on its line, else
# the comment lines just above it ("#" or "##"; not "# ---" section headers), else the comment on a `"<field>": ...,  # note` line (a table
# entry named after the field, as SoundBank.SLOTS). A field's own script wins over its base's.
static func _comments(script: Script) -> Dictionary:
	var out := {}
	var field := RegEx.new()
	field.compile("^export[^\\n]*?var\\s+(\\w+)[^#\\n]*(#\\s*(.+))?$")
	var entry := RegEx.new()
	entry.compile("^\\s*\"(\\w+)\":[^#\\n]*#\\s*(.+)$")
	while script != null:
		var entries := {}
		var doc: Array = []  # The comment lines read since the last other line
		for line in script.source_code.split("\n"):
			var stripped: String = line.strip_edges()
			if line.begins_with("#") and not stripped.trim_prefix("#").strip_edges().begins_with("---"):
				doc.append(stripped.lstrip("#").strip_edges())
				continue
			var found: RegExMatch = field.search(line)
			if found != null and not out.has(found.get_string(1)):
				var note: String = found.get_string(3).strip_edges()
				if note == "" and not doc.empty():
					note = PoolStringArray(doc).join(" ")
				if note != "":
					out[found.get_string(1)] = note
			var listed: RegExMatch = entry.search(line)
			if listed != null and not entries.has(listed.get_string(1)):
				entries[listed.get_string(1)] = listed.get_string(2).strip_edges()
			doc.clear()
		for name in entries:
			if not out.has(name):
				out[name] = entries[name]
		script = script.get_base_script()
	return out


# Uniform name -> the comment after it in the shader.
static func _shader_comments(shader: Shader) -> Dictionary:
	var out := {}
	var regex := RegEx.new()
	regex.compile("^\\s*uniform\\s+\\w+\\s+(\\w+)[^/\\n]*//\\s*(.+)$")
	for line in shader.code.split("\n"):
		var found: RegExMatch = regex.search(line)
		if found != null:
			out[found.get_string(1)] = found.get_string(2).strip_edges()
	return out


static func _class_of(target: Object) -> String:
	var script: Script = target.get_script()
	if script == null:
		return target.get_class()
	var regex := RegEx.new()
	regex.compile("(?m)^class_name\\s+(\\w+)")
	var found: RegExMatch = regex.search(script.source_code)
	return found.get_string(1) if found != null else script.resource_path.get_file().get_basename()


# An archetype's ship design as the Archetypes tab shows it (cmd_archetypes); {} if it has none.
func _character(archetype: String) -> Dictionary:
	var path: String = Validator.ship_design_path(archetype)
	var sheet = _fresh(path) if ResourceLoader.exists(path) else null
	if sheet == null:
		return {}
	var base_genes := {}
	for gene in sheet.genes:
		base_genes[gene] = sheet.base_genome.get("behavior", {}).get(gene)
	var base_shares := {}
	for share in sheet.shares:
		base_shares[share] = sheet.base_genome.get("ship", {}).get("shares", {}).get(share)
	return {"path": path, "name": sheet.display_name, "summary": sheet.summary,
		"genes": sheet.genes, "shares": sheet.shares, "add_parts": Array(sheet.add_parts),
		"remove_parts": Array(sheet.remove_parts), "base_genes": base_genes, "base_shares": base_shares, "base_origin": sheet.base_origin}
