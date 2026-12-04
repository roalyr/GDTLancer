# Faction, Role & Frontier Economy Rework — Iteration 2

> **Purpose:** This document consolidates all **Iteration 1** decisions into a clean baseline (Section 1) and focuses **Iteration 2** (Sections 2–6) on the refined commodity loop, station roles, diplomacy edge cases, ship/pilot decoupling, and sector economy details.
>
> **How to fill out Iteration 2:**
> - Mark chosen options with `[x]` (e.g., `- [x] Option A`).
> - Fill in `> Answer:` lines and table cells where asked.
> - Only Sections 2–6 need your input; Section 1 is already locked from Iteration 1.

---

## Table of Contents

1. [Section 1: Locked Decisions Summary (From Iteration 1)](#section-1-locked-decisions-summary-from-iteration-1)
2. [Section 2: Refined Commodity Economy & 3-Tier Wreck Loot](#section-2-refined-commodity-economy--3-tier-wreck-loot)
3. [Section 3: Station Archetypes (Second Pass)](#section-3-station-archetypes-second-pass)
4. [Section 4: Resolving Iteration 1 Faction & Diplomacy Edge Cases](#section-4-resolving-iteration-1-faction--diplomacy-edge-cases)
5. [Section 5: Decoupling Ship Fits from Pilot Behavior (Architecture & AI)](#section-5-decoupling-ship-fits-from-pilot-behavior-architecture--ai)
6. [Section 6: Radio Themes, Sector Economy Pass & Phasing](#section-6-radio-themes-sector-economy-pass--phasing)

---

## Section 1: Locked Decisions Summary (From Iteration 1)

### 1.1 Final 7-Faction Roster

Continuity: **Evolve in place** (`verdant`, `violet`, `freeport`/`freelancer`, `raiders`, `xenohive` + new `scavengers` and `syndicate`). Skipped: Scavengers #2 and Extra/Custom slot.

| ID                                     | Display Name (`en` / `uk`)                      | Core Identity                                               | Standing      | Key Flags                                                                          | Pilot Skill Mix             | Fleet Mix                                                      |
|:---------------------------------------|:------------------------------------------------|:------------------------------------------------------------|:-------------:|:-----------------------------------------------------------------------------------|:----------------------------|:---------------------------------------------------------------|
| `verdant`                              | Verdant Prospectors / Зелені старателі          | Extractive co-op: miners & refinery workers                 | `0.0`         | `open_havens`, `distress`, `escorts`, `subcapitals` (prospector)                   | `0.35 / 0.35 / 0.20 / 0.10` | 45% Prospector, 25% Trader, 30% Fighter (no Scavengers)        |
| `violet`                               | Agri-Forge Violet Group / Агрофордж Вайлет груп | Industrial/Agri-tech co-op: manufacturers, farmers, traders | `0.0`         | `open_havens`, `distress`, `escorts`, `subcapitals` (hauler)                       | `0.20 / 0.35 / 0.30 / 0.15` | 50% Trader, 25% Prospector, 25% Fighter                        |
| `freeport` / `freelancer` *(see Q4.1)* | Freelancers / Найманці                          | Unaffiliated pilots, free ports, mercs, fuel resellers      | `0.7`         | `open_havens`, `escorts`, `patrol_wages`, `loose_affiliation`, `subcapitals` (any) | Generic                     | Light/Med Traders, Prospectors, Light Scavengers, Fighters     |
| `scavengers`                           | Scavengers / Збирателі                          | Neutral salvage guild & battlefield recyclers               | `0.0`         | `open_havens`, `grey_market`, `subcapitals` (scavenger)                            | Generic                     | Scavengers (all) + Light/Med Traders                           |
| `raiders`                              | Raiders / Рейдери                               | Predatory belt raiders & ambushers                          | `-1.0`        | `outlaw`, `subcapitals`                                                            | Generic                     | All Raider hulls + Light/Med Fighters                          |
| `syndicate`                            | Syndicate / Синдикат                            | Stealthy smugglers, cargo thieves, blockade runners         | `-0.3`        | `outlaw`, `grey_market`, `escorts`                                                 | Generic                     | Thief, Smuggler, Ghost Barge, Missile Boat, Light/Med Fighters |
| `xenohive`                             | Xenohive (in use: Hive / Рій)                   | Territorial alien brood; drops Xeno-Biotech                 | `no_standing` | `silent`, `territory = 5000`, `hive_growth`, `alien_hud_color`                     | Unrated (`100%` judgement)  | 33% Fighter, 33% Prospector, 33% Scavenger                     |

### 1.2 Locked World, Diplomacy & Traffic Decisions

- **Lawful Co-ops:** `verdant` and `violet` are peaceful specialists (`neutral` to each other).
- **Freelancers:** Use `loose_affiliation = true` (personal grudges & bounties instead of faction-wide `_assist` swarms).
- **Docking & Standing:** Add `grey_market = true` tier (Salvage Yards / grey hubs), with player standing taking precedence over open/grey-market access.
- **Mutual Animosity Guard:** Add a validator check in `content_validator.gd` / dev tool to ensure `enemies` entries are symmetric/mutual.
- **Bounties:** Keep standard bounty posting and war-bounty payouts for all factions with standing.
- **Fuel & Refineries:** Refineries buy raw Ore/Scrap/Relic Alloys and sell cheap Fuel; keep flatter Fuel pricing (`1.0–1.2`) for now (manual tweaks later).
- **Inter-Sector Traffic:** Balanced mix across all human factions; expand `Constants.TRAFFIC_SECTORS` to all connected sectors (`sector_elace`, `sector_cob`, `sector_lywin`, `sector_vidr`).
- **4-Sector Topology:**
  - **Elace:** Elace Freeport (`freeport`), Verdant Post (`verdant`), Violet Post (`violet`), Refinery (`freeport`), Syndicate Den (`syndicate`).
  - **Cob:** Verdant Hub (`verdant`), Cob Salvage Yard (`scavengers`), Syndicate Den (`syndicate`).
  - **Lywin:** Violet Hub (`violet`), Lywin Exchange (`freeport`), Syndicate Den (`syndicate`).
  - **Vidr:** Vidr Freeport (`freeport`), Vidr Xenohive (`xenohive`), Raider Den (`raiders`), Verdant Mining Post (`verdant`), Violet Trading Post (`violet`).

---

## Section 2: Refined Commodity Economy & 3-Tier Wreck Loot

### 2.1 Proposed Commodity Set (11 Commodities)

Translating your Iteration 1 notes: **Raws vs. Processed**, **Relic Alloys** (ancient non-human raw material), **Xeno-Biotech** split from human **Rations & Meds**, and **3-tier Wreck Loot**.

| Category         | Template ID                   | Display Name       | Proposed Value (WP) | Mass (kg) | WP/kg | Primary Sources                                           | Primary Buyers                         |
|:-----------------|:------------------------------|:-------------------|:-------------------:|:---------:|:-----:|:----------------------------------------------------------|:---------------------------------------|
| **Logistics**    | `commodity_fuel`              | Starship Fuel      | 25                  | 50.0      | 0.50  | Refineries (cheap), Hubs/Dens (resell)                    | Everyone (`*`)                         |
| **Raw**          | `commodity_ore`               | Ore                | 90                  | 100.0     | 0.90  | Asteroid fields                                           | Refineries, Verdant                    |
| **Raw**          | `commodity_relic_alloy`       | Relic Alloys       | 120                 | 40.0      | 3.00  | Derelicts / deep-space finds                              | Refineries, Violet, Ship Yards         |
| **Raw**          | `commodity_xeno_biotech`      | Xeno-Biotech       | 80                  | 30.0      | 2.67  | **Xenohive wrecks only** (`salvage_as`)                   | Violet, Scavengers, Syndicate          |
| **Wreck Tier 1** | `commodity_scrap`             | Scrap Metal        | 12                  | 100.0     | 0.12  | Human wrecks (bulk fraction)                              | Scavengers, Refineries                 |
| **Wreck Tier 2** | `commodity_salvaged_parts`    | Salvaged Parts     | 45                  | 40.0      | 1.13  | Human wrecks (uncommon fraction)                          | Scavengers, Violet, Ship Yards         |
| **Wreck Tier 3** | `commodity_intact_components` | Intact Components  | 140                 | 20.0      | 7.00  | Human wrecks (**wreck-only rare**, heavy/expensive hulls) | Ship Yards, Violet, Syndicate          |
| **Processed**    | `commodity_alloys`            | Alloy Billets      | 75                  | 60.0      | 1.25  | Verdant, Refineries                                       | Violet, Ship Yards                     |
| **Processed**    | `commodity_machinery`         | Heavy Machinery    | 85                  | 40.0      | 2.13  | Verdant                                                   | Outposts, Ship Yards, Violet           |
| **Processed**    | `commodity_supplies`          | Rations & Meds     | 55                  | 25.0      | 2.20  | Violet (Agri-Forge)                                       | Verdant, Scavengers, Freelancers, Dens |
| **Processed**    | `commodity_tech`              | Tech & Electronics | 90                  | 20.0      | 4.50  | Violet (Agri-Forge)                                       | Verdant, Ship Yards, Syndicate         |

#### Q2.1 — Approve, trim, or merge the 11-commodity list?
- [x] **Option A (Keep all 11):** Clear Raws vs. Processed split + full 3-tier wreck salvage.
- [ ] **Option B (Trim to 9):** Merge `Alloy Billets` + `Heavy Machinery` into one Verdant export (`Industrial Alloys & Parts`), and/or keep `Tech` unified.
- [ ] **Option C (Custom tweaks):** Adjust names/values below.

> Answer / Notes:
> 

#### Q2.2 — How should 3-Tier Wreck Loot scale across ship hulls?
- [x] **Option A (Scale by weight class / hull value — Recommended):**
  - *Light / Medium:* ~80% `Scrap Metal`, ~20% `Salvaged Parts`, ~0–2% `Intact Components`.
  - *Heavy:* ~60% `Scrap Metal`, ~30% `Salvaged Parts`, ~10% `Intact Components`.
  - *Superheavy / Sub-capital:* ~45% `Scrap Metal`, ~35% `Salvaged Parts`, ~20% `Intact Components`.
- [ ] **Option B (Flat share):** Same tier percentages on every human wreck, only total mass scales with ship mass.

> Answer / Notes:
> 

#### Q2.3 — Producer → Consumer Loop Sanity Check
1. **Mining & Industry:** `Asteroids → Ore → Refineries & Verdant → Fuel, Alloy Billets, Machinery → Violet & Ship Yards → Rations & Tech → Frontier Outposts`
2. **Salvage Loop:** `Human Wrecks → Scrap / Salvaged Parts / Intact Components → Scavengers & Refineries & Ship Yards`
3. **Frontier Risk:** `Xenohive → Xeno-Biotech → Violet & Syndicate` | `Deep Space → Relic Alloys → Refineries & Ship Yards`

> Edits / Gaps in the loop above:
> Seems fine

---

## Section 3: Station Archetypes (Second Pass)

Fill or adjust the 8 station archetypes (note: **Salvage Yard** and **Ship Yard** are now separate rows):

| Station Archetype          | Prefab (`model`)               | Typical Owner                     | Repair / Rearm                        | Platforms  | `sells` (Produces)                    | `buys` (Pays Best For)                                                |
|:---------------------------|:-------------------------------|:----------------------------------|:-------------------------------------:|:----------:|:--------------------------------------|:----------------------------------------------------------------------|
| **Free Port**              | `haven.tscn` / `post.tscn`     | `freeport`                        | Repair + Rearm                        | 2–3        | Fuel (resell)                         | `*` baseline, Rations & Meds                                          |
| **Cooperative Hub**        | `haven.tscn`                   | `verdant` / `violet`              | Repair + Rearm                        | 3–4        | Faction specialty + Fuel              | Faction needs, `*` (`0.8–0.9`)                                        |
| **Mining Outpost**         | `post.tscn`                    | `verdant` / `freeport`            | Repair + Utility Rearm                | 1–2        | Fuel (basic)                          | Ore (`0.7–0.9`), Machinery                                            |
| **Refinery**               | `refinery.tscn`                | `freeport` / `verdant`            | Repair + Utility Rearm                | 1–2        | Fuel (`0.8`), Alloy Billets           | Ore (`1.4`), Scrap (`1.3`), Relic Alloys (`1.3`)                      |
| **Salvage Yard**           | `refinery.tscn` / `post.tscn`  | `scavengers`                      | Repair + Light Rearm                  | 1–2        | Fuel (resell), Scrap (`0.8`)          | Scrap (`1.4`), Salvaged Parts (`1.3`), Xeno-Biotech (`1.2`), `*`      |
| **Ship Yard**              | `refinery.tscn` / `haven.tscn` | `verdant` / `violet` / `freeport` | Repair + Full Rearm + **Hulls/Parts** | 3–4        | Fuel, Ship Hulls & Equipment          | Alloy Billets, Machinery, Tech, Salvaged Parts, Intact Components     |
| **Pirate / Syndicate Den** | `den.tscn`                     | `raiders` / `syndicate`           | Repair + Rearm (outlaws)              | 0–2        | Fuel (resell); Syndicate: stolen Tech | `*` (`0.65–0.75` fence); Syndicate: high for Relics/Intact Components |
| **Xenohive**               | `xenohive_hive.tscn`           | `xenohive`                        | N/A                                   | 0 (guards) | N/A                                   | N/A                                                                   |

#### Q3.1 — Partial Rearm (`lances, decoys` only at Outposts & Refineries)
Currently `HavenMarker.rearm` is a single boolean refilling lances, ammo rounds, and decoys together.
- [x] **Option A:** Split into `rearm_utility` (lances, decoys) and `rearm_weapons` (cannon/missile ammo) so Mining Outposts & Refineries only refill utility gear.
- [ ] **Option B:** Keep single `rearm: bool` for now and defer partial rearm.

> Answer / Notes:
> 

#### Q3.2 — Where should **Ship Yards** be placed in the 4 playable sectors?
- [ ] **Option A:** Upgrade existing hubs (`station_elace_home`, `cob_station`, `lywin_station`) to sell hulls/equipment directly (no extra station needed).
- [x] **Option B:** Add dedicated Ship Yard stations (e.g., 1 in Cob for Verdant, 1 in Lywin for Violet, and Elace Freeport sells starter hulls).

> Answer / Notes:
> Make a guard that ensures that all faction roster hulls are sold by all combined faction stations (i.e. all faction hulls can be purchased by player no matter what stations faction has). Basic approach would be to have a faction-specific shipyard that offers all faction-registered hulls and equipment.

---

## Section 4: Resolving Iteration 1 Faction & Diplomacy Edge Cases

Iteration 1 surfaced 5 small contradictions that need a clear call before implementation:

#### Q4.1 — Internal `template_id` for Freelancers: `freeport` vs. `freelancer`
In Section 2.3 you wrote `freelancer`, while Section 5.1 uses `freeport`.
- [x] **Option A (Recommended):** Keep internal `template_id = "freeport"` (matches existing saves/sectors) and set `display_name = "Freelancers"` / `"Найманці"`.
- [ ] **Option B:** Rename internal ID to `"freelancer"` across `.tres`, sector layouts, and tests.

#### Q4.2 — `open_havens = true` vs. `RIVAL` (Closed Docks)
In Section 2.3, `verdant` and `violet` have `open_havens = true`, **but** in Section 3.1 they are marked **`RIVAL` (closed docks)** with `scavengers` and `syndicate`. Currently `open_havens = true` welcomes *every* non-outlaw/non-alien faction except `enemies`.
- [x] **Option A (Add `rivals: Array` to `FactionTemplate`):** `open_havens = true` welcomes everyone *except* `enemies`, `rivals`, `outlaw`, and `no_standing`. (Cleanly lets Verdant/Violet welcome Freelancers & each other while shutting out Scavengers & Syndicate.)
- [ ] **Option B:** Set `open_havens = false` on Verdant/Violet and add a `welcomes: Array` list of friendly factions.

#### Q4.3 — `patrol_wages` on Freelancers Only?
In Section 2.3, `patrol_wages` was set to `false` for Verdant & Violet and `true` only for Freelancers.
- [x] **Intentional:** Only Freelancers run an open mercenary/patrol contract board (`patrol_wages = true`); Verdant & Violet pay via escorts (`escorts = true`) and bounties only.
- [ ] **Oversight:** Verdant & Violet should also have `patrol_wages = true` so friendly players get paid for patrolling their pickets too.

#### Q4.4 — Sub-Capitals for Scavengers & Raiders
You requested `subcapitals = true` for `scavengers` and `raiders`, but currently only 3 sub-capital designs exist (`fighter_subcapital` Cruiser, `prospector_subcapital` Mining Carrier, `trader_subcapital` Bulk Freighter).
- [ ] **Option A:** Create new `scavenger_subcapital` and `raider_subcapital` designs in `tools/data/ship_designs/`.
- [ ] **Option B:** Reuse existing sub-capitals temporarily (`trader_subcapital` for Scavengers, `fighter_subcapital` for Raiders) until custom designs are ready.
- [x] **Option C:** Defer sub-capitals for Scavengers & Raiders for now (`subcapitals = false`).

#### Q4.5 — Confirm Xenohive ↔ Raiders War & Syndicate Docking
1. In Section 3.1, **Raiders ↔ Xenohive** is marked **`WAR`** (meaning Raiders and Xenohive attack each other *anywhere* in the sector, not just inside the 5 km hive bubble). Confirm intentional? `[x] Yes   [ ] No (should be Neutral outside 5 km territory)`
2. **Syndicate** has `outlaw = true` + `grey_market = true`. Should Freelancer Freeports welcome Syndicate ships (or refuse them because of `outlaw = true`)?
   - [ ] **Refused at Freeports** (welcomed only at own Syndicate Dens & Scavenger `grey_market` Salvage Yards).
   - [x] **Welcomed at Freeports** (unless player/faction standing is hostile).

---

## Section 5: Decoupling Ship Fits from Pilot Behavior (Architecture & AI)

In Iteration 1 you noted: *"This section needs clear decoupling of ship and pilot traits first"* / *"Need to decouple ship from pilot behavior"*.
Right now, `ShipDesign` (`tools/data/ship_designs/*.tres`) bundles **hull + fitted parts + behavior genes** into one archetype (`fighter_medium`, `scavenger_medium`, etc.), and `ShipControllerAI.get_job()` guesses the pilot's job from its weapons and `faction.outlaw`.

#### Q5.1 — How deeply should we decouple Ship Fit from Pilot Behavior?
- [x] **Option A — Lightweight (Faction Doctrine Overrides):**
  Keep `ShipDesign` as hull + fit + baseline behavior genes, and add `behavior_overrides: Dictionary` + `job_overrides: Dictionary` on `FactionTemplate` (e.g., Raiders force aggressive `mercy`/`pursuit` and `"hunt"`; Syndicate forces `caution`/`quiet`; Xenohive forces `judgement = 1.0`). Zero breakage to existing `ShipDesign` / `Evolution` pools.
- [ ] **Option B — Medium (Separate `PilotProfile` × `ShipFit`):**
  Extract pilot behavior genes + explicit `job` (`miner`, `trader`, `scavenger`, `escort`, `patrol`, `raider`, `smuggler`, `hive_drone`) into reusable `PilotProfile` resources/specs. `FactionRoster` rolls `(ShipFit, PilotProfile)` pairs constrained by equipment (e.g., `miner` requires laser + lance + harpoon).
- [ ] **Option C — Full (Strip behavior from `ShipDesign` & `Evolution`):**
  Refactor `ShipDesign`, `Genome`, and `Evolution` so ships evolve purely on hull/fit while pilots are a completely separate layer. *(Largest refactor.)*

> Answer / Notes:
> The lightweight approach looks interesting because it preserves default pilot behavior for given hull and equipment set as optimal, but different ships can be flown by different factions and in different ways (just like player can do it). The implementation should be clear and easy to maintain and it should target the faction roster entries specifically, not as a whole (i.e., faction overrides are attached to a specific hull in an array of hulls, which would allow us having same hulls, different behaviors combinations and finer control).

#### Q5.2 — AI Job & Flag Rules (Applies Regardless of Option A/B/C)
Check your preference for each rule:
1. **Armed Scavengers (`Vulture`, `Ghost barge`):** Pilot job `"scavenge"` applies even when armed, so they circle battlefields & distress beacons for wrecks?
   - `[x] Yes (Recommended)   [ ] No`
2. **Raider vs. Fighter AI:** `"hunt"` (raiding busy low-guard beacons) is driven by pilot/role (`raider` hunts, `patrol` patrols) rather than `faction.outlaw` alone?
   - `[x] Yes (Recommended)   [ ] No`
3. **Smuggling (`Syndicate` traders):** Allowed to run `trader` AI between Dens, Salvage Yards, and grey-market stations?
   - `[x] Yes (Recommended)   [ ] No`
4. **Active Peacekeeping / Bounty Bias:** Should patrols weight high-heat / outlaw-visited beacons higher, or keep bounty hunting passive on-sight?
   - `[x] Passive on-sight   [ ] Active high-heat patrol bias`
5. **Decouple Alien Flags:** Separate `territory` (exclusion bubble), `hive_growth` (drone spawning from delivered mass), and `alien_hud_color` (purple HUD brackets) on `FactionTemplate`?
   - `[x] Yes (Recommended)   [ ] No`

---

## Section 6: Radio Themes, Sector Economy Pass & Phasing

### 6.1 Draft Radio Themes (Simple, Non-Jargon)

Approve or edit these per-faction radio themes (used for idle chatter, departures, and warnings):

- **Verdant (`verdant`):** *Locked:* Asteroid/relic/belt mining & hauling reports, generic frontier idle talk.
- **Violet (`violet`):** *Locked:* Convoy & trading status ("Hauling X from Y to Z, need escort"), hotspot warnings ("Outlaw activity reported in X").
- **Freelancers (`freeport`):** `> Proposal:` Fuel & route tips, contract/bounty chatter, lone-pilot observations ("Watch your fuel past Cob", "Picking up a haul at Freeport").
- **Scavengers (`scavengers`):** `> Proposal:` Wreck & battlefield sightings, salvage calls ("Fresh debris near X", "Hauling scrap back to the yard").
- **Raiders (`raiders`):** `> Proposal:` Taunts, ambush threats, and loot boasts ("Drop your hold or burn", "Rich haulers spotted near X").
- **Syndicate (`syndicate`):** `> Proposal:` Coded/terse smuggling & evasion chatter, quiet warnings ("Patrols sweeping X, stay dark", "Moving high-value cargo").

> Edits to Radio Themes:
> Sems fine

---

### 6.2 Sector Station Economy Skeleton (For Quick Review)

Using your Section 5.1 layout and Section 2 commodities, here is how the 4 sectors read economically:

| Sector    | Station (`owner`)               | Suggested `sells`                                      | Suggested `buys`                                                                          |
|:----------|:--------------------------------|:-------------------------------------------------------|:------------------------------------------------------------------------------------------|
| **Elace** | Elace Freeport (`freeport`)     | Fuel (`1.0`)                                           | `*` (`1.0`), Rations & Meds (`1.1`)                                                       |
| **Elace** | Verdant Post (`verdant`)        | Machinery (`0.9`)                                      | Ore (`0.8`), Rations & Meds (`1.2`), Tech (`1.2`)                                         |
| **Elace** | Violet Post (`violet`)          | Rations & Meds (`0.9`), Tech (`0.9`)                   | Alloy Billets (`1.2`), Salvaged Parts (`1.2`)                                             |
| **Elace** | Refinery (`freeport`)           | Fuel (`0.8`), Alloy Billets (`0.9`)                    | Ore (`1.4`), Scrap (`1.3`), Relic Alloys (`1.3`)                                          |
| **Elace** | Syndicate Den (`syndicate`)     | Fuel (`1.1`), Tech (`0.9`)                             | `*` (`0.75`), Intact Components (`1.3`), Xeno-Biotech (`1.3`)                             |
| **Cob**   | Verdant Hub (`verdant`)         | Alloy Billets (`0.8`), Machinery (`0.8`), Fuel (`1.1`) | Ore (`1.1`), Rations & Meds (`1.3`), Tech (`1.3`)                                         |
| **Cob**   | Cob Salvage Yard (`scavengers`) | Fuel (`1.1`), Scrap (`0.8`)                            | Scrap (`1.4`), Salvaged Parts (`1.4`), Intact Components (`1.3`), Relic Alloys (`1.4`)    |
| **Cob**   | Syndicate Den (`syndicate`)     | Fuel (`1.2`)                                           | `*` (`0.7`), Machinery (`1.2`), Alloy Billets (`1.1`)                                     |
| **Lywin** | Violet Hub (`violet`)           | Rations & Meds (`0.8`), Tech (`0.8`), Fuel (`1.1`)     | Alloy Billets (`1.3`), Machinery (`1.3`), Xeno-Biotech (`1.4`), Intact Components (`1.4`) |
| **Lywin** | Lywin Exchange (`freeport`)     | Fuel (`1.1`)                                           | `*` (`1.0`), Relic Alloys (`1.3`), Tech (`1.2`)                                           |
| **Lywin** | Syndicate Den (`syndicate`)     | Fuel (`1.2`)                                           | `*` (`0.7`), Tech (`1.2`), Xeno-Biotech (`1.4`)                                           |
| **Vidr**  | Vidr Freeport (`freeport`)      | Fuel (`1.2`)                                           | `*` (`0.9`), Relic Alloys (`1.4`), Xeno-Biotech (`1.3`)                                   |
| **Vidr**  | Vidr Xenohive (`xenohive`)      | —                                                      | —                                                                                         |
| **Vidr**  | Raider Den (`raiders`)          | Fuel (`1.2`)                                           | `*` (`0.65`)                                                                              |
| **Vidr**  | Verdant Mining Post (`verdant`) | Fuel (`1.2`)                                           | Ore (`0.8`), Rations & Meds (`1.4`)                                                       |
| **Vidr**  | Violet Trading Post (`violet`)  | Rations & Meds (`1.0`)                                 | Xeno-Biotech (`1.5`), Relic Alloys (`1.4`)                                                |

> Edits to Sector Economy Table:
> Seems fine

---

### 6.3 Implementation Phasing

- [x] **4-Phase Rollout (Recommended):**
  1. **Phase 1 — Architecture & Schema:** Decouple Ship Fit vs. Pilot Behavior (per Q5.1), update `FactionTemplate` flags (`rivals`, `grey_market`, `loose_affiliation`, `hive_growth`, `subcapitals`, `alien_hud_color`), and add mutual-animosity check in `content_validator.gd`.
  2. **Phase 2 — Commodities, Wreck Loot & Factions:** Implement updated commodities, 3-tier wreck salvage drops, and the 7 faction `.tres` files + hull/station paint materials.
  3. **Phase 3 — Sector Layouts & Traffic:** Update `sector_elace`, `sector_cob`, `sector_lywin`, `sector_vidr` layouts, station services/inventories, and expand `TRAFFIC_SECTORS`.
  4. **Phase 4 — Localization, Help & Verification:** Sync `database/strings/strings.json` (`en` & `uk`), update `sector_arena` / `EVO_FACTIONS`, and run `python3 tools/dev.py tests` + `python3 tools/dev.py validate`.
- [ ] **Combined / Custom Phasing:** `> `
