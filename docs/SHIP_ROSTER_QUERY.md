# Global Ship Roster Review — Iteration 2 (15-Ship Baseline)

> **Status:** Implemented (Phases A & B). All 15 canonical ship models, `Model (Class)` display format, `hull_line`/`hull_class`/`weight_class`/`default_role` taxonomy, archived variants in `tools/data/ship_designs/archive/`, and per-roster-entry `add_parts`/`remove_parts` equipment overrides are live.

> **Purpose:** Distill GDTLancer's ship roster into a clean, extensible **Model + Class + Default Equipment + Role** architecture (**Option B — Clean Model-ID Migration**), starting with **one ship per tier** across **3 Hull Lines × 5 Weight Classes (15 baseline ships)**.
>
> **Locked Decisions:**
> - **Architecture (Option B):** Replace compound role-weight IDs (`fighter_light`, `trader_medium`) with clean model IDs (`design_<model>.tres`, `preset_ship_archetype_<model>.tres`) carrying explicit `model_name`, `hull_line`, `hull_class`, `weight_class`, and `default_role`.
> - **Baseline Scope:** **15 ships** (Combat, Industrial, Logistics × `light`, `medium`, `heavy`, `superheavy`, `subcapital`). **Recon / EW** is postponed; **Evolution engine rework** is postponed.
> - **One ship per tier** for this baseline pass; faction-specific fit/role overrides stay separate.

---

## Baseline 3×5 Hull Matrix

| Hull Line | `light` | `medium` | `heavy` | `superheavy` | `subcapital` |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Combat** | Interceptor | Corvette | Frigate | Gunship | Cruiser |
| **Industrial** | Skiff | Cutter | Tug | Barge | Carrier |
| **Logistics** | Shuttle | Transport | Freighter | Hauler | Bulk Freighter |

---

## Section 1: Naming Convention & Asset Cleanup

#### Q1.1 — How should ships display in the UI (HUD, Store, Map, Info)?
- [ ] **Option A (`Model + Class`):** e.g., `Kestrel Interceptor`, `Badger Tug`, `Mule Hauler`
- [x] **Option B (`Model (Class)`):** e.g., `Kestrel (Interceptor)`, `Badger (Tug)`
- [ ] **Option C (`Model` only in short labels, `Model — Class` in details):** e.g., `Kestrel` on HUD bracket, `Kestrel — Interceptor` in Fitting/Info

> Notes / Naming Rules:
> 

#### Q1.2 — What should happen to the 8 extra existing designs/scenes (`raider_*`, `scavenger_*`)?
Since Combat and Industrial each unify two existing lines (`fighter_*` + `raider_*`, `prospector_*` + `scavenger_*`) into 1 hull per tier:
- [ ] **Option A (Keep 3D scenes, retire extra `.tres`):** Pick the best 3D `.tscn` scene for each of the 15 slots, keep unused `.tscn` files in `scenes/prefabs/ships/placeholders/` for future 2nd-line hulls, and remove the 8 redundant `design_*.tres` + compiled archetype files.
- [ ] **Option B (Archive unused `.tres`):** Same as A, but move unused `design_*.tres` into an archive/reference folder instead of deleting.

> Notes:
> Delete unused scenes (they are placeholders of no value), preserve designs renamed to match their class, they will be used for new ships later.

---

## Section 2: The 15 Baseline Ships (Fillable Spec Cards)

For each slot, pick the base design/3D scene (or mix), assign a **Model ID** (lowercase slug, e.g. `kestrel`), **Model Name** (`en` / `uk`), **Default Role**, and any **Fit / Description** tweaks.

---

### 2.1 Combat (5 Ships)

#### 1. **Interceptor** (`combat` / `light`)
- **Candidate Bases:**
  - (use) `fighter_light` (*Skirmisher*, `fighter_light.tscn`): Laser + 2× Light Cannon + Power Cell. Fast, fragile, chases runners, never spares.
  - (archive) `raider_light` (*Thief*, `raider_light.tscn`): Harpoon + 2× Light Cannon + Power Cell. Fast, cheap, harpoons cargo and runs, merciful.
- **Base & 3D Scene to use:** `[x] fighter_light   [ ] raider_light   [ ] Mix (specify below)`
- **Model ID (slug):** `> hornet`
- **Model Name (`en` / `uk`):** `> Hornet / Шершень`
- **Default Role:** `[x] patrol   [ ] escort   [ ] hunt`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 2. **Corvette** (`combat` / `medium`)
- **Candidate Bases:**
  - (use) `fighter_medium` (*Escort*, `fighter_medium.tscn`): Medium Missile + Light/Med Cannon + Power Cell. Guards wards, opens with missile from range.
  - (archive) `raider_medium` (*Bruiser*, `raider_medium.tscn`): Harpoon + 2× Medium Cannon + Power Cell. Hits hard, relentless, fights to the last.
- **Base & 3D Scene to use:** `[x] fighter_medium   [ ] raider_medium   [ ] Mix (specify below)`
- **Model ID (slug):** `> boar`
- **Model Name (`en` / `uk`):** `> Boar / Вепр`
- **Default Role:** `[ ] patrol   [x] escort   [ ] hunt`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 3. **Frigate** (`combat` / `heavy`)
- **Candidate Bases:**
  - (use) `fighter_heavy` (*Missile boat*, `fighter_heavy.tscn`): Med Cannon + 2× Light Missile + Heavy Missile + Power Cell. Standoff missile volley boat.
  - (archive) `raider_heavy` (*Corsair*, `raider_heavy.tscn`): Harpoon + 2× Med Laser + Heavy Laser + Heavy Lance. Long-beam pursuer with big loot hold.
- **Base & 3D Scene to use:** `[x] fighter_heavy   [ ] raider_heavy   [ ] Mix (specify below)`
- **Model ID (slug):** `> tiger`
- **Model Name (`en` / `uk`):** `> Tiger / Тигр`
- **Default Role:** `[x] patrol   [ ] escort   [ ] hunt`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 4. **Gunship** (`combat` / `superheavy`)
- **Candidate Bases:**
  - (use) `fighter_superheavy` (*Gunship*, `fighter_superheavy.tscn`): Heavy/Med Missiles + Heavy Cannons + Heavy/Med Lasers + Light Sensor. Slow fortress, leads groups.
  - (archive) `raider_superheavy` (*Pirate flagship*, `raider_superheavy.tscn`): Heavy Missile + Heavy/Med Cannon + Harpoon + Heavy Laser + Sensors + Power Cell. Fast for its size, leads packs.
- **Base & 3D Scene to use:** `[x] fighter_superheavy   [ ] raider_superheavy   [ ] Mix (specify below)`
- **Model ID (slug):** `> condor`
- **Model Name (`en` / `uk`):** `> Condor / Кондор`
- **Default Role:** `[x] patrol   [ ] escort   [ ] hunt`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 5. **Cruiser** (`combat` / `subcapital`)
- **Existing Base:** `fighter_subcapital` (*Cruiser*, `fighter_subcapital.tscn`): 2× Heavy Laser + Heavy Cannon + 2× Heavy Missile + Heavy Plating/Power Cell/Sensor. Rallies faction fighters.
- **Model ID (slug):** `> orca`
- **Model Name (`en` / `uk`):** `> Orca / Косатка`
- **Default Role:** `[x] patrol`
- **Equipment / Fit Tweaks:** `> `
- **Strengths / Weakness / Quirk** *(currently blank in `.tres`)*: `> `

---

### 2.2 Industrial (5 Ships)

#### 6. **Skiff** (`industrial` / `light`)
- **Candidate Bases:**
  - (use) `prospector_light` (*Rock-hopper*, `prospector_light.tscn`): 2× Light Laser + Harpoon + Light Lance. Cheap, careful miner that flees armed ships.
  - (archive) `scavenger_light` (*Picker*, `scavenger_light.tscn`): Harpoon + Light Thruster. Tiny, sneaky, creeps in for scraps and flees.
- **Base & 3D Scene to use:** `[x] prospector_light   [ ] scavenger_light   [ ] Mix (specify below)`
- **Model ID (slug):** `> basalt`
- **Model Name (`en` / `uk`):** `> Basalt / Базальт`
- **Default Role:** `[x] mine   [ ] scavenge`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 7. **Cutter** (`industrial` / `medium`)
- **Candidate Bases:**
  - (use) `prospector_medium` (*Armed miner*, `prospector_medium.tscn`): Med/Light Missile + Harpoon + Light Laser + Med Lance. Tough, mines with defensive missiles.
  - (archive) `scavenger_medium` (*Vulture*, `scavenger_medium.tscn`): Harpoon + Med Lance + Light Afterburner. Fastest medium, circles fights, finishes cripples.
- **Base & 3D Scene to use:** `[x] prospector_medium   [ ] scavenger_medium   [ ] Mix (specify below)`
- **Model ID (slug):** `> quartz`
- **Model Name (`en` / `uk`):** `> Quartz / Кварц`
- **Default Role:** `[x] mine   [ ] scavenge`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 8. **Tug** (`industrial` / `heavy`)
- **Candidate Bases:**
  - (use) `prospector_heavy` (*Core miner*, `prospector_heavy.tscn`): Med/Heavy Laser + Harpoon + Light/Heavy Lance + Heavy Sensor. Deep-core miner, sees rock first.
  - (archive) `scavenger_heavy` (*Salvage tug*, `scavenger_heavy.tscn`): Harpoon + Heavy Plating + Power Cells + Light Thruster + Med Decoy. Armoured, slow, never runs.
- **Base & 3D Scene to use:** `[x] prospector_heavy   [ ] scavenger_heavy   [ ] Mix (specify below)`
- **Model ID (slug):** `> cobalt`
- **Model Name (`en` / `uk`):** `> Cobalt / Кобальт`
- **Default Role:** `[x] mine   [ ] scavenge`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 9. **Barge** (`industrial` / `superheavy`)
- **Candidate Bases:**
  - (use) `prospector_superheavy` (*Mining barge*, `prospector_superheavy.tscn`): Med Laser + Harpoon + Heavy Missile + Med Lance + Med Thruster + Heavy Plating/Sensor/Decoy.
  - (archive) `scavenger_superheavy` (*Ghost barge*, `scavenger_superheavy.tscn`): Harpoon + Dampers + Decoys + Heavy Thruster + Power Cell. Jams sensors, slips in quietly.
- **Base & 3D Scene to use:** `[x] prospector_superheavy   [ ] scavenger_superheavy   [ ] Mix (specify below)`
- **Model ID (slug):** `> crag`
- **Model Name (`en` / `uk`):** `> Crag / Скеля`
- **Default Role:** `[x] mine   [ ] scavenge`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 10. **Carrier** (`industrial` / `subcapital`)
- **Existing Base:** `prospector_subcapital` (*Mining Carrier*, `prospector_subcapital.tscn`): 2× Heavy Laser + Harpoon + 2× Heavy Lance + Heavy Plating/Thruster.
- **Model ID (slug):** `> dune`
- **Model Name (`en` / `uk`):** `> Dune / Дюна`
- **Default Role:** `[x] mine   [ ] scavenge`
- **Equipment / Fit Tweaks:** `> `
- **Strengths / Weakness / Quirk** *(currently blank in `.tres`)*: `> `

---

### 2.3 Logistics (5 Ships)

#### 11. **Shuttle** (`logistics` / `light`)
- **Existing Base:** `trader_light` (*Courier*, `trader_light.tscn`): Unarmed, fast, outruns trouble.
- **Model ID (slug):** `> pulse`
- **Model Name (`en` / `uk`):** `> Pulse / Пульс`
- **Default Role:** `[x] trade`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 12. **Transport** (`logistics` / `medium`)
- **Existing Base:** `trader_medium` (*Smuggler*, `trader_medium.tscn`): Unarmed + Med Damper. Jams pursuers and runs quiet.
- **Model ID (slug):** `> courier`
- **Model Name (`en` / `uk`):** `> Courier / Кур'єр`
- **Default Role:** `[x] trade`
- **Equipment / Fit Tweaks:** `> ` *(e.g. keep Damper as default utility or swap for Thruster/Plating)*
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 13. **Freighter** (`logistics` / `heavy`)
- **Existing Base:** `trader_heavy` (*Armed merchant*, `trader_heavy.tscn`): 2× Med Laser + 2× Light Missile. Travels in caravans, shoots back.
- **Model ID (slug):** `> transit`
- **Model Name (`en` / `uk`):** `> Transit / Транзит`
- **Default Role:** `[x] trade`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 14. **Hauler** (`logistics` / `superheavy`)
- **Existing Base:** `trader_superheavy` (*Bulk hauler*, `trader_superheavy.tscn`): 2× Light Missile + 2× Med Missile + Light Laser. Huge hold, waits longest for caravan.
- **Model ID (slug):** `> frontier`
- **Model Name (`en` / `uk`):** `> Frontier / Рубіж`
- **Default Role:** `[x] trade`
- **Equipment / Fit Tweaks:** `> `
- **Summary / Strengths / Weakness / Quirk:** `> `

#### 15. **Bulk Freighter** (`logistics` / `subcapital`)
- **Existing Base:** `trader_subcapital` (*Bulk Freighter*, `trader_subcapital.tscn`): 2× Heavy Laser + Heavy Missile + Heavy Plating/Thruster. Massive hold, heavy defensive batteries.
- **Model ID (slug):** `> epoch`
- **Model Name (`en` / `uk`):** `> Epoch / Епоха`
- **Default Role:** `[x] trade`
- **Equipment / Fit Tweaks:** `> `
- **Strengths / Weakness / Quirk** *(currently blank in `.tres`)*: `> `

---

## Section 3: How Roles & Factions Use the 15-Ship Baseline

With **Option B**, `FactionRoster`, `ShipControllerAI`, and `ContentValidator` stop parsing archetype ID prefixes (`"trader_medium".rsplit("_")`) and instead read explicit fields on the compiled ship/agent templates (`hull_line`, `hull_class`, `weight_class`, `model_name`, `default_role`). That makes adding any future ship (Recon/EW, 2nd hull variants) a zero-code data addition.

#### Q3.1 — Industrial Mining vs. Salvage on One Hull per Tier
When `prospector_*` and `scavenger_*` share one Industrial hull line (`Skiff`, `Cutter`, `Tug`, `Barge`, `Carrier`):
- [x] **Option A (Dual-Capable Industrial Kit — Recommended):** Every Industrial hull carries **laser + lance + harpoon** by default so it can *both* mine asteroids and strip wrecks; the pilot's `job` (`"mine"` vs. `"scavenge"`) decides what it does!
- [ ] **Option B (Split by Tier):** Some tiers are mining-focused (`laser + lance + harpoon`) and others are pure salvage/utility (`harpoon + decoys/dampers`).

> Notes:
> 

#### Q3.2 — Combat Patrol vs. Raider on One Hull per Tier
When `fighter_*` and `raider_*` share one Combat hull line (`Interceptor`, `Corvette`, `Frigate`, `Gunship`, `Cruiser`):
- [ ] **Option A (Harpoon on Light/Heavy Combat):** Select Combat tiers (e.g., Interceptor & Frigate) include a harpoon so raiders flying them can loot cargo, while `job` (`"patrol"` vs. `"hunt"`) is set by the faction roster.
- [x] **Option B (Pure Combat Hulls):** Combat hulls carry weapons only (no harpoons); raiders strip wrecks using Industrial hulls or future Raider variants.

> Notes:
> Option B is for default layout, but it would make sense to have faction roster entries to also allow equipment overrides.

---

## Section 4: Migration Touchpoints (For Implementation Pass)

Once this doc is filled out, the Option B migration will update:
1. **Schemas & Compiler:** `schema/ship_design.gd`, `schema/asset_ship_template.gd`, `schema/agent_template.gd`, `tools/refit_archetypes.gd` (`model_name`, `hull_line`, `hull_class`, `weight_class`, `default_role`).
2. **Ship Designs & Compiled Archetypes:** Migrate `tools/data/ship_designs/design_*.tres` and `database/compiled/archetypes/` to the 15 canonical model IDs.
3. **Roster, AI & UI:** Update `FactionRoster`, `Traffic`, `Fitting`, `ShipControllerAI` (read `hull_line`/`default_role` instead of `"scavenger_"`/`"raider_"` string matching), and UI ship labels.
4. **Factions, Starts & Localization:** Update `database/factions/*.tres`, `database/game_starts/*.tres`, `database/strings/strings.json` (`en` + `uk`), and `content_validator.gd` + tests.

> Additional Notes / Priorities:
> 
