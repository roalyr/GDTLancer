# PartDesign: authored source for one catalogue part (tools/data/part_designs/design_<part>.tres).
# apply_laws.gd compiles each PartDesign into database/compiled/parts/preset_<part>.tres using ShipLaws
# (and any explicit overrides, e.g. for hand-tuned parts such as preset_harpoon). The game does not read this.

extends Template
class_name PartDesign

export var kind: String = ""  # laser, cannon, missile, harpoon, scanner, plating, thruster, power_cell, sensor, thermal_shroud, decoy, afterburner, cargo_pod, rcs, fire_control, repairer, winch, lance_accel, pd_turret, lance
export var variant_type: int = 0  # 1: light, 2: medium, 3: heavy, 0: unweighed (harpoon, scanner)
export var law_genes: Dictionary = {}  # Genes for ShipLaws (empty for hand-tuned parts such as harpoon, scanner)
export var overrides: Dictionary = {}  # Explicit field overrides applied on top of ShipLaws


func output_id() -> String:
	return load("res://src/core/systems/part_catalog.gd").id(kind, variant_type)


func compile() -> Resource:
	var ShipLaws = load("res://src/core/systems/ship_laws.gd")
	var id: String = output_id()
	var out: Resource
	if kind == "harpoon" or law_genes.empty():
		out = load("res://schema/utility_tool_template.gd").new()
		out.template_id = id
		out.tool_type = kind
		out.variant_type = variant_type
		out.law_genes = {}
	elif kind == "laser":
		out = ShipLaws.build_laser_template(law_genes, variant_type, id)
	elif kind in ["cannon", "missile"]:
		out = ShipLaws.build_weapon_template(kind, law_genes, variant_type, id)
	else:
		out = ShipLaws.build_module_template(kind, law_genes, variant_type, id)
	for field in overrides:
		out.set(field, overrides[field])
	return out
