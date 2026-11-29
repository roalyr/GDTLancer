# Compiles every PartDesign (tools/data/part_designs/design_*.tres) into the compiled part catalogue
# (database/compiled/parts/preset_*.tres) using ShipLaws (plus any explicit overrides such as harpoon).
# Run after editing a PartDesign or changing Constants' LAW_* rules:
#     godot --no-window -s tools/apply_laws.gd
extends SceneTree

var PartDesignScript = null


func _initialize():
	call_deferred("_run")


func _run():
	PartDesignScript = load("res://schema/part_design.gd")
	var constants: Node = root.get_node("Constants")
	Directory.new().make_dir_recursive(constants.PARTS_DIR)
	var dir := Directory.new()
	if dir.open(constants.PART_DESIGNS_DIR) == OK:
		dir.list_dir_begin(true, true)
		var file_name: String = dir.get_next()
		while file_name != "":
			if file_name.ends_with(".tres"):
				_compile(constants.PART_DESIGNS_DIR.plus_file(file_name), constants.PARTS_DIR)
			file_name = dir.get_next()
	quit()


func _compile(design_path: String, out_dir: String) -> void:
	var design = ResourceLoader.load(design_path, "", true)
	if design == null or design.get_script() != PartDesignScript:
		return
	var compiled: Resource = design.compile()
	var out_path: String = out_dir.plus_file(compiled.template_id + ".tres")
	var err: int = ResourceSaver.save(out_path, compiled)
	print("LAWS %s %s <- %s" % ["saved" if err == OK else "FAILED", out_path, design_path])
