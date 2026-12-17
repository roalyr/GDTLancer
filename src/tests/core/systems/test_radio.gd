# Tests for Radio: speaker cooldowns, urgent bypass, silent factions, call signs, and display names.

extends GutTest

const Radio = preload("res://src/core/systems/radio.gd")


class FakeSpeaker extends Node:
	var faction: String = ""
	var faction_display: String = ""
	var evo_uid: String = ""
	var player_flag: bool = false
	var station_name: String = ""
	var beacon_name: String = ""

	func get_faction_name() -> String:
		return faction_display

	func is_player() -> bool:
		return player_flag


func before_each():
	GameState.reset_state()


func after_each():
	GameState.reset_state()


func test_say_respects_tree_silent_factions_cooldown_and_urgent():
	var off_tree := FakeSpeaker.new()
	off_tree.faction = "verdant"
	autofree(off_tree)
	assert_false(Radio.say(off_tree, "Hello"), "Speaker outside tree cannot transmit")

	var hive := FakeSpeaker.new()
	hive.faction = "xenohive"
	add_child_autofree(hive)
	assert_false(Radio.say(hive, "Chitter"), "Silent faction cannot transmit")

	var speaker := FakeSpeaker.new()
	speaker.faction = "verdant"
	add_child_autofree(speaker)
	watch_signals(EventBus)
	assert_true(Radio.say(speaker, "First"))
	assert_signal_emit_count(EventBus, "radio_message", 1)
	assert_false(Radio.say(speaker, "Too soon"), "Cooldown blocks non-urgent repeat")
	assert_true(Radio.say(speaker, "Mayday", true), "Urgent bypasses cooldown")
	assert_signal_emit_count(EventBus, "radio_message", 2)

	GameState.world_time += Constants.RADIO_SPEAKER_COOLDOWN + 1.0
	assert_true(Radio.say(speaker, "After cooldown"))
	assert_signal_emit_count(EventBus, "radio_message", 3)


func test_call_sign_and_name_of():
	var ship := FakeSpeaker.new()
	ship.faction_display = "Verdant"
	ship.evo_uid = "VE-42"
	autofree(ship)
	assert_eq(Radio.call_sign(ship), "Verdant VE-42")
	assert_eq(Radio.name_of(ship), "Verdant VE-42")

	ship.evo_uid = ""
	assert_true(Radio.call_sign(ship).begins_with("Verdant #"))

	assert_eq(Radio.name_of(null), Strings.t("radio.someone"))

	var player := FakeSpeaker.new()
	player.player_flag = true
	autofree(player)
	assert_eq(Radio.name_of(player), Strings.t("radio.you"))

	var station := FakeSpeaker.new()
	station.station_name = "Elace Home"
	autofree(station)
	assert_eq(Radio.name_of(station), "Elace Home")

	var beacon := FakeSpeaker.new()
	beacon.beacon_name = "East Pass"
	autofree(beacon)
	assert_eq(Radio.name_of(beacon), "East Pass")

	var plain := Node.new()
	plain.name = "PlainNode"
	autofree(plain)
	assert_eq(Radio.name_of(plain), "PlainNode")
