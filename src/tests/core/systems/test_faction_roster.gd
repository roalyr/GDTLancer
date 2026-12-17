# Tests for FactionRoster: per-entry job/behavior overrides, unrated pilots, and subcapital archetypes.

extends GutTest

const FactionRoster = preload("res://src/core/systems/faction_roster.gd")


func test_roster_entries_support_same_hull_different_jobs_and_behaviors():
	seed(42)
	var spec := {
		"pilot_shares": {"regular": 1.0},
		"roster": [
			{"archetype": "hornet", "share": 1.0, "job": "patrol", "behavior": {"engage": 0.6}},
			{"archetype": "hornet", "share": 1.0, "job": "hunt", "behavior": {"engage": 0.9, "mercy": 0.1}, "add_parts": ["preset_harpoon"]},
		],
	}
	var mix: Dictionary = FactionRoster.mix(spec)
	assert_true(mix.has("hornet"))
	var seen_jobs := {}
	for _i in range(40):
		var picked: Dictionary = FactionRoster.pick(spec)
		assert_eq(picked.name, "hornet")
		seen_jobs[picked.job] = true
		if picked.job == "hunt":
			assert_eq(float(picked.behavior.get("mercy", 1.0)), 0.1)
			assert_eq(picked.add_parts, ["preset_harpoon"])
		else:
			assert_eq(float(picked.behavior.get("engage", 0.0)), 0.6)
			assert_eq(picked.add_parts, [])
	assert_true(seen_jobs.has("patrol") and seen_jobs.has("hunt"), "Both roster entries should be pickable")


func test_unrated_pilots_and_subcapital_families():
	var spec := {
		"unrated_pilots": true,
		"subcapitals": true,
		"subcapital_families": ["industrial"],
		"roster": [
			{"archetype": "hornet", "share": 0.5},
			{"archetype": "cobalt", "share": 0.5},
			{"archetype": "courier", "share": 0.5},
		],
	}
	var picked: Dictionary = FactionRoster.pick(spec)
	assert_eq(int(picked.level), -1, "Unrated pilots spawn at level -1")
	assert_eq(FactionRoster.subcapital_archetypes(spec), ["dune"])
	spec["subcapitals"] = false
	assert_eq(FactionRoster.subcapital_archetypes(spec), [])


func test_subcapital_faction_roster_excludes_ranked_mix():
	var spec := {
		"pilot_shares": {"ace": 1.0},
		"archetype_shares": {"hornet": 1.0, "condor": 1.0, "orca": 10.0},
	}
	var mix: Dictionary = FactionRoster.mix(spec)
	assert_false(mix.has("orca"), "Sub-capitals should never roll in ranked haven slots")
	assert_eq(FactionRoster.subcapital_archetypes({"outlaw": true, "archetype_shares": {"hornet": 1.0}}), [])
