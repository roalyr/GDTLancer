# Tests for standing dynamics, bounty board, bounty payoff/amnesty, and unified PilotView.

extends GutTest

const Standing = preload("res://src/core/systems/standing.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const Relation = preload("res://src/core/systems/relation.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")
const FittingWindowScene = preload("res://scenes/ui/menus/fitting_window.tscn")

var _saved_bank: int = 0
var _saved_standing: Dictionary = {}
var _saved_bounties: Dictionary = {}
var _saved_claims: Dictionary = {}
var _saved_docked: String = ""


func before_each():
	_saved_bank = GameState.player_bank
	_saved_standing = GameState.player_standing.duplicate()
	_saved_bounties = GameState.player_bounties.duplicate()
	_saved_claims = GameState.player_bounty_claims.duplicate()
	_saved_docked = GameState.player_docked_at
	GameState.player_standing = {}
	GameState.player_bounties = {}
	GameState.player_bounty_claims = {}
	TemplateDatabase.sector_layouts["dbb_sector"] = {
		"havens": [
			{"id": "dbb_violet", "faction": "violet", "services": {}},
			{"id": "dbb_open", "faction": "freeport", "services": {}},
			{"id": "dbb_raiders", "faction": "raiders", "services": {}},
		],
	}


func after_each():
	GameState.player_bank = _saved_bank
	GameState.player_standing = _saved_standing
	GameState.player_bounties = _saved_bounties
	GameState.player_bounty_claims = _saved_claims
	GameState.player_docked_at = _saved_docked
	TemplateDatabase.sector_layouts.erase("dbb_sector")


func _ship(p_faction: String, pos: Vector3, is_player: bool = false) -> RigidBody:
	var body = AgentScript.new()
	body.faction = p_faction
	body.agent_type = "player" if is_player else "npc"
	body.hull_max = 100.0
	body.hull = 100.0
	add_child_autofree(body)
	body.global_transform.origin = pos
	return body


func test_trade_standing_caps_below_friendly_while_escort_patrol_and_bounty_exceed_it():
	GameState.player_standing["verdant"] = 0.0
	Standing.on_player_traded("verdant", 100000)
	assert_almost_eq(Standing.of("verdant"), Constants.STANDING_TRADE_MAX, 0.001, "Trade caps at STANDING_TRADE_MAX")
	assert_lt(Standing.of("verdant"), Constants.STANDING_FRIENDLY, "Trade alone cannot reach FRIENDLY")

	Standing.on_player_escorted("verdant", 2000)
	assert_gt(Standing.of("verdant"), Constants.STANDING_TRADE_MAX, "Escorting pushes past trade cap")
	Standing.on_player_patrolled("verdant", 3600.0)
	Standing.on_player_claimed_bounty("verdant", 2000.0)
	assert_true(Standing.of("verdant") >= Constants.STANDING_FRIENDLY, "Escort + patrol + bounty reach FRIENDLY")


func test_bounty_payoff_direct_broker_and_hostile_amnesty():
	GameState.player_standing["violet"] = -1.0
	GameState.player_bounties["violet"] = 400
	assert_eq(Bounty.payoff_cost("violet", "dbb_violet"), 400, "Direct payoff at posting faction's station")
	assert_eq(Bounty.payoff_cost("violet", "dbb_open"), int(ceil(400.0 * Constants.BOUNTY_BROKER_FEE)), "Broker fee at open haven")
	assert_eq(Bounty.payoff_cost("violet", "dbb_raiders"), 0, "Cannot pay off at outlaw non-broker station")
	assert_true(Relation.is_hostile("player", "violet"))

	GameState.player_bank = 1000
	var err: String = Bounty.pay_off_player_bounty("violet", "dbb_open")
	assert_eq(err, "", "Broker payoff succeeds")
	assert_eq(GameState.player_bank, 1000 - int(ceil(400.0 * Constants.BOUNTY_BROKER_FEE)))
	assert_false(GameState.player_bounties.has("violet"), "Bounty cleared")
	assert_almost_eq(Standing.of("violet"), Constants.BOUNTY_AMNESTY_STANDING, 0.001, "Standing lifted just above HOSTILE")
	assert_false(Relation.is_hostile("player", "violet"), "No longer hostile")
	assert_true(Relation.can_dock("player", "violet"), "Docking access restored")


func test_live_wanted_ships_sorted_by_claimable_payout():
	var player := _ship("player", Vector3.ZERO, true)
	var low := _ship("freeport", Vector3(500, 0, 0))
	low.bounties = {"violet": 200}
	var high := _ship("freeport", Vector3(800, 0, 0))
	high.bounties = {"violet": 900}
	var wreck := _ship("freeport", Vector3(300, 0, 0))
	wreck.bounties = {"violet": 5000}
	wreck.is_wreck = true
	var wanted: Array = Bounty.live_wanted_ships(get_tree(), player)
	assert_eq(wanted.size(), 2, "Excludes player and wrecks")
	assert_eq(wanted[0].ship, high, "Highest payout first")
	assert_eq(wanted[1].ship, low)


func test_fitting_window_has_jobs_and_pilot_tabs_split():
	var player := _ship("player", Vector3.ZERO, true)
	player.fit = {"tools": [], "modules": []}
	player.fit_stats = {}
	var prev_body = GlobalRefs.player_agent_body
	GlobalRefs.player_agent_body = player
	GameState.player_docked_at = "dbb_open"
	var window = FittingWindowScene.instance()
	add_child_autofree(window)
	window.show_view(window.JOBS)
	assert_true(window._jobs_view.visible, "JOBS tab shows JobsView")
	assert_false(window._pilot_view.visible, "PilotView hidden on JOBS tab")
	window.show_view(window.PILOT)
	assert_true(window._pilot_view.visible, "PILOT tab shows shared PilotView")
	assert_false(window._jobs_view.visible, "JobsView hidden on PILOT tab")
	GlobalRefs.player_agent_body = prev_body


func test_bounty_vouchers_accrue_on_kill_and_redeem_direct_or_via_broker():
	var player := _ship("player", Vector3.ZERO, true)
	var prey := _ship("raiders", Vector3(100, 0, 0))
	prey.bounties = {"violet": 500.0}
	GameState.player_bank = 0
	GameState.player_standing["violet"] = 0.0
	var prev_standing: float = Standing.of("violet")
	Bounty.on_kill(player, prey)
	assert_eq(GameState.player_bank, 0, "Kill awards vouchers instead of instant bank credit")
	assert_eq(int(GameState.player_bounty_claims.get("violet", 0)), 500, "Voucher stored under posting faction")
	assert_eq(Bounty.claim_payout("violet", "dbb_violet"), 500, "100% direct turn-in at issuing faction")
	assert_eq(Bounty.claim_payout("violet", "dbb_open"), int(floor(500.0 / Constants.BOUNTY_BROKER_FEE)), "Reduced broker payout at open haven")
	assert_eq(Bounty.claim_payout("violet", "dbb_raiders"), 0, "Cannot redeem at non-broker outlaw station")
	var res: Dictionary = Bounty.redeem_player_claim(player, "violet", "dbb_violet")
	assert_eq(int(res.paid), 500)
	assert_eq(GameState.player_bank, 500, "Redeeming credits bank")
	assert_false(GameState.player_bounty_claims.has("violet"), "Voucher cleared")
	assert_gt(Standing.of("violet"), prev_standing, "Standing granted on voucher turn-in")
