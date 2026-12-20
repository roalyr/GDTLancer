# Guard tests for performance benchmark tools and headless settings profiles.

extends GutTest

const FightBench = preload("res://tools/fight_bench.gd")
const Genome = preload("res://src/core/evolution/genome.gd")


func after_each() -> void:
	Settings.reset_to_defaults()


func test_fight_bench_archetypes_exist_and_build() -> void:
	var seen := {}
	for side_info in [[FightBench.SIDE_A, "verdant"], [FightBench.SIDE_B, "violet"]]:
		var list: Array = side_info[0]
		var faction: String = side_info[1]
		assert_gt(list.size(), 0, "fight_bench side list must not be empty")
		for arch_name in list:
			var key := "%s:%s" % [faction, arch_name]
			if seen.has(key):
				continue
			seen[key] = true
			var agent_path: String = Constants.ARCHETYPE_AGENTS_DIR.plus_file("agent_archetype_%s.tres" % arch_name)
			assert_true(ResourceLoader.exists(agent_path), "Archetype agent missing: %s" % agent_path)
			var build: Dictionary = Genome.preset_build(arch_name, faction)
			assert_false(build.empty(), "preset_build empty for %s (%s)" % [arch_name, faction])
			assert_true(build.has("ship_template_id") and str(build.ship_template_id) != "", "Missing ship_template_id for %s" % arch_name)


func test_headless_profile_matches_settings_default_types() -> void:
	Settings.apply_headless_profile()
	for key in Settings.DEFAULTS:
		var expected_type: int = typeof(Settings.DEFAULTS[key])
		var actual_type: int = typeof(Settings.get_option(key))
		assert_eq(actual_type, expected_type, "Setting '%s' type mismatch after apply_headless_profile()" % key)
