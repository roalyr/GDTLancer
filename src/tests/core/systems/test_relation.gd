# Tests for Relation: unified [-1.0, +1.0] diplomacy axis for player and NPC factions.

extends GutTest

const Relation = preload("res://src/core/systems/relation.gd")
const Havens = preload("res://src/core/systems/havens.gd")

var _saved_standing: Dictionary = {}
var _factions: Dictionary = {}


func before_each():
	_saved_standing = GameState.player_standing.duplicate()
	GameState.player_standing = {}
	_factions = {
		"alpha": {"name": "Alpha", "standing": 0.0, "enemies": ["raider"], "rivals": ["beta"]},
		"beta": {"name": "Beta", "standing": 0.5, "enemies": [], "rivals": []},
		"open": {"name": "Open", "standing": 0.8, "enemies": [], "rivals": [], "open_havens": true},
		"raider": {"name": "Raider", "standing": -1.0, "enemies": [], "outlaw": true},
		"grey": {"name": "Grey", "standing": 0.0, "enemies": [], "outlaw": true, "grey_market": true},
		"alien": {"name": "Alien", "standing": 0.0, "enemies": [], "no_standing": true},
	}


func after_each():
	GameState.player_standing = _saved_standing


func test_faction_to_faction_scores_and_docking():
	assert_almost_eq(Relation.score("alpha", "alpha", _factions), Relation.RELATION_OWN, 0.001)
	assert_almost_eq(Relation.score("alpha", "raider", _factions), Relation.RELATION_WAR, 0.001)
	assert_true(Relation.is_hostile("alpha", "raider", _factions))
	assert_true(Relation.is_hostile("raider", "alpha", _factions))
	assert_almost_eq(Relation.score("alpha", "beta", _factions), Relation.RELATION_CLOSED, 0.001)
	assert_false(Relation.is_hostile("alpha", "beta", _factions), "Rivals close docks without open war")
	assert_false(Relation.can_dock("alpha", "beta", _factions))
	assert_false(Havens.welcome_at("alpha", "beta", _factions))
	assert_almost_eq(Relation.score("alpha", "open", _factions), Relation.RELATION_NEUTRAL, 0.001)
	assert_true(Relation.can_dock("alpha", "open", _factions))
	assert_true(Relation.can_dock("grey", "open", _factions))
	assert_true(Relation.can_dock("grey", "", _factions))
	assert_false(Relation.can_dock("raider", "open", _factions))
	assert_almost_eq(Relation.score("alpha", "alien", _factions), Relation.RELATION_CLOSED, 0.001)
	assert_false(Relation.can_dock("alpha", "alien", _factions))


func test_player_standing_uses_same_axis_and_no_standing_stays_neutral():
	assert_almost_eq(Relation.score("player", "beta", _factions), 0.5, 0.001)
	assert_false(Relation.is_hostile("player", "beta", _factions))
	assert_true(Relation.can_dock("player", "beta", _factions))
	assert_true(Relation.is_hostile("player", "raider", _factions))
	assert_false(Relation.can_dock("player", "raider", _factions))
	assert_almost_eq(Relation.score("player", "alien", _factions), Relation.RELATION_NEUTRAL, 0.001)
	assert_false(Relation.is_hostile("player", "alien", _factions), "Aliens rely on territory/grudges, not standing")
	assert_false(Relation.can_dock("player", "alien", _factions), "Player cannot dock at alien stations")
	GameState.player_standing["beta"] = Constants.STANDING_HOSTILE
	assert_true(Relation.is_hostile("player", "beta", _factions))
	assert_false(Relation.can_dock("player", "beta", _factions))
