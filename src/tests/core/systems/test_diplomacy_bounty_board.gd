# Tests for standing dynamics, bounty board, bounty payoff/amnesty, and unified PilotView.

extends GutTest

const Standing = preload("res://src/core/systems/standing.gd")
const Bounty = preload("res://src/core/systems/bounty.gd")
const Relation = preload("res://src/core/systems/relation.gd")
const AgentScript = preload("res://src/core/agents/agent.gd")
const BeaconNetworkScript = preload("res://src/scenes/game_world/sector_layout/beacon_network.gd")
const BeaconScript = preload("res://src/scenes/game_world/sector_layout/beacon.gd")
const FittingWindowScene = preload("res://scenes/ui/menus/fitting_window.tscn")
const PilotWindowScene = preload("res://scenes/ui/menus/pilot_window.tscn")

var _saved_bank: int = 0
var _saved_standing: Dictionary = {}
var _saved_bounties: Dictionary = {}
var _saved_claims: Dictionary = {}
var _saved_docked: String = ""
var _saved_patrol: Array = []
var _saved_world_time: float = 0.0


func before_each():
	_saved_bank = GameState.player_bank
	_saved_standing = GameState.player_standing.duplicate()
	_saved_bounties = GameState.player_bounties.duplicate()
	_saved_claims = GameState.player_bounty_claims.duplicate()
	_saved_docked = GameState.player_docked_at
	_saved_patrol = GameState.player_patrol_factions.duplicate()
	_saved_world_time = GameState.world_time
	GameState.player_standing = {}
	GameState.player_bounties = {}
	GameState.player_bounty_claims = {}
	GameState.player_patrol_factions = []
	GameState.world_time = 1000.0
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
	GameState.player_patrol_factions = _saved_patrol
	GameState.world_time = _saved_world_time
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


func _make_network(beacon_name: String = "Alpha Picket", beacon_pos: Vector3 = Vector3(1000, 0, 0)):
	var net = BeaconNetworkScript.new()
	add_child_autofree(net)
	var b = BeaconScript.new()
	b.kind = "patrol"
	b.faction = "violet"
	b.beacon_name = beacon_name
	net.add_child(b)
	b.global_transform.origin = beacon_pos
	net.register(b)
	return {"net": net, "beacon": b}


func test_live_wanted_ships_sorted_by_claimable_payout_and_filtered_by_kind_and_intel():
	var env: Dictionary = _make_network("Delta Relay", Vector3(20000, 0, 0))
	var net = env.net
	var player := _ship("player", Vector3.ZERO, true)
	player.fit_stats = {"sensor_strength": 1.0}
	var low := _ship("freeport", Vector3(200, 0, 0))
	low.bounties = {"violet": 200}
	var high := _ship("freeport", Vector3(300, 0, 0))
	high.bounties = {"violet": 900}
	var unseen := _ship("freeport", Vector3(50000, 0, 0))
	unseen.bounties = {"violet": 5000}
	var sighted := _ship("freeport", Vector3(60000, 0, 0))
	sighted.bounties = {"violet": 1500}
	net.report_bounty_sighting(sighted, "violet", Vector3(20000, 0, 0), true)
	var war_target := _ship("raiders", Vector3(400, 0, 0))
	war_target.ship_template = ShipTemplate.new()
	war_target.ship_template.base_value = 1000
	var wreck := _ship("freeport", Vector3(300, 0, 0))
	wreck.bounties = {"violet": 5000}
	wreck.is_wreck = true

	var posted: Array = Bounty.live_wanted_ships(get_tree(), player, "posted")
	assert_eq(posted.size(), 3, "Includes detected and sighted posted ships, excludes unseen/war/wrecks")
	assert_eq(posted[0].ship, sighted, "Highest payout first (sighted)")
	assert_eq(posted[1].ship, high)
	assert_eq(posted[2].ship, low)
	assert_true(Bounty.format_sighting_text(posted[0]).find("Delta Relay") >= 0, "Shows last-seen landmark")

	var war: Array = Bounty.live_wanted_ships(get_tree(), player, "war")
	assert_eq(war.size(), 1, "War tab lists only war targets")
	assert_eq(war[0].ship, war_target)


func test_bounty_sightings_per_faction_kill_site_and_expiry():
	var env: Dictionary = _make_network("Beacon One", Vector3(5000, 0, 0))
	var net = env.net
	var killer := _ship("freeport", Vector3(5100, 0, 0))
	var victim := _ship("violet", Vector3(5200, 0, 0))
	victim.ship_template = ShipTemplate.new()
	victim.ship_template.base_value = 1000
	Bounty.on_kill(killer, victim)
	victim.is_wreck = true
	var v_seen: Dictionary = net.freshest_bounty_sighting(killer, ["violet"])
	assert_false(v_seen.empty(), "Kill stamps sighting for victim faction")
	assert_eq(v_seen.faction, "violet")
	assert_eq(v_seen.place, "Beacon One")
	assert_true(net.freshest_bounty_sighting(killer, ["verdant"]).empty(), "Other factions do not receive victim faction sighting")

	GameState.world_time += 60.0
	net.report_bounty_sighting(killer, "verdant", Vector3(5000, 0, 0), true)
	var freshest: Dictionary = net.freshest_bounty_sighting(killer, ["violet", "verdant"])
	assert_eq(freshest.faction, "verdant", "Multi-faction lookup picks freshest eligible sighting")

	GameState.world_time += Constants.BOUNTY_INTEL_TTL + 10.0
	net.update_bounty_sightings(get_tree())
	assert_true(net.freshest_bounty_sighting(killer, ["violet", "verdant"]).empty(), "Expired sightings pruned")


func test_player_reports_sightings_only_for_friendly_and_on_duty_factions():
	var env: Dictionary = _make_network("Relay West", Vector3.ZERO)
	var net = env.net
	var player := _ship("player", Vector3.ZERO, true)
	player.fit_stats = {"sensor_strength": 5.0}
	var wanted := _ship("freeport", Vector3(100, 0, 0))
	wanted.bounties = {"violet": 500, "verdant": 500, "freelancers": 500}
	GameState.player_standing = {
		"violet": Constants.STANDING_FRIENDLY,
		"verdant": 0.0,
		"freelancers": -0.8,
	}
	GameState.player_patrol_factions = ["verdant"]
	net.update_bounty_sightings(get_tree())
	assert_false(net.freshest_bounty_sighting(wanted, ["violet"]).empty(), "Reports for FRIENDLY faction")
	assert_false(net.freshest_bounty_sighting(wanted, ["verdant"]).empty(), "Reports for Patrol Duty faction")
	assert_true(net.freshest_bounty_sighting(wanted, ["freelancers"]).empty(), "Does not report for hostile faction")


func test_beacon_network_interest_adds_bounty_lead_bonus():
	var env: Dictionary = _make_network("Picket North", Vector3(1000, 0, 0))
	var net = env.net
	var b = env.beacon
	var wanted := _ship("freeport", Vector3(1050, 0, 0))
	wanted.bounties = {"violet": 500}
	var ship_spec := {"faction": "violet", "job": "patrol", "keen": 1.0}
	var base_interest: float = net.interest(b, ship_spec)
	net.report_bounty_sighting(wanted, "violet", Vector3(1000, 0, 0), true)
	var lead_interest: float = net.interest(b, ship_spec)
	assert_gt(lead_interest, base_interest, "Fresh bounty sighting increases patrol interest at that beacon")


func test_jobs_view_and_pilot_view_three_tabs_and_no_target_button():
	var player := _ship("player", Vector3.ZERO, true)
	player.fit = {"tools": [], "modules": []}
	player.fit_stats = {}
	var prev_body = GlobalRefs.player_agent_body
	GlobalRefs.player_agent_body = player
	GameState.player_docked_at = "dbb_open"
	var fw = FittingWindowScene.instance()
	add_child_autofree(fw)
	fw.show_view(fw.JOBS)
	var jv = fw._jobs_view
	assert_eq(jv._bounty_tab, "vouchers")
	jv._tab_posted.emit_signal("pressed")
	assert_eq(jv._bounty_tab, "posted")
	jv._tab_war.emit_signal("pressed")
	assert_eq(jv._bounty_tab, "war")

	var pw = PilotWindowScene.instance()
	add_child_autofree(pw)
	pw.refresh()
	var pv = pw._pilot_view
	assert_false(pv.has_signal("target_selected"), "No target_selected signal on PilotView")
	pv._on_bounty_tab_pressed("posted")
	assert_eq(pv._bounty_tab, "posted")
	pv._on_bounty_tab_pressed("war")
	assert_eq(pv._bounty_tab, "war")
	GlobalRefs.player_agent_body = prev_body


func test_syndicate_outlaw_bounty_ignored_by_lawfuls_and_rivals_and_friendly_standing_protects():
	var TargetKinds = preload("res://src/core/ui/main_hud/target_kinds.gd")
	var player := _ship("player", Vector3(50000, 0, 0), true)
	var syn_hunter := _ship("syndicate", Vector3.ZERO)
	syn_hunter.ship_template = ShipTemplate.new()
	syn_hunter.ship_template.base_value = 1000
	var fl_hunter := _ship("freeport", Vector3.ZERO)
	fl_hunter.ship_template = ShipTemplate.new()
	fl_hunter.ship_template.base_value = 1000
	var vp_hunter := _ship("verdant", Vector3.ZERO)
	vp_hunter.ship_template = ShipTemplate.new()
	vp_hunter.ship_template.base_value = 1000
	var afv_hunter := _ship("violet", Vector3.ZERO)
	afv_hunter.ship_template = ShipTemplate.new()
	afv_hunter.ship_template.base_value = 1000

	GameState.player_standing = {"freeport": 0.0, "verdant": 0.0, "violet": 0.0, "syndicate": -0.3}
	GameState.player_bounties = {"syndicate": 500.0}
	assert_true(Bounty.is_worth_hunting(syn_hunter, player), "Syndicate enforces its own bounty")
	assert_false(Bounty.is_worth_hunting(fl_hunter, player), "Lawful Freelancers ignore outlaw Syndicate bounty")
	assert_false(Bounty.is_worth_hunting(vp_hunter, player), "Verdant ignores rival/outlaw Syndicate bounty")
	assert_false(Bounty.is_worth_hunting(afv_hunter, player), "Violet ignores rival/outlaw Syndicate bounty")

	# Two-way isolation: outlaw Syndicate also ignores lawful bounties
	GameState.player_bounties = {"freeport": 500.0}
	assert_false(Bounty.is_worth_hunting(syn_hunter, player), "Outlaw Syndicate ignores lawful Freelancers bounty")
	GameState.player_bounties = {"verdant": 500.0}
	assert_false(Bounty.is_worth_hunting(syn_hunter, player), "Outlaw Syndicate ignores lawful Verdant bounty")

	# Friendly standing protection against third-party lawful bounty
	GameState.player_bounties = {"verdant": 500.0}
	GameState.player_standing["freeport"] = Constants.STANDING_FRIENDLY
	assert_false(Bounty.is_worth_hunting(fl_hunter, player), "Friendly Freelancers ignore third-party Verdant bounty")
	GameState.player_standing["freeport"] = 0.0
	assert_true(Bounty.is_worth_hunting(fl_hunter, player), "Neutral Freelancers pursue large enough Verdant bounty")

	# Threshold guard (below BOUNTY_HUNT_SHARE)
	GameState.player_bounties = {"verdant": 100.0}
	assert_false(Bounty.is_worth_hunting(fl_hunter, player), "Small bounty below BOUNTY_HUNT_SHARE ignored")

	# Undetected bounty-only hunter stays neutral across Agent, TargetKinds, and ThreatRing until it detects the player
	var ThreatRing = preload("res://src/core/ui/main_hud/threat_ring.gd")
	GameState.player_bounties = {"verdant": 500.0}
	fl_hunter.fit_stats = {"sensor_strength": 0.1}
	player.global_transform.origin = Vector3(500, 0, 0)
	player.fit_stats = {"sensor_strength": 10.0}
	assert_false(fl_hunter.is_enemy_of(player), "Undetected bounty-only hunter is not an enemy yet")
	assert_eq(TargetKinds.side_of(fl_hunter, player), "neutral", "Undetected bounty-only hunter is neutral on HUD")
	assert_true(ThreatRing.threats(player, [fl_hunter]).empty(), "Undetected bounty-only hunter does not trigger ThreatRing")
	player.global_transform.origin = Vector3(10, 0, 0)
	fl_hunter.fit_stats = {"sensor_strength": 10.0}
	assert_true(fl_hunter.is_enemy_of(player), "Detected bounty hunter becomes an enemy")
	assert_eq(TargetKinds.side_of(fl_hunter, player), "hostile", "Detected bounty hunter turns hostile on HUD")
	assert_eq(ThreatRing.threats(player, [fl_hunter]).size(), 1, "Detected bounty hunter triggers ThreatRing")


func test_cargo_buyback_price_and_no_standing_gain():
	var Market = preload("res://src/core/systems/market.gd")
	var Fitting = preload("res://src/core/systems/fitting.gd")
	var ore := CommodityTemplate.new()
	ore.template_id = "dbb_ore"
	ore.base_value = 100
	var saved_comm: Dictionary = TemplateDatabase.assets_commodities
	TemplateDatabase.assets_commodities = {"dbb_ore": ore}
	TemplateDatabase.sector_layouts["dbb_sector"]["havens"].append({
		"id": "dbb_maker",
		"faction": "violet",
		"services": {"sells": {"dbb_ore": 1.0}, "buys": {}},
	})
	GameState.player_docked_at = "dbb_maker"
	GameState.station_markups["dbb_maker"] = 0.0
	GameState.player_standing["violet"] = 0.0
	var buy_p: int = Market.commodity_buy_price("dbb_ore", "dbb_maker", "violet")
	var back_p: int = Market.commodity_buyback_price("dbb_ore", "dbb_maker", "violet")
	assert_gt(back_p, 0, "Offers buyback for commodity it sells")
	assert_lt(back_p, buy_p, "Buyback is strictly below buy price")
	assert_true(Fitting.is_cargo_buyback("dbb_ore"))

	var player := _ship("player", Vector3.ZERO, true)
	player.cargo_capacity = 100
	player.add_cargo("dbb_ore", 2)
	var prev_standing: float = Standing.of("violet")
	GameState.player_bank = 0
	var hold_res: Dictionary = Market.sell_hold(player, "dbb_maker", "violet")
	assert_eq(int(hold_res.units), 0, "SELL HOLD does not dump buyback-only cargo")
	var err: String = Fitting.sell_cargo(player, "dbb_ore", 1)
	assert_eq(err, "", "Can sell back one unit")
	assert_eq(GameState.player_bank, back_p)
	assert_almost_eq(Standing.of("violet"), prev_standing, 0.0001, "Buyback grants no trade standing")
	TemplateDatabase.assets_commodities = saved_comm


func test_every_standing_faction_has_a_path_to_friendly():
	for faction in TemplateDatabase.factions:
		if not Standing.has_standing(faction):
			continue
		var spec: Dictionary = TemplateDatabase.factions[faction]
		var starts_friendly: bool = float(spec.get("standing", 0.0)) >= Constants.STANDING_FRIENDLY
		var has_escorts: bool = bool(spec.get("escorts", false))
		var has_standing_enemy: bool = not Standing.war_enemies(faction).empty()
		assert_true(starts_friendly or has_escorts or has_standing_enemy, "%s has a reliable path to FRIENDLY" % faction)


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
