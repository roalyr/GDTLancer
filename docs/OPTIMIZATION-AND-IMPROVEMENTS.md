# Optimization and Improvements

Actionable performance optimizations (revised from `OPTIMIZATION_DRAFT.md` with review fixes) and feature/UX improvement specs (from `USER-INPUT.md`).

---

## Part 1 — Performance Optimizations

### P1.1 `FrameProfiler` running continuously while debug overlay is hidden

`MainHUD._ready()` unconditionally creates `FrameProfiler`, which sets the `"frame_profiler"` tree meta and hooks `physics_frame` and `idle_frame`. Every `FrameProfiler.begin()` / `end()` across `agent.gd`, `navigation_system.gd`, `tool_controller.gd`, `projectile.gd`, `view_detail.gd`, `engine_exhaust_set.gd`, `sound_effects.gd`, `offscreen.gd`, `ship_controller_ai.gd`, and `main_hud.gd` executes `OS.get_ticks_usec()` and dictionary updates every frame even while `debug_overlay` is hidden.

**Constraint:** Benchmark scripts (`tools/perf_ablation.gd:259`, `tools/fight_bench.gd:114`) read `hud._frame_profiler.report` directly without toggling `debug_overlay`. Keep `_frame_profiler` attached at `_ready()` when `WorldRendering.tool_run(get_tree())` is `true`.

**File:** `src/core/ui/main_hud/main_hud.gd`

```diff
 const FrameProfiler = preload("res://src/core/utils/frame_profiler.gd")
+const WorldRendering = preload("res://src/scenes/game_world/world_rendering.gd")
```

```diff
 func _ready():
-	_frame_profiler = FrameProfiler.new()
-	_frame_profiler.name = "FrameProfiler"
-	add_child(_frame_profiler)
+	if WorldRendering.tool_run(get_tree()):
+		_frame_profiler = FrameProfiler.new()
+		_frame_profiler.name = "FrameProfiler"
+		add_child(_frame_profiler)
 	_frame_governor = FrameGovernor.new()
```

```diff
 func _on_ButtonDebug_pressed() -> void:
 	if not is_instance_valid(debug_overlay):
 		return
 	debug_overlay.visible = not debug_overlay.visible
+	if debug_overlay.visible and not is_instance_valid(_frame_profiler):
+		_frame_profiler = FrameProfiler.new()
+		_frame_profiler.name = "FrameProfiler"
+		add_child(_frame_profiler)
+	elif not debug_overlay.visible and is_instance_valid(_frame_profiler) and not WorldRendering.tool_run(get_tree()):
+		_frame_profiler.queue_free()
+		_frame_profiler = null
 	if is_instance_valid(awareness_zone):
```

---

### P1.2 Uncached `get_nodes_in_group()` calls in physics-step paths

`StepCache.group(tree, name)` avoids allocating a new Array on every `get_nodes_in_group()` call during physics steps, but several physics-step callers still bypass it (and note `StepCache.group()` does not filter freed nodes, so callers should guard `is_instance_valid`).

**File:** `src/core/agents/agent.gd` (`in_territory` is also called from `_process` HUD code, where `StepCache.active()` is `false` and safely falls back to `get_nodes_in_group`)

```diff
 func in_territory(other) -> bool:
 	var territory: float = float(TemplateDatabase.factions.get(faction, {}).get("territory", 0.0))
 	if territory <= 0.0 or other.get("faction") == faction or not is_inside_tree():
 		return false
-	for station in get_tree().get_nodes_in_group("faction_station"):
+	for station in StepCache.group(get_tree(), "faction_station"):
+		if not is_instance_valid(station):
+			continue
 		if station.get("faction") == faction and other.global_transform.origin.distance_to(station.global_transform.origin) <= territory:
 			return true
 	return false
```

**Files:** `src/scenes/game_world/sector_layout/hazard.gd`, `src/scenes/game_world/sector_layout/beacon_network.gd`, `src/modules/piloting/platform_controller.gd`, `src/modules/piloting/ship_controller_ai.gd`, `src/core/systems/offscreen.gd`

```diff
 # Example (preload StepCache if not already present)
+const StepCache = preload("res://src/core/utils/step_cache.gd")
 ...
-	for body in get_tree().get_nodes_in_group("agent_body"):
+	for body in StepCache.group(get_tree(), "agent_body"):
+		if not is_instance_valid(body):
+			continue
```

Sites to convert:
- `src/scenes/game_world/sector_layout/hazard.gd:53` (`_physics_process` -> `"agent_body"`)
- `src/scenes/game_world/sector_layout/beacon_network.gd:109` (`_update` -> `"agent_body"`)
- `src/modules/piloting/platform_controller.gd:115, 150` (`clear_shot`, `_pick_target` -> `"agent_body"`)
- `src/modules/piloting/ship_controller_ai.gd` (add `const StepCache = preload(...)`): lines `275, 442, 491, 504, 1578, 1741, 1791, 1807` (`"agent_body"`), `:1412` (`"mineable"`), and `:1761` (`"loose_lance"`)
- `src/core/systems/offscreen.gd:80, 294` (`"agent_body"`) and `:308` (`"mineable"`)

---

### P1.3 `Evolution` evolution-only work running in play mode (`frozen == true`)

**Constraint:** Do **not** early-return all of `_on_agent_damaged` or `_on_agent_disabled` when `frozen == true`. In play mode, `hud_target_projector.gd:473-478`, `ship_controller_ai.gd:555`, and `pilot_level.gd:98-101` read `renown_of()` / `rank_of()` / `leader_of()` (`damage_dealt`, `kills`), `wallet_of()` reads `bounty`, and `lifetime_of()` scales with renown.

Guard only the evolution-only work (`print_report`, damage `credit` table, territory tracking, genome scoring/archiving/pruning, and `EVO_LOG_LEVEL = 2` stdout spam):

**File:** `src/autoload/Evolution.gd`

```diff
 func _physics_process(delta: float) -> void:
 	if not active or live.empty():
 		return
 	game_time += delta
+	if frozen:
+		return
 	real_time += delta / max(Engine.time_scale, 0.001)
 	if game_time >= _report_due:
 		_report_due = game_time + Constants.EVO_REPORT_INTERVAL
 		print_report()
```

```diff
 func _on_agent_damaged(body, amount, source) -> void:
 	var victim_uid: String = str(body.get("evo_uid")) if is_instance_valid(body) and body.get("evo_uid") != null else ""
 	var source_uid: String = ""
 	if is_instance_valid(source):
 		source_uid = str(source.get("evo_uid")) if source.get("evo_uid") != null and str(source.get("evo_uid")) != "" else ("player" if source.has_method("is_player") and source.is_player() else ("platform:%s" % source.faction if source.get("is_platform") else ""))  # A station's guns: "platform:<faction>" ("platform:" neutral)
 	if live.has(source_uid):
 		live[source_uid].damage_dealt = float(live[source_uid].damage_dealt) + float(amount)
-		if live.has(victim_uid) and live[victim_uid].faction != live[source_uid].faction and float(body.get("hull_max")) > 0.0:
+		if not frozen and live.has(victim_uid) and live[victim_uid].faction != live[source_uid].faction and float(body.get("hull_max")) > 0.0:
 			var share: float = min(float(amount), float(body.hull_max)) / float(body.hull_max)
 			var credit: Dictionary = live[victim_uid].get("credit", {})  # Paid out if it dies (_end_life)
 			credit[source_uid] = float(credit.get(source_uid, 0.0)) + share * float(live[victim_uid].cost)
 			live[victim_uid]["credit"] = credit
```

```diff
 func _on_agent_disabled(body) -> void:
 	if not is_instance_valid(body) or body.get("evo_uid") == null:
 		return
 	var uid: String = str(body.evo_uid)
 	if not live.has(uid):
 		return
 	var killer: String = str(live[uid].get("last_hit_by", ""))
-	_note_territory_death(uid, body, killer)
+	if not frozen:
+		_note_territory_death(uid, body, killer)
```

```diff
 func on_position(body: Node) -> void:
+	if frozen:
+		return
 	var uid: String = str(body.get("evo_uid"))
```

```diff
 func _end_life(uid: String, died: bool, killer: String) -> void:
 	var record: Dictionary = live[uid]
 	live.erase(uid)
 	_bodies.erase(uid)
 	_inside.erase(uid)
+	totals[("deaths" if died else "retired")] = int(totals.get("deaths" if died else "retired", 0)) + 1
+	if frozen:
+		return
 	if died:  # Its attackers still flying get the value they took off it (at most its cost each)
 ...
 	var age: float = game_time - float(record.born)
 	var fitness: float = fitness_of(record, died, age)
 	var entry: Dictionary = genomes.get(record.genome_id, {})
-	totals[("deaths" if died else "retired")] = int(totals.get("deaths" if died else "retired", 0)) + 1
```

```diff
 func _log(level: int, line: String) -> void:
+	if frozen:
+		return
 	if Constants.EVO_LOG_LEVEL >= level:
 		print("[%s] %s" % [_clock(), line])
```

---

### P2.1 Visual effects & docked/wrecked/offscreen ship processing

1. **Effects on hidden/docked/offscreen ships:**
   - `EngineExhaustSet._process()` can return immediately when `not is_visible_in_tree()` (also integrates with User-Input #4 player-only exhaust mode).
   - `HullSmoulderEffect` and `DamageTrailEffect` **must** release their `"hull_smoulder_shown"` / `"damage_trail_shown"` group slots and stop emitting when hidden, and `HullSmoulderEffect` / `FuelLeakEffect` must still age and `queue_free()` on expiry so offscreen/docked ships never leak nodes or starve visible ships of cap slots.
2. **Docked & wrecked `Agent` physics:**
   - `Agent` has **no** `tool_controller` member — look up `get_node_or_null("ToolController")`.
   - Extinguish `afterburner_lit` explicitly (`set_afterburner(false)`) when disabling `Agent._physics_process()` in `dock_at()` and `become_wreck()`, and ensure `Offscreen._set_flown(body, on)` does not re-enable physics when restoring a `docked` or `wreck` body (`Offscreen._dock_at` calls `restore(body)` right after `ai._dock()`).
   - Guard `LanceController._physics_process()` while docked or wrecked.

**Files:** `src/core/agents/effects/engine_exhaust_set.gd`, `hull_smoulder_effect.gd`, `damage_trail_effect.gd`, `fuel_leak_effect.gd`

```diff
 # engine_exhaust_set.gd
 func _process(_delta: float) -> void:
+	if not is_visible_in_tree():
+		return
 	var tree: SceneTree = get_tree()
```

```diff
 # hull_smoulder_effect.gd
 func _process(delta: float) -> void:
 	_age += delta
 	var duration: float = get_duration()
 	if _age >= duration + _embers.lifetime:
 		queue_free()
 		return
+	if not is_visible_in_tree():
+		if is_shown():
+			remove_from_group("hull_smoulder_shown")
+			_sparks.emitting = false
+			_embers.emitting = false
+		return
```

```diff
 # damage_trail_effect.gd
 func _process(delta: float) -> void:
+	if not is_visible_in_tree():
+		if is_shown():
+			remove_from_group("damage_trail_shown")
+			_embers.emitting = false
+		return
 	_check_timer -= delta
```

```diff
 # fuel_leak_effect.gd
 func _process(delta: float) -> void:
 	_age += delta
+	if _age >= Constants.FUEL_LEAK_DURATION + _jet.lifetime:
+		queue_free()
+		return
+	if not is_visible_in_tree():
+		return
 	var pressure: float = get_pressure()
```

**Files:** `src/core/agents/agent.gd`, `src/core/systems/offscreen.gd`, `src/core/agents/components/lance_controller.gd`

```diff
 # agent.gd
 func dock_at(station: Spatial) -> void:
 	if not is_docked:
 		_undocked_collision = [collision_layer, collision_mask]
 	is_docked = true
 	visible = false
+	set_afterburner(false)
+	power = power_max
+	set_physics_process(false)
+	var tools = get_node_or_null("ToolController")
+	if is_instance_valid(tools):
+		tools.deactivate_all("docked")
+		tools.set_physics_process(false)
```

```diff
 # agent.gd
 func undock() -> void:
 	if is_docked and _undocked_collision.size() == 2:
 		collision_layer = _undocked_collision[0]
 		collision_mask = _undocked_collision[1]
 	if is_docked:
 		mode = MODE_RIGID
 		sleeping = false
 	is_docked = false
 	visible = true
+	set_physics_process(true)
+	var tools = get_node_or_null("ToolController")
+	if is_instance_valid(tools):
+		tools.set_physics_process(true)
```

```diff
 # agent.gd
 func become_wreck() -> void:
 	if is_wreck:
 		return
 	is_wreck = true
+	set_afterburner(false)
+	set_physics_process(false)
+	var tools = get_node_or_null("ToolController")
+	if is_instance_valid(tools):
+		tools.deactivate_all("wrecked")
+		tools.set_physics_process(false)
```

```diff
 # offscreen.gd
 func _set_flown(body: Node, on: bool) -> void:
-	body.set_physics_process(on)
+	var active: bool = on and not body.get("is_docked") and not body.get("is_wreck")
+	body.set_physics_process(active)
 	for name in [Constants.AI_CONTROLLER_NODE_NAME, Constants.PLATFORM_CONTROLLER_NODE_NAME, "NavigationSystem", "ToolController"]:
 		var node = body.get_node_or_null(name)
 		if node != null:
-			node.set_physics_process(on)
-			if name == "ToolController" and not on and node.has_method("deactivate_all"):
-				node.deactivate_all("offscreen")
+			var node_on: bool = active or (on and name in [Constants.AI_CONTROLLER_NODE_NAME, "NavigationSystem"] and body.get("is_docked"))
+			node.set_physics_process(node_on)
+			if name == "ToolController" and not active and node.has_method("deactivate_all"):
+				node.deactivate_all("offscreen")
 	for lance in (body.get_lances() if body.has_method("get_lances") else []):
-		lance.set_physics_process(on)
+		lance.set_physics_process(active)
```

```diff
 # lance_controller.gd
 func _physics_process(delta: float) -> void:
+	if not is_instance_valid(_agent) or _agent.is_wreck or _agent.is_docked:
+		return
 	if reload_left > 0.0:
```

---

### P2.2 `MainHUD` brackets/controls while docked & `ThreatWatch` docked scan

Skipping bracket updates in `_update_hud()` while docked without hiding `projected_target_overlay` freezes stale brackets on screen behind the station window. Hide `projected_target_overlay` in `_on_player_docked()` and restore + refresh it in `_on_player_undocked()`. Also skip allocating `agent_body` in `ThreatWatch._process()` while docked or wrecked.

**File:** `src/core/ui/main_hud/main_hud.gd`

```diff
 	var now: int = OS.get_ticks_usec()
 	var dt: float = clamp((now - _hud_last_usec) / 1000000.0, 0.0, 1.0) if _hud_last_usec > 0 else 0.0
 	_hud_last_usec = now
-	_update_route_target_overlay()
-	_update_world_target_overlay(false)
-	_refresh_toggle_button_states()
-	_controls_left -= dt
-	if _controls_left <= 0.0:
-		...
+	var player = GlobalRefs.player_agent_body
+	if not (is_instance_valid(player) and bool(player.get("is_docked"))):
+		_update_route_target_overlay()
+		_update_world_target_overlay(false)
+		_refresh_toggle_button_states()
+		_controls_left -= dt
+		if _controls_left <= 0.0:
+			...
```

```diff
 func _on_player_docked(_location_id):
 	if hud_hidden:
 		set_hud_hidden(false)  # The station window is the HUD's: the dot would sit over it
+	if is_instance_valid(projected_target_overlay):
+		projected_target_overlay.visible = false
 	_dock_location_id = ""
```

```diff
 func _on_player_undocked():
+	if is_instance_valid(projected_target_overlay):
+		projected_target_overlay.visible = not hud_hidden
+		call_deferred("_update_world_target_overlay", true)
 	call_deferred("_update_dock_button_label")
```

**File:** `src/core/systems/threat_watch.gd`

```diff
 func _process(delta: float) -> void:
 	_left -= delta
 	if _left > 0.0:
 		return
 	_left = Constants.THREAT_WATCH_INTERVAL
-	check(GlobalRefs.player_agent_body, get_tree().get_nodes_in_group("agent_body"))
+	var player = GlobalRefs.player_agent_body
+	var active: bool = is_instance_valid(player) and not player.get("is_docked") and not player.get("is_wreck")
+	check(player, get_tree().get_nodes_in_group("agent_body") if active else [])
```

---

### P2.3 `ThreatRing` idle redraws & stuck edge-arrow bug (linked with User-Input #5)

`ThreatRing._process()` currently calls `update()` every frame even with zero threats/partners, while User-Input #5 reports arrows getting stuck on screen when a hostile flickers on/off sensor range edge. Fix both cleanly without leaving stale frames:
1. Track `_had_arrows: bool` so `update()` runs on the transition from arrows-present to empty (`not has_arrows and _had_arrows`), guaranteeing a clearing redraw while skipping all subsequent idle frames.
2. Clear `_threats` on `EventBus.zone_unloading` and when the player is invalid/docked/wrecked.
3. Re-check `player.detects(ship)` and `distance <= Constants.THREAT_RANGE` inside `_draw()` so a hostile that just slipped beyond sensor range disappears on the next frame instead of lingering up to `THREAT_REFRESH_INTERVAL`.
4. To prevent GLES2/Android empty-`_draw()` canvas artifacts, draw arrows on a dedicated child `Control` (e.g. `_canvas`) whose `visible` property toggles `false` when no arrows are drawn (leaving `ThreatRing.visible` controlled solely by `MainHUD.set_hud_hidden()`).

**File:** `src/core/ui/main_hud/threat_ring.gd`

```diff
 var _threats: Array = []  # Hostile ships in range (weak refs)
 var _refresh_left: float = 0.0
+var _had_arrows: bool = false
```

```diff
 func _ready() -> void:
 	mouse_filter = MOUSE_FILTER_IGNORE
 	anchor_right = 1.0
 	anchor_bottom = 1.0
+	EventBus.connect("zone_unloading", self, "_on_zone_unloading")
```

```diff
+func _on_zone_unloading(_zone) -> void:
+	_threats = []
+	if _had_arrows:
+		_had_arrows = false
+		update()
```

```diff
 func _process(delta: float) -> void:
+	var player = GlobalRefs.player_agent_body
+	if not is_instance_valid(player) or player.get("is_docked") or player.get("is_wreck"):
+		_threats = []
+		if _had_arrows:
+			_had_arrows = false
+			update()
+		return
 	_refresh_left -= delta
 	if _refresh_left <= 0.0:
 		_refresh_left = Constants.THREAT_REFRESH_INTERVAL
 		_threats = []
-		for ship in threats(GlobalRefs.player_agent_body, get_tree().get_nodes_in_group("agent_body")):
+		for ship in threats(player, get_tree().get_nodes_in_group("agent_body")):
 			_threats.append(weakref(ship))
-	update()
+	var has_partners: bool = is_instance_valid(GlobalRefs.main_hud) and GlobalRefs.main_hud.has_method("get_partners") and not GlobalRefs.main_hud.get_partners().empty()
+	var has_arrows: bool = not _threats.empty() or has_partners
+	if has_arrows or _had_arrows:
+		_had_arrows = has_arrows
+		update()
```

In `_draw()` (`src/core/ui/main_hud/threat_ring.gd:93-100`), also skip stale weakrefs whose ship dropped out of sensor range since the last refresh:

```diff
 	for ref in _threats:
 		var ship = ref.get_ref()
 		if not _off_screen(camera, view_size, ship):
 			continue
 		var point: Vector3 = Interp.origin(ship)
+		var distance: float = from.distance_to(point)
+		if distance > Constants.THREAT_RANGE or (player.has_method("detects") and not player.detects(ship)):
+			continue
-		var nearness: float = 1.0 - clamp(from.distance_to(point) / Constants.THREAT_RANGE, 0.0, 1.0)
+		var nearness: float = 1.0 - clamp(distance / Constants.THREAT_RANGE, 0.0, 1.0)
```

---

### P2.4 `ViewDetail._check_all()` hidden hosts & per-frame `duplicate()`

`ViewDetail._check_all()` currently duplicates `_ALL.list` **every frame** even when `not zoomed` and no host is due, and still judges hidden hosts (`not _host.visible` when docked or offscreen). Skip hidden hosts and reset `_due = -1.0` so they re-judge immediately when shown again; iterate `_ALL.list` without copying unless items are due or zoomed.

**File:** `src/core/agents/components/view_detail.gd`

```diff
-	for detail in _ALL.list.duplicate():  # A band change may take a host out of the tree
+	var due_list: Array = []
+	for detail in _ALL.list:
 		if not is_instance_valid(detail) or (detail._due > clock and not zoomed):
 			continue
 		if not detail.is_inside_tree() or not is_instance_valid(detail._host):
 			continue
+		if not detail._host.visible:
+			detail._due = -1.0  # Re-judge at once when it becomes visible again
+			continue
+		due_list.append(detail)
+	for detail in due_list:
+		if not (is_instance_valid(detail) and detail.is_inside_tree() and is_instance_valid(detail._host)):
+			continue
 		var camera: Camera = detail._viewport.get_camera()
 		if camera != null:
 			detail._judge(camera)
```

---

### P3 (Low Priority / Deferred)

- **`AmbientMusic._process()`** (`src/scenes/game_world/ambient_music.gd:126-144`): Only iterates 3 `AudioStreamPlayer`s; negligible CPU cost. If cleaned up later, guard `if next_gain == _gain[key]: continue` or turn off `_process` when steady and re-enable on `follow_sector` / `_on_threat_level_changed` / `Settings.changed`.
- **`OrbitCamera._physics_process()`** (`src/scenes/camera/orbit_camera.gd:148-154`): Single `Settings.get_option("dynamic_camera")` dictionary read per physics step has negligible cost. If removed, remember to initialize `_position_controller.dynamic = bool(Settings.get_option("dynamic_camera"))` and `_rotation_controller.set_loose(_position_controller.dynamic)` in `OrbitCamera._ready()`, otherwise `"dynamic_camera"` starts disabled.

---

## Part 2 — Feature & UX Improvements (`docs/USER-INPUT.md`)

### UI-1. Approach stops on arrival for non-ship targets; holds range for live ships

**User request:** Approaching a non-ship object should trigger the controller to stop when the target is reached; approaching a ship should keep staying at range.

**Current code:** `src/core/agents/components/navigation_system/command_approach.gd:57-67` sets `cmd["holding"] = true` and remains in `CommandType.APPROACH` indefinitely, matching `_target_velocity` even for stations, asteroids, beacons, wrecks, and ore chunks.

**Design & pitfalls:**
- **Do not check `target_node is RigidBody`** to detect ships — wrecks and ore chunks are also `RigidBody` nodes. Use `target_node.has_method("get_faction_color") and not target_node.get("is_wreck")` (matching `TargetKinds.kind_of()`).
- Check whether `ShipControllerAI._process_salvage` (`src/modules/piloting/ship_controller_ai.gd:1079, 1096`) relies on `command_approach(wreck/chunk)` re-closing if a wreck/chunk drifts away while salvaging. Either:
  - **Option A (cleanest):** Add an optional `stop_on_arrival: bool = false` flag to `set_command_approach` / `command_approach` (`PlayerControllerShip` passes `true` for non-live-ships, or `command_approach.gd` defaults non-ship player commands to `set_command_stopping()`), keeping AI salvage pursuit intact if needed; or
  - **Option B (global):** In `command_approach.gd`, when `distance < hold_distance` and target is not a live ship, emit `agent_reached_destination` and call `_nav_sys.set_command_stopping()` (verifying `ShipControllerAI` re-issues approach if salvage moves out of tether/harpoon range).

**Files:** `src/core/agents/components/navigation_system/command_approach.gd`, `src/core/agents/components/navigation_system.gd`, `src/modules/piloting/player_controller_ship.gd`

---

### UI-2. HUD damage-taken indicator (works with FX & hit effects disabled)

**User request:** Implement a HUD element indicating that damage is being taken (awareness when FX and hit effects are disabled).

**Current code:** `AwarenessZone`'s `Hull` `HudBar` (`scenes/ui/hud/awareness_zone.tscn:98`) has `flash_on_drop = true` (`HUD_BAR_FLASH_TIME = 0.8 s`), which is small and easy to miss in peripheral vision. `EventBus` already emits `agent_damaged(body, amount, source)` for all damage sources (weapons, impacts, and `source == null` for radiation hazards).

**Design:**
- Add a lightweight pure-2D `DamageIndicator` `Control` in `MainHUD` (`mouse_filter = MOUSE_FILTER_IGNORE`, hidden/disabled `_process(false)` when idle so zero cost when not taking damage).
- Connect `EventBus.agent_damaged` in `DamageIndicator`:
  - Ignore unless `body == GlobalRefs.player_agent_body` and `amount > 0.0`.
  - Compute intensity from `clamp(amount / max(body.hull_max, 1.0) * scale, 0.25, 1.0)` (capped at `1.0` so rapid laser ticks accumulate smoothly).
  - If `is_instance_valid(source)` and `source is Spatial`, record the source direction relative to `GlobalRefs.main_camera` (using `ThreatRing.screen_direction`) to show a directional screen-edge vignette/arc toward the attacker; if `source == null` (radiation hazard), pulse the full screen border.
  - Fade intensity to `0.0` over ~`0.45 s` in `_process(delta)`, then call `set_process(false)` and one final clearing `update()`.
- Pure 2D `draw_*` / `ColorRect` edge gradient works independently of `Settings` `"hit_effects"` and `"particles"`.

**Files:** new `src/core/ui/main_hud/damage_indicator.gd`, `src/core/ui/main_hud/main_hud.gd`

---

### UI-3. Rework environment for less contrast and better visibility

**User request:** Rework environment for less contrast and better visibility.

**Current code findings:**
- `project.godot:310, 332`: GLES2 renderer with `quality/depth/hdr=false` (so `Environment` HDR tonemapping is inactive).
- `assets/art/environments/global_environment.tres:8-14`:
  - `ambient_light_color = Color(0.0823529, 0.0666667, 0.0960784, 1)` (~8% brightness — shadow sides of hulls and asteroids crush into near-black).
  - `glow_strength = 1.33`, `glow_intensity = 0.5`, `glow_blend_mode = 0` (Additive — blows out bright highlights against the dark background).
- Star lights (`scenes/levels/sectors/*/star_*/*.tscn`): `OmniLight` with `light_energy = 1.5` (e.g. `star_cob`, `star_lywin*`, `star_vidr`), creating stark 1.5 vs 0.08 directional contrast.

**Design:**
- Raise `ambient_light_color` in `global_environment.tres` (and `ambient_light_energy` if needed) into a neutral cool-grey/slate range (e.g., `~0.20–0.28`) so unlit sides of hulls, stations, and asteroids remain readable against space without washing out silhouettes.
- Moderate star `OmniLight` `light_energy` (e.g., `1.0–1.2`) across sector star scenes so lit sides don't clip while shadow sides are lifted.
- Soften glow in `global_environment.tres`: reduce `glow_strength` (e.g., `~0.9–1.05`) and/or switch `glow_blend_mode` from `0` (Additive) to `1` (Screen) or `2` (Softlight) so highlights bloom gently instead of clipping.
- Verify across bright and dark sectors (`sector_elace`, `sector_vidr`, `sector_cob`, `sector_lywin`) and on placeholder + xenohive hulls.

**Files:** `assets/art/environments/global_environment.tres`, `scenes/levels/sectors/*/star_*/*.tscn`

---

### UI-4. Engine exhaust option — add "Player Only" mode

**User request:** Engine exhaust option — player ship only.

**Current code:** `Settings` `"engine_exhausts"` (`src/autoload/Settings.gd:63`) is a `bool` (`true`/`false`), toggling `EngineExhaustSet` for all ships (`agent.gd:1319`, `engine_exhaust_set.gd:68`, `options_window.gd:32`). Missiles always keep their plumes.

**Design:**
- Replace bool `"engine_exhausts"` with a 3-way option in `Constants`:
  - `ENGINE_EXHAUST_MODES = ["all", "player", "off"]` (default `"all"` or `"player"`).
  - In `Settings.load_file()`, migrate legacy bool values (`true -> "all"`, `false -> "off"`).
- Update `EngineExhaustSet._show_setting()` and `Agent._step()` (`src/core/agents/agent.gd:1319`) via a small helper (e.g. `Settings.exhausts_shown_for(agent)`):
  - `"all"`: `true` for all ships.
  - `"player"`: `true` only when `is_instance_valid(agent) and agent.has_method("is_player") and agent.is_player()` (NPC ships hide exhausts, disable `EngineExhaustSet._process()`, and skip `_engine_thrust` computation in `Agent._step()`).
  - `"off"`: `false` for all ships.
  - Missiles (hosts without `get_engine_thrust`) continue keeping plumes on.
- Update `OptionsWindow` (`OPTIONS["ButtonExhausts"] = ["engine_exhausts", "ENGINE_EXHAUST_MODES"]`) and localization strings (`options.engine_exhausts.*`).

**Files:** `src/autoload/Constants.gd`, `src/autoload/Settings.gd`, `src/core/ui/options_window/options_window.gd`, `src/core/agents/effects/engine_exhaust_set.gd`, `src/core/agents/agent.gd`, localization files (`database/strings/` or `assets/strings/`).

---

### UI-5. Radial hostile arrow stuck at sensor range edge

**User request:** Radial hostile arrow sometimes gets stuck when a hostile appears and disappears on the edge of sensor range until another hostile resets the arrows.

**Root cause & fix:** See **P2.3** (`src/core/ui/main_hud/threat_ring.gd`). Two mechanisms cause this:
1. If `_process()` skips `update()` on empty arrays without clearing the previous draw, or if GLES2 retains the last canvas buffer on an empty `_draw()`, the last arrow remains frozen on screen until another hostile triggers a redraw. Using `_had_arrows` (and/or toggling a child draw-canvas `Control.visible = false` when empty) guarantees a clean clear.
2. Between `THREAT_REFRESH_INTERVAL` (`0.27 s`) ticks, `_draw()` did not re-verify `player.detects(ship)` or `THREAT_RANGE`; checking both in `_draw()` drops edge-flickering ships immediately.

---

### UI-6. Color-coded local ship indicators (`HudPips`) + overflow numeric mode & Settings toggle

**User request:** Color the HUD local-space ship squares the same way as brackets (green for allies, violet for non-aggressive xenohive, red for hostiles, white for neutrals). Add an overflow guard replacing pips with two-digit numbers spaced apart when too many ships would overflow the HUD zone, plus a Settings toggle.

**Current code:**
- `AwarenessZone.ships_seen()` (`src/core/ui/main_hud/awareness_zone.gd:213-224`) only returns `[seen, hostile]`.
- `HudPips` (`src/core/ui/main_hud/hud_pips.gd`) only draws filled `hostile_color` squares and outlined white squares up to `most` (`12`) + `"+"`.
- `TargetKinds.color_of()` (`src/core/ui/main_hud/target_kinds.gd:78`) always returns `COLOR_UI_XENOHIVE` (purple) for xenohive ships, even when hostile — whereas `ships_seen` needs **red** for hostile xenohive and **violet** for non-aggressive xenohive.

**Design:**
- Update `AwarenessZone.ships_seen(player, bodies)` to return counts per category (ordered by urgency):
  - `hostile`: `body.is_enemy_of(player)` (red `COLOR_UI_TARGET_HOSTILE`, includes hostile xenohive).
  - `xenohive`: `TargetKinds.is_xenohive(body)` and not hostile (violet `COLOR_UI_XENOHIVE`).
  - `allied`: `TargetKinds.side_of(body, player) == "allied"` (green `COLOR_UI_TARGET_ALLIED`).
  - `neutral`: remaining live detected ships (white `COLOR_UI_TARGET_SIDE_NEUTRAL`).
  - All colors passed through `TargetKinds.graded(...)` so HUD presets still apply.
- Update `HudPips`:
  - Draw pips in order `[hostile, xenohive, allied, neutral]` (solid/outlined consistently, e.g. filled for hostile/xenohive/allied or filled hostile + colored outlines/squares).
  - Compute available width (`rect_size.x` / step) vs. total ships and `most`: switch to **numeric mode** automatically when total exceeds `most` (or available width), OR always when `Settings` option `"ship_indicators" == "numbers"`.
  - In numeric mode, draw spaced 2-digit colored counts (`"%02d"`, capped `"99"` or `"99+"`) for non-zero buckets (or fixed-order slots with spacing) in each bucket's color (`hostile`, `xenohive`, `allied`, `neutral`).
- Add `"ship_indicators"` (`["pips", "numbers"]`) to `Constants`, `Settings.DEFAULTS` (`"pips"`), `OptionsWindow` (`interface` tab), and strings.

**Files:** `src/core/ui/main_hud/awareness_zone.gd`, `src/core/ui/main_hud/hud_pips.gd`, `src/autoload/Constants.gd`, `src/autoload/Settings.gd`, `src/core/ui/options_window/options_window.gd`

---

### UI-7. Xenohive patrols away from hive + active miners and scavengers

**User request:** Need xenohive patrols away from the hive to test neutrality when territory is not trespassed; xenohive should also actively use miners and scavengers instead of idling.

**Current code root causes:**
1. **`database/factions/xenohive.tres:28-37`:** `archetype_shares` only has `fighter_*` (`0.8`) and `scavenger_*` (`0.2`) — **zero `prospector_*` archetypes**, so xenohive never spawns miners.
2. **`src/modules/piloting/ship_controller_ai.gd:1919-1920`:** `roams()` returns `not _havens.empty() and not _havens.get("territorial", false) and BeaconNetwork.of(agent_script) != null`. Because `xenohive` has `territory = 5000.0`, **every** xenohive ship has `roams() == false`.
3. **`src/modules/piloting/ship_controller_ai.gd:1872-1873`:** `_pick_patrol_destination()` branches on `_havens.get("territorial", false)` and locks patrol points to a `5000 m` sphere around the hive — so fighters never patrol outside territory, and scavengers/miners never range out to wrecks or asteroid fields.
4. **`src/core/systems/bounty.gd:29-37`:** `Bounty.pays(faction, ship)` returns `true` for any faction not at war with `xenohive` (and `xenohive` has `enemies = []`). Thus a xenohive ship **can** still turn hostile outside its territory if a ship carries a human-posted bounty (`Bounty.is_worth_hunting` in `Agent.is_enemy_of`).

**Design:**
- **`database/factions/xenohive.tres`:** Add `prospector_light` / `prospector_medium` (and optionally `prospector_heavy`) to `archetype_shares` so xenohive spawns active miners alongside fighters and scavengers. Consider increasing hive ship counts in `sector_elace_layout.tscn` / `sector_vidr_layout.tscn` from `3` to `4–5` so hive defense and roaming patrols/workers both appear reliably.
- **`src/modules/piloting/ship_controller_ai.gd`:**
  - Differentiate **hive defense** vs. **roaming patrols & workers** for territorial factions:
    - Prospectors (`is_prospector()`) and scavengers (`_can_salvage()`) should return `true` from `roams()` (or actively search fields/wrecks across the sector) so they mine asteroid fields and salvage battlefields, returning to the hive to deposit.
    - Allow a share of xenohive fighters (or fighters beyond a base hive guard count / non-guard role) to roam sector beacons (`roams() == true`), while remaining fighters guard the 5 km `territory` sphere. Outside `territory`, those roaming xenohive patrols remain neutral unless attacked (`_grudges`) or provoked.
- **`src/core/systems/bounty.gd`:** Decide whether xenohive should ignore human-posted bounties (`if TemplateDatabase.factions.get(own, {}).get("no_standing", false): return false` in `Bounty.pays` or `is_worth_hunting`). Blocking bounty-hunting for `no_standing` / territorial factions ensures xenohive patrols outside their territory are strictly neutral unless attacked or trespassed.
- **`src/core/ui/main_hud/target_kinds.gd`:** Verify `side_of()` / `color_of()` behavior: `color_of()` already colors xenohive purple (`COLOR_UI_XENOHIVE`), while `ThreatRing` / `AwarenessZone` (per UI-6) should treat `is_enemy_of(player)` as hostile (red) when trespassing or provoked and non-aggressive xenohive as violet.

**Files:** `database/factions/xenohive.tres`, `src/modules/piloting/ship_controller_ai.gd`, `src/core/systems/bounty.gd`, `scenes/levels/sectors/sector_elace/sector_elace_layout.tscn`, `scenes/levels/sectors/sector_vidr/sector_vidr_layout.tscn`

---

## Part 3 — Test & Tooling Impact

### Impact on existing tests & tools (Part 1 optimizations)
- **`tools/perf_ablation.gd` & `tools/fight_bench.gd`:** Preserved by keeping `FrameProfiler` active in `MainHUD._ready()` when `WorldRendering.tool_run(get_tree())` is `true` (P1.1).
- **`test_evolution.gd`:** Frozen-world tests flip `Evolution.frozen = false` before `_end_life()`, and `test_a_play_save_holds_no_evolution_and_reloads_archetypes_from_their_presets` only uses `begin_life()`, `serialize()`, and `deserialize()`. Keeping `damage_dealt` / `kills` / `bounty` active in play mode (P1.3) keeps renown/leader/wallet tests intact.
- **`test_hardpoints.gd`:** Runs `EngineExhaustSet` under an in-tree visible `FakeShip`, so `is_visible_in_tree()` is `true` (P2.1).
- **`test_tool_controller.gd`:** Calls `become_wreck()` expecting tools to stop firing, matching `deactivate_all("wrecked")` + `set_physics_process(false)` (P2.1).
- **`test_threat_ring.gd` & `test_threat_watch.gd`:** Call static helpers or `check()` with `_process` disabled (P2.2, P2.3).
- **`test_step_cache.gd`:** `StepCache.active()` is `false` in GUT tests, so `StepCache.group()` falls back to fresh group queries (P1.2).
- **`test_main_hud_projected_targeting.gd`:** Calls `hud._update_world_target_overlay()` directly while undocked (P2.2).
- **`test_view_band.gd`, `test_mesh_lod.gd`, `test_hull_scars.gd`:** Attach `ViewDetail` to visible in-tree `Spatial` hosts (P2.4).

### Tests to add or update when implementing Part 1 & Part 2
- **Part 1:**
  - `test_evolution.gd`: verify `frozen == true` updates `damage_dealt`/`kills`/`bounty` while skipping `credit`, `_note_territory_death`, genome archiving, and `_prune_genomes()`.
  - `test_offscreen.gd`: verify `Offscreen._dock_at()` + `restore()` leaves docked/wrecked physics disabled and effect slots released.
  - `test_view_band.gd`: verify `ViewDetail._check_all()` skips hidden hosts and resets `_due` so becoming visible updates immediately.
- **Part 2:**
  - `test_navigation_system.gd`: verify `command_approach` stops on arrival for non-ship targets (`StaticBody`, wrecks, chunks) and holds range for live ships.
  - `test_threat_ring.gd`: verify `_had_arrows` clears properly when threats leave sensor range or player docks/unloads.
  - `test_awareness_zone.gd`: verify 4-bucket `ships_seen` counts (`hostile`, `xenohive`, `allied`, `neutral`), `HudPips` overflow switch to 2-digit numbers, and `"ship_indicators"` setting toggle.
  - `test_options_window.gd` / `test_hardpoints.gd`: verify 3-way `"engine_exhausts"` (`"all"`, `"player"`, `"off"`) and legacy bool migration.
  - `test_ship_controller_ai.gd` / `test_bounty.gd`: verify xenohive prospectors/scavengers/patrols roam outside `territory` and remain neutral when unprovoked and outside hive territory.

---

## Part 4 — Performance Analysis of Recent Features (Phases 1–6 & HUD Markers)

Analysis of the changes introduced across Phases 1–6 (`f18df816` through `9bb789af`) and the HUD marker scaling pass (`2ae294ee`), ranked by expected runtime impact on Android and headless evolution runs.

### P4.1 `ShipControllerAI.find_subcapital_leader()` $O(N^2)$ scan of `"agent_body"` with `log()` and `get_node_or_null()`

`ShipControllerAI.get_leader()` (`src/modules/piloting/ship_controller_ai.gd:609-617`) now calls `find_subcapital_leader()` (`:582-605`), which is invoked from `_think()` / `_pick_patrol_destination()`. Every non-subcapital ship iterates **every** node in `StepCache.group(tree, "agent_body")` and, for each same-faction ship, calls:
1. `is_subcapital(ship)` (`:557-563`) -> `ShipLaws.weight_class(float(tpl.mass) / Constants.LAW_SHIP_REF_MASS)` (`log()` + division + table scan).
2. `_wing_role_of(ship)` (`:566-577`) -> `ship.get_node_or_null(Constants.AI_CONTROLLER_NODE_NAME)` on every candidate.

Because there are at most **1 sub-capital per faction** in play (`_top_up_subcapitals()`), scanning all `N` bodies (including drones, fighters, traders, prospectors, and wrecks) is $O(N^2)$ across the sector when $O(F)$ (where $F \le 4$ factions) suffices.

**Fixes:**
- Tag sub-capitals in a `"subcapital"` group (and cache `is_subcapital` / `weight_class` on `Agent` once in `initialize()`), then iterate `StepCache.group(tree, "subcapital")` instead of `"agent_body"`.
- Cache the resolved `_subcapital_leader` on `ShipControllerAI` with a short TTL (e.g. `2.0–5.0 s`) or clear only when invalid/wrecked, avoiding repeated scans during patrol ticks.

---

### P4.2 Repeated `TargetMarker.ship_scale_for()` (`ShipLaws.weight_class()` / `log()`) in `ProjectedTargetBracket`

`ProjectedTargetBracket._apply_bracket_style()` (`src/core/ui/main_hud/projected_target_bracket.gd:171-172`) calls `TargetMarker.ship_scale_for(target_ref)` (`src/core/ui/main_hud/target_marker.gd:34-41`), which recomputes `ShipLaws.weight_class(float(tpl.mass) / Constants.LAW_SHIP_REF_MASS)` (including `log()` and `PRESET_WEIGHT_CLASSES` iteration) whenever bracket style is refreshed across all visible ships on screen.

**Fixes:**
- Cache `weight_class: String` (or `hud_mark_scale: float`) once on `Agent` / `ShipTemplate` rather than recomputing `log()` per bracket update.
- Cache `_cached_mark_scale` inside `ProjectedTargetBracket` when `target_ref` is assigned (`set_target()`).

---

### P4.3 Per-frame `distance_to()` (`sqrt`) and node lookups in `MainHUD._update_tool_buttons()`

In `src/core/ui/main_hud/main_hud.gd:723-728` and `791-799`, `_update_tool_buttons()` runs every frame for up to `10` mounted tool slots (`LAW_MAX_TOOL_SLOTS = 10`). For each slot:
- `button.get_node("Label")`, `_tool_bar(button)` (`button.get_node_or_null("Bar")`), and `_tool_range_pip(button)` (`button.get_node_or_null("RangePip")`) perform scene-tree name lookups every frame.
- `_weapon_in_range()` computes `player.global_transform.origin.distance_to(_current_target.global_transform.origin)` (`sqrt`) independently for each weapon slot, even though the player-to-target distance is identical for all 10 slots on that frame.

**Fixes:**
- Compute `var target_dist: float = player.global_transform.origin.distance_to(_current_target.global_transform.origin)` once before the slot loop (only when `is_instance_valid(_current_target) and _current_target is Spatial`), and pass `target_dist` into `_weapon_in_range()`.
- Cache each button's `Label`, `Bar`, and `RangePip` references when the button is built/configured instead of calling `get_node` / `get_node_or_null` 30 times per frame.

---

### P4.4 `TradeRoutesView.build_rows()` dynamic `load()` and Control node thrashing

In `src/core/ui/helpers/trade_routes_view.gd:71-140`:
- `build_rows()` calls `load("res://src/core/ui/helpers/trade_routes_view.gd")` on every invocation inside `rows.sort_custom(...)`, and iterates every sector $\times$ haven $\times$ commodity recalculating `Market.commodity_buy_price()` / `commodity_sale_price()` and `Standing.label()` from scratch on every filter button click.
- `refresh()` calls `queue_free()` on every row `HBoxContainer` (each with 6 `Label` children) and allocates fresh `HBoxContainer` + 6 `Label` nodes every time a filter cycles (`_cycle_sector`, `_cycle_commodity`, `_toggle_access`). On mobile (`Android`), freeing and instantiating hundreds of `Label` controls causes noticeable UI stutter when toggling filters.

**Fixes:**
- Use `sort_custom(self, "_sort_rows")` on a cached `TradeRoutesView` helper/instance or a preloaded script constant instead of `load("res://...")` inside `build_rows()`.
- Build and sort the full station-commodity table once when `MapWindow` (`TRADES` tab) or `FittingWindow` (`TRADES` tab) opens, and filter the cached `Array` in-memory on filter clicks.
- Reuse/pool existing row containers (update `.text` and `.visible`) rather than `queue_free()` + `new()` on every filter toggle.

---

### P4.5 `AgentSystem.clear_old_wrecks()` unconditional sort & uncached `"agent_body"` / `Settings` reads

In `src/core/systems/agent_system.gd:343-385` (called every `1.0 s` by `_respawn_timer`):
- Calls `get_tree().get_nodes_in_group("agent_body")` (allocating an array), sorts both `loose` and `wrecks` (`sort_custom(self, "_older_wreck_first")`) unconditionally even when `loose.size() <= Constants.LANCE_LOOSE_MAX` and `wrecks.size() <= looted_cap`, and queries `Settings.get_option("max_wrecks")` every tick.

**Fixes:**
- Guard both `loose.sort_custom(...)` and `wrecks.sort_custom(...)` behind `loose.size() > Constants.LANCE_LOOSE_MAX` and `wrecks.size() > looted_cap` so zero sorting runs in the common case.
- Cache `_max_wrecks` in `AgentSystem` and update it via `Settings.connect("changed", ...)` (and reuse `StepCache.group` if moved into physics tick, or keep the 1 Hz timer with early exit).

---

### P4.6 `MapWindow._refresh_radio()` allocating up to 50 `Label` nodes per open

In `src/core/ui/map_window/map_window.gd:274-288`, `_refresh_radio()` frees all existing children in `_radio_box` and instantiates up to `Constants.RADIO_LOG_MAX` (`50`) separate `Label` nodes with `autowrap = true` every time the `RADIO` tab is opened.

**Fix:**
- Render the radio history inside a single `Label` (or `RichTextLabel`) using `PoolStringArray(reversed_lines).join("\n")`, eliminating 49 Control allocations and layout passes per tab switch.

---

### P4.7 `ShipFit.compute_stats()` per-slot bucket allocation

In `src/core/systems/ship_fit.gd:182`, `compute_stats()` iterates `Constants.MODULE_STACK_PENALTY_STATS` (`sensor_strength`, `damper_mass`) and allocates bucket arrays even when `modules` has 0 or 1 module affecting that stat.

**Fix:**
- Skip `stacked_sum()` when a stat bucket has `size() <= 1` (single value needs no sort or diminishing-returns loop) and only allocate buckets for stats actually present on the fitted modules.

---

### P4.8 Priority Summary & Synergy with Part 1

| ID | Target | Impact Area | Complexity | Expected Gain |
| :--- | :--- | :--- | :--- | :--- |
| **P4.1** | `ShipControllerAI.find_subcapital_leader()` | Sector AI / Physics FPS & Evo Sim | Low | Eliminates $O(N^2)$ scan + `log()` + `get_node_or_null()` per ship |
| **P4.3** | `MainHUD._update_tool_buttons()` | Main HUD `_process` (Android FPS) | Low | Cuts 10× `sqrt` + ~30 `get_node` lookups/frame to 1 `sqrt` + 0 lookups |
| **P4.4** | `TradeRoutesView` | Map / Docked UI responsiveness | Medium | Eliminates filter-click UI hitching from hundreds of `Label` allocations |
| **P4.2** | `ProjectedTargetBracket` / `TargetMarker` | HUD brackets (Android FPS) | Low | Removes repeated `log()` weight-class computation per bracket |
| **P4.5** | `AgentSystem.clear_old_wrecks()` | 1 Hz sector tick | Trivial | Skips array sorts when below `max_wrecks` / `LANCE_LOOSE_MAX` |
| **P4.6** | `MapWindow._refresh_radio()` | Map `RADIO` tab open | Trivial | Replaces 50 `Label` nodes with 1 `Label` |
| **P4.7** | `ShipFit.compute_stats()` | Fitting / spawn stats | Trivial | Fast-path for 0–1 stacked modules |

> **Synergy with Part 1:** Implementing **P4.1** alongside **P1.2** (`StepCache.group`) and **P1.3** (`Evolution` frozen-mode guard) removes the heaviest per-ship physics-step overhead in populated sectors with sub-capital wings, while **P4.2 + P4.3** pair directly with **P2.1** to keep Android HUD frame times low during large fleet engagements.
