# Global Ship Roster Review — Design Query

> **Purpose:** This document is a focused design query for reviewing GDTLancer's **global ship roster** (`tools/data/ship_designs/design_*.tres` and `database/compiled/archetypes/`): ship roles, families, weight classes, naming (`en` / `uk`), loadouts, strengths/weaknesses, and missing niches.
>
> **Scope:** Global ship archetypes only—**no faction overrides or faction-specific variants** for now. Once the base roster is clean, consistent, and well-named, we can layer faction-specific behavior or variants on top.
>
> **How to fill this out:**
> - Mark chosen options with `[x]`.
> - Fill in `> ` lines on the per-ship review cards and open prompts.

---

## Section 1: Global Naming Convention & Weight-Class Identity

### Q1.1 — Naming Style for Ships
Currently, ships use functional role names (`Skirmisher`, `Core miner`, `Vulture`, `Smuggler`, `Bulk hauler`).
- [ ] **Option A (Pure Functional Class):** Keep descriptive role names everywhere (`Skirmisher`, `Missile Boat`, `Mining Barge`), making sure capitalization and tone are consistent (`Mining barge` → `Mining Barge`).
- [ ] **Option B (Hull Model + Class):** Give each hull a proper model/class name plus its role (e.g., `Kestrel Skirmisher`, `Mule Hauler`), or use model names on the hull with role in the subtitle.
- [ ] **Option C (Weight-Prefixed Functional):** Standardize names by weight tier (e.g., `Light Skirmisher` / `Heavy Missile Boat` or `Pocket Miner` / `Barge`).

> Notes / Naming Rules:
> 

### Q1.2 — Weight-Class Consistency (`light` → `subcapital`)
Each weight class (`light`, `medium`, `heavy`, `superheavy`, `subcapital`) maps to a pilot rank floor and HUD diamond scale (`1.0x` to `2.0x`).
- Should each weight tier feel consistently distinct across **all** families (e.g., `light` = fast/fragile solo hull, `medium` = versatile workhorse, `heavy` = specialized/armoured, `superheavy` = slow/command-capable, `subcapital` = unranked fleet anchor)?
  - `[ ] Yes — align outliers   [ ] Keep current variety`

> Notes:
> 

---

## Section 2: Family & Role Coverage Matrix (23 Existing + Missing Slots)

| Family \ Weight | `light` | `medium` | `heavy` | `superheavy` | `subcapital` |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **fighter** | `fighter_light` (*Skirmisher*) | `fighter_medium` (*Escort*) | `fighter_heavy` (*Missile boat*) | `fighter_superheavy` (*Gunship*) | `fighter_subcapital` (*Cruiser*) |
| **prospector** | `prospector_light` (*Rock-hopper*) | `prospector_medium` (*Armed miner*) | `prospector_heavy` (*Core miner*) | `prospector_superheavy` (*Mining barge*) | `prospector_subcapital` (*Mining Carrier*) |
| **raider** | `raider_light` (*Thief*) | `raider_medium` (*Bruiser*) | `raider_heavy` (*Corsair*) | `raider_superheavy` (*Pirate flagship*) | *(none)* |
| **scavenger** | `scavenger_light` (*Picker*) | `scavenger_medium` (*Vulture*) | `scavenger_heavy` (*Salvage tug*) | `scavenger_superheavy` (*Ghost barge*) | *(none)* |
| **trader** | `trader_light` (*Courier*) | `trader_medium` (*Smuggler*) | `trader_heavy` (*Armed merchant*) | `trader_superheavy` (*Bulk hauler*) | `trader_subcapital` (*Bulk Freighter*) |

### Q2.1 — Missing Sub-Capitals (`raider_subcapital`, `scavenger_subcapital`)
- [ ] **Keep 3 sub-capitals only** (`Cruiser`, `Mining Carrier`, `Bulk Freighter` — matches current `Constants.SUBCAPITAL_FAMILIES`).
- [ ] **Add `scavenger_subcapital`** (e.g., *Salvage Mothership / Dredger*) for Scavengers.
- [ ] **Add `raider_subcapital`** (e.g., *Dreadnought / Galleon*) for Raiders.

> Answer / Notes:
> 

### Q2.2 — New Ship Families or Split Roles?
Are any global ship roles missing or misplaced in the 5 families above?
*(Examples: an unarmed medium scavenger distinct from `Vulture`; a dedicated EW/Scout/Recon family; a non-smuggler `trader_medium`; or an Interceptor vs. Brawler split.)*

> Answer / Notes:
> 

---

## Section 3: Per-Ship Review Cards (All 23 Existing Designs)

### 3.1 Fighters (5)

#### 1. `fighter_light` — **Skirmisher** (`fighter_light.tscn`)
- **Summary:** A fast, fragile fighter: it picks its fight, then chases it down and shows no mercy.
- **Strengths / Weakness / Quirk:** `fastest of the lights, hits hard` / `fragile` / `chases runners, never spares`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 2. `fighter_medium` — **Escort** (`fighter_medium.tscn`)
- **Summary:** Guards traders: it takes a ward and stays with it, opening with a missile from range.
- **Strengths / Weakness / Quirk:** `reach, guards others` / `fragile` / `lets runners go; it's guarding, not hunting`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 3. `fighter_heavy` — **Missile boat** (`fighter_heavy.tscn`)
- **Summary:** Hangs back and sneaks, then fires missile volleys from far off.
- **Strengths / Weakness / Quirk:** `longest reach, quiet` / `light guns up close` / `keeps its distance`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 4. `fighter_superheavy` — **Gunship** (`fighter_superheavy.tscn`)
- **Summary:** A slow fortress firing every kind of weapon at once; others rally to it.
- **Strengths / Weakness / Quirk:** `firepower, toughness` / `slowest of all` / `stands its ground, leads a group`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 5. `fighter_subcapital` — **Cruiser** (`fighter_subcapital.tscn`)
- **Summary:** A heavy combat sub-capital with large weapon batteries that rallies faction fighters into a wing.
- **Strengths / Weakness / Quirk:** *(currently blank in `.tres` — needs filling)*
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Fill descriptions`
- **New Name (`en` / `uk`):** `> `
- **Strengths / Weakness / Quirk / Notes:** `> `

---

### 3.2 Prospectors (5)

#### 6. `prospector_light` — **Rock-hopper** (`prospector_light.tscn`)
- **Summary:** A cheap little miner that slips away from anything armed.
- **Strengths / Weakness / Quirk:** `cheap, careful` / `two light lasers are all it has` / `sneaks; runs rather than shoots back`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 7. `prospector_medium` — **Armed miner** (`prospector_medium.tscn`)
- **Summary:** Mines with missiles at hand to keep pirates honest, and shoots back while it runs.
- **Strengths / Weakness / Quirk:** `tough, reach` / `slow` / `shoots back, sticks with friends`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 8. `prospector_heavy` — **Core miner** (`prospector_heavy.tscn`)
- **Summary:** A deep-core miner with two lances and a heavy sensor that finds rock first.
- **Strengths / Weakness / Quirk:** `two lances, sees far` / `avoids fights` / `won't chase anyone`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 9. `prospector_superheavy` — **Mining barge** (`prospector_superheavy.tscn`)
- **Summary:** A slow armoured barge with decoys and a heavy missile, mining in company.
- **Strengths / Weakness / Quirk:** `toughest miner, decoys` / `slow` / `stays with friends`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 10. `prospector_subcapital` — **Mining Carrier** (`prospector_subcapital.tscn`)
- **Summary:** A sub-capital industrial prospector carrying heavy lances, lasers, and harpoons.
- **Strengths / Weakness / Quirk:** *(currently blank in `.tres` — needs filling)*
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Fill descriptions`
- **New Name (`en` / `uk`):** `> `
- **Strengths / Weakness / Quirk / Notes:** `> `

---

### 3.3 Raiders (4)

#### 11. `raider_light` — **Thief** (`raider_light.tscn`)
- **Summary:** A fast thief: it harpoons cargo and runs, and lets its victims go.
- **Strengths / Weakness / Quirk:** `fast, cheap` / `fragile, runs early` / `merciful; it doesn't shoot back while running`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 12. `raider_medium` — **Bruiser** (`raider_medium.tscn`)
- **Summary:** Two medium cannons and no mercy: once it's on you, it doesn't let go.
- **Strengths / Weakness / Quirk:** `hits hard, relentless` / `fragile` / `chases to the end, fights to the last`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 13. `raider_heavy` — **Corsair** (`raider_heavy.tscn`)
- **Summary:** Long laser beams and a heavy lance; it chases far, spares those who yield, and has a big hold for loot.
- **Strengths / Weakness / Quirk:** `reach, big hold` / `weak guns for its size` / `relentless but merciful`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 14. `raider_superheavy` — **Pirate flagship** (`raider_superheavy.tscn`)
- **Summary:** Fast for its size, carries every weapon, and pirate packs follow it.
- **Strengths / Weakness / Quirk:** `speed for its size, reach` / `costly` / `leads packs, spares those who yield`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

---

### 3.4 Scavengers (4)

#### 15. `scavenger_light` — **Picker** (`scavenger_light.tscn`)
- **Summary:** A tiny, sneaky picker that creeps in for scraps and flees at first sight.
- **Strengths / Weakness / Quirk:** `cheap, sneaky` / `fragile` / `quiet, quick to flee`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 16. `scavenger_medium` — **Vulture** (`scavenger_medium.tscn`)
- **Summary:** The fastest hull of its weight: it circles fights, burns in, finishes cripples with its lance and harpoons the wreck.
- **Strengths / Weakness / Quirk:** `fastest medium, a lance` / `tiny hold` / `stalks fights, no mercy`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 17. `scavenger_heavy` — **Salvage tug** (`scavenger_heavy.tscn`)
- **Summary:** An armoured tug with decoys: slow, steady, and it never runs.
- **Strengths / Weakness / Quirk:** `tough, decoys` / `slow` / `never runs home`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 18. `scavenger_superheavy` — **Ghost barge** (`scavenger_superheavy.tscn`)
- **Summary:** Jams sensors with dampers, scatters decoys, and slips in quietly.
- **Strengths / Weakness / Quirk:** `hard to lock, decoys` / `no armour to speak of` / `sneaks`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

---

### 3.5 Traders (5)

#### 19. `trader_light` — **Courier** (`trader_light.tscn`)
- **Summary:** Small and fast; it outruns trouble rather than facing it.
- **Strengths / Weakness / Quirk:** `fast` / `small hold, fragile` / `flees anything`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 20. `trader_medium` — **Smuggler** (`trader_medium.tscn`)
- **Summary:** Jams pursuers with a damper and runs quiet.
- **Strengths / Weakness / Quirk:** `hard to lock, big hold` / `fragile` / `sneaks, spares`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 21. `trader_heavy` — **Armed merchant** (`trader_heavy.tscn`)
- **Summary:** Two lasers and two missile racks, and it shoots back; it travels in caravans.
- **Strengths / Weakness / Quirk:** `armed, big hold` / `slow` / `returns fire while running`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 22. `trader_superheavy` — **Bulk hauler** (`trader_superheavy.tscn`)
- **Summary:** The biggest hold of all, bristling with missiles but fragile; it waits for escorts.
- **Strengths / Weakness / Quirk:** `biggest hold, missiles` / `fragile, slow` / `waits longest for a caravan`
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Rework role`
- **New Name (`en` / `uk`):** `> `
- **Role / Fit / Notes:** `> `

#### 23. `trader_subcapital` — **Bulk Freighter** (`trader_subcapital.tscn`)
- **Summary:** A sub-capital trade vessel with a massive cargo hold and heavy defensive batteries.
- **Strengths / Weakness / Quirk:** *(currently blank in `.tres` — needs filling)*
- **Action:** `[ ] Keep as-is   [ ] Rename   [ ] Retune fit/stats   [ ] Fill descriptions`
- **New Name (`en` / `uk`):** `> `
- **Strengths / Weakness / Quirk / Notes:** `> `

---

### 3.6 Optional New Ship Designs

Use this space for any new archetypes to add to the global roster (e.g., `scavenger_subcapital`, `raider_subcapital`, or a new medium/heavy niche):

| Proposed Archetype ID | Family | Weight Class | Proposed Name (`en` / `uk`) | Core Role & Loadout Idea |
| :--- | :--- | :--- | :--- | :--- |
| | | | | |
| | | | | |

---

## Section 4: Equipment & Loadout Philosophy Across Tiers

#### Q4.1 — Unarmed vs. Defensively Armed Workers (`prospector`, `scavenger`, `trader`)
- [ ] **Keep mixed progression:** Light workers are unarmed/minimal (`Courier`, `Picker`, `Rock-hopper`), while heavy/superheavy ones carry defensive missiles, lasers, or decoys.
- [ ] **Stricter separation:** Keep Scavengers & Traders mostly unarmed/utility-focused so they rely more heavily on escorts.

> Notes:
> 

#### Q4.2 — Utility & EW Gear Distribution (`harpoon`, `lance`, `damper`, `decoy`, `sensor`, `afterburner`)
Are any parts overused or underused across the 23 designs?
*(e.g., Dampers only appear on `Ghost barge` and `Smuggler`; Sensors only on `Gunship`, `Cruiser`, `Core miner`, `Mining barge`, `Pirate flagship`.)*

> Notes:
> 

#### Q4.3 — `ShipDesign` Tweaks vs. Evolved Bases
When retuning ships in this pass, should we:
- [ ] **Use `ShipDesign` hand tweaks** (`genes`, `shares`, `add_parts`, `remove_parts` + `refit_archetypes.gd`) on top of the existing evolved bases?
- [ ] **Keep evolved bases untouched** except for naming, descriptions, and missing sub-capital metadata?

> Notes:
> 

---

## Section 5: Open Notes & Priorities

> Top priorities or general thoughts for the ship roster pass:
> 
