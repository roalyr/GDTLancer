# Faction, Role & Frontier Economy Rework — Design Query

> **Purpose:** This document is a structured design questionnaire and specification template for reworking GDTLancer's **factions**, **ship roles & AI behaviors**, **in-lore economy**, and **sector mixes**.
>
> **Scope & Philosophy:** Per `README.md`, GDTLancer is *"a raw, early-stage frontier. There are no sprawling empires or massive navies, only small, isolated communities where spaceflight is rare, perilous and logistically heavy."*
> The goal is **not** to build a dynamic economy simulation or dynamic NPC faction diplomacy, but to make what is **apparent to the player**—station inventories, prices, ship silhouettes, AI behavior, radio chatter, and sector populations—consistent, readable, and narratively cohesive.
>
> **How to fill this out:**
> - Mark chosen options with `[x]` (e.g., `- [x] Option A`).
> - Fill in `> Answer:` lines and table cells with your decisions, faction IDs, names, and notes.
> - Leave anything you want to defer marked `TBD` or add notes in the open sections.
> - Once filled out, this document will serve as the single source of truth for implementation.

---

## Table of Contents

1. [Section 1: In-Lore Economy & Frontier Narrative Foundation](#section-1-in-lore-economy--frontier-narrative-foundation)
2. [Section 2: Faction Taxonomy, Count & Identity](#section-2-faction-taxonomy-count--identity)
3. [Section 3: Diplomacy, Standing & Docking Rules](#section-3-diplomacy-standing--docking-rules)
4. [Section 4: Ship Roles, 23 Archetypes & AI Behaviors](#section-4-ship-roles-23-archetypes--ai-behaviors)
5. [Section 5: Sector Composition, Mixes & Inter-Sector Traffic](#section-5-sector-composition-mixes--inter-sector-traffic)
6. [Section 6: Technical Scope, Localization & Phasing](#section-6-technical-scope-localization--phasing)

---

## Section 1: In-Lore Economy & Frontier Narrative Foundation

### 1.1 Current Commodity Reference Table

All 6 commodities currently defined in `database/commodities/*.tres`:

| Template ID         | Display Name    | `base_value` (WP) | `unit_mass` (kg) | Value Density (WP/kg) | Current Sources (`sells` / world)                                                       | Current Sinks (`buys`)                                                                                    | Narrative Role                                   |
|:--------------------|:----------------|:-----------------:|:----------------:|:---------------------:|:----------------------------------------------------------------------------------------|:----------------------------------------------------------------------------------------------------------|:-------------------------------------------------|
| `commodity_fuel`    | Starship Fuel   |        25         |       50.0       |         0.50          | Elace Home (`1.0`), Cob Station (`1.2`), Lywin Station (`1.2`), Vidr Waystation (`1.5`) | Generic `*` buyers                                                                                        | Lifeblood of jump travel & logistics             |
| `commodity_ore`     | Ore             |        90         |      100.0       |         0.90          | Asteroid fields (mined by Prospectors & player)                                         | Elace Home (`0.7`), Outposts (`0.6`), Elace Refinery (`1.4`), Cob Salvage (`1.1`), Lywin Exchange (`1.3`) | Bulky raw extraction; local refining             |
| `commodity_scrap`   | Scrap Metal     |         5         |      100.0       |         0.05          | Ship wrecks (salvaged by Scavengers & player)                                           | Cob Salvage (`1.3`), Lywin Exchange (`1.0`), generic `*` buyers                                           | Heavy, low-margin battlefield/derelict recycling |
| `commodity_biotech` | Biotech         |        60         |       30.0       |         2.00          | Elace Home (`1.0`), Verdant (`0.7`), **Xenohive wrecks** (`salvage_as`)                 | Violet (`1.4`), Cob Salvage (`1.3`), Vidr Waystation (`1.4`), Verdant (`0.5`)                             | Medical/bio-industrial stock & alien harvest     |
| `commodity_tech`    | Tech Components |        60         |       20.0       |         3.00          | Elace Home (`1.0`), Violet (`0.7`)                                                      | Verdant (`1.4`), Lywin Exchange (`1.3`), Violet (`0.5`)                                                   | Light, high-value avionics/hardware/rig parts    |
| `commodity_relic`   | Relic           |        120        |       40.0       |         3.00          | Derelicts / deep-space finds                                                            | Elace Refinery (`1.2`), Cob Salvage (`1.5`), Lywin Exchange (`1.2`), Vidr Waystation (`1.3`)              | Rare frontier windfall that justifies risk       |

---

### 1.2 Commodity List & In-Lore Origins

#### Q1.2.1 — Should we keep the exact 6 commodities or adjust/expand them?
- [ ] **Option A:** Keep the exact 6 commodities as-is (`Fuel`, `Ore`, `Scrap`, `Biotech`, `Tech`, `Relic`) and fix their narrative consistency via station buy/sell tables.
- [ ] **Option B:** Keep the 6 commodities, but rebalance `base_value` / `unit_mass` (e.g., make `Scrap` slightly more worthwhile, or `Fuel` heavier/cheaper).
- [ ] **Option C:** Add 1–2 new commodities to fill a narrative gap (e.g., *Frontier Supplies / Rations*, *Contraband / Chems*, *Refined Alloys*).

> Answer / Notes (if B or C, specify which commodities and why):
> Rations make sense, contraband does not since there are no authorities so to say. Relics should be made into relic alloys since otherwise it implies relic items or artifacts.
> Processed materials should be added so that we have both raws (ore, scrap, relic alloys) and processed ones.

#### Q1.2.2 — What is the in-lore origin of **Biotech** (`commodity_biotech`)?
Currently, `verdant` produces/sells Biotech (`0.7`), `xenohive` wrecks drop 100% Biotech (`salvage_as = "commodity_biotech"`), and `violet` buys Biotech (`1.4`).
- [ ] **Option A (Dual origin):** Biotech is cultured in small quantities by an agricultural/bio-cooperative, **and** harvested in richer/rawer form from Xenohive wrecks (explaining why brave pilots hunt hives).
- [ ] **Option B (Exclusive Xenohive harvest):** Remove Biotech from human station `sells` (or make it rare/expensive at hubs); Xenohive space is the *primary* source of Biotech, turning Vidr/hive sectors into a dangerous gold rush.
- [x] **Option C (Rework split):** Humans produce *Medical/Supplies* while Xenohive drops *Xeno-Biotech* (requires new commodity).

> Answer / Notes:
> Option C 

#### Q1.2.3 — What is the in-lore origin of **Relics** (`commodity_relic`)?
- [ ] **Option A:** Pre-frontier / old-era human expedition wrecks & data cores (explains why Refineries, Salvage Yards, and Tech hubs all buy them).
- [x] **Option B:** Non-human / ancient alien artifacts predating both humans and the Xenohive.
- [ ] **Option C:** Leave deliberately ambiguous ("old-world salvage") — just keep it rare and high-value.

> Answer / Notes:
> Option B, but not so much about intact mechanisms as it is about raw materials

#### Q1.2.4 — Role of **Scrap Metal** (`commodity_scrap`)
At 5 WP for 100 kg (0.05 WP/kg), Scrap Metal is ~18× less value-dense than Ore and ~60× less than Tech/Relics.
- [ ] **Option A:** Keep it intentionally low-margin so only dedicated **Scavengers** (and desperate rookies) bother stripping every battlefield, while Salvage Yards pay a markup (`1.3–1.6`) to keep them afloat.
- [x] **Option B:** Bump `base_value` slightly (e.g. `10–15 WP`) so scavenging hull wrecks feels rewarding alongside picking up Tech/Ore/Relic cargo.

> Answer / Notes:
> Option B, but also wrecks should drop small amounts of intact components / tech, which is only sourced from wrecks making it expensive part of the wreck (maybe wreck loot should be sorted in 3 tiers: bulk is scrap, less common is something like partially intact parts and rare fraction is the expensive intact components (likely from heavier and more expensive hulls)

---

### 1.3 Fuel & Refining Logistics

Currently, `elace_refinery` buys `commodity_ore` (`1.4`) and `commodity_relic` (`1.2`), but has `sells = {}`—it sells nothing! Meanwhile, generic hubs and stations sell `commodity_fuel` with no visible production chain.

#### Q1.3.1 — How should the **Ore → Fuel / Tech** chain read to the player?
- [x] **Option A (Refineries produce Fuel):** Refineries (`refinery.tscn`) buy `Ore` (and `Scrap`) at strong prices and **sell `Starship Fuel` cheap** (e.g. `0.7–0.85`). Hubs/Waystations resell Fuel at `1.0–1.5+` depending on remoteness.
- [ ] **Option B (Extractive Co-op controls Fuel):** The Mining/Extractive Cooperative refines Fuel at its main stations (`0.8–0.9`), while Refineries are independent processors buying Ore/Scrap and selling Fuel (`0.85`) + Tech/Alloys.
- [ ] **Option C (Keep Refineries as Ore sinks only):** Refineries stay pure industrial sinks (`buys` Ore/Scrap at high prices, `sells = {}`), and Fuel continues to be sold by stations/waystations by sector remoteness.

> Answer / Notes:
> Option A

#### Q1.3.2 — Rim Fuel Price Gradient (Conveying "Logistically Heavy Spaceflight")
Should Fuel prices visibly scale by sector remoteness/danger?
- [ ] **Yes — Core/Refinery:** `0.7–0.9` | **Hub (Elace):** `1.0` | **Frontier (Cob/Lywin):** `1.15–1.25` | **Deep Rim (Vidr):** `1.4–1.6`
- [x] **No — Keep flatter pricing** (`1.0–1.2` everywhere) so jumping never feels punishing.

> Answer / Notes:
> No, for now. Will tweak maually later

---

### 1.4 Station Archetypes & Visual/Economic Roles

Existing station prefabs in `scenes/prefabs/station/`:
- `placeholders/haven.tscn` (major cooperative/faction hub)
- `placeholders/post.tscn` (frontier outpost)
- `placeholders/refinery.tscn` (industrial/refining facility)
- `placeholders/den.tscn` (pirate/outlaw base)
- `xenohive_hive.tscn` (alien hive)

Fill in how each station archetype should look and behave economically:

| Station Archetype          | Prefab (`model`)              | Typical Owner Type             |        Repair / Rearm         | Defense Platforms | `sells` (Produces)            | `buys` (Consumes / Pays Best For)                    | In-Lore Purpose                                          |
|:---------------------------|:------------------------------|:-------------------------------|:-----------------------------:|:-----------------:|:------------------------------|:-----------------------------------------------------|:---------------------------------------------------------|
| **Free Port**              | `haven.tscn` / `post.tscn`    | Free Pilots                    |        Repair + Rearm         |        2–3        | Fuel (markup by rim)          | `*` (baseline), Relics/Biotech at rim                | Neutral crossroads, fuel depot, market                   |
| **Cooperative Hub**        | `haven.tscn`                  | Lawful Co-op                   |        Repair + Rearm         |        3–4        | Specialty good (+ Fuel?)      | Needs of specialty, `*` (`0.8–0.9`)                  | Civic & trade anchor for a faction                       |
| **Mining Outpost**         | `post.tscn`                   | Extractive Co-op / Free Pilots |     Repair + lances, decoys   |        1–2        | None (or basic Fuel)          | Ore (`0.6–0.8` or `1.1`)                             | Forward mining staging post (`prefer_role = prospector`) |
| **Refinery**               | `refinery.tscn`               | Neutral / Co-op / Scavenger    |    Repair + lances, decoys    |        1–2        | Fuel (`0.75–0.9`)?            | Ore (`1.3–1.5`), Scrap (`1.2`), Relic alloys         | Turns raw rock/scrap into usable fuel & stock            |
| **Ship Yard**              | `refinery.tscn`               | Neutral / Co-op / Scavenger    |    Repair + Rearm             |        3-4        | Fuel / Ship hulls / equipment | Alloys, tech,                                        | Ship manufacturer, strategic for each faction            |
| **Pirate Den**             | `den.tscn`                    | Pirates / Outlaws              | Repair + Rearm (outlaws only) |        0–2        | None (or cheap stolen goods?) | `*` (`0.6–0.75` fence)                               | Hidden raid base & fence                                 |
| **Xenohive**               | `xenohive_hive.tscn`          | Xenohive                       |         N/A (hostile)         |  0 (hive guards)  | N/A                           | N/A                                                  | Alien brood nest (`territory`)                           |

> Answer / Edits to Station Archetypes above:
> This table will need another pass

---

## Section 2: Faction Taxonomy, Count & Identity

### 2.1 Generic Faction Types & Count

Target: **At least 1 (up to 2) of each generic faction type** so sectors can host distinct combinations. Mark which slots you want in the final roster:

1. **Lawful Cooperatives** *(organized communities: `escorts`, `patrol_wages`, `distress`)*
   - [x] **2 Factions (Recommended):** Asymmetrical specialists (e.g., *Extractive/Mining Co-op* + *Industrial/Tech/Security Co-op*)
   - [ ] **1 Faction:** Single unified lawful frontier authority

2. **Free Unaffiliated Pilots** *(connective tissue, open docks, non-military)*
   - [x] **1 Faction:** Combined Free Port + Unaffiliated Pilots (`open_havens = true`, `loose_affiliation = true`, no sub-capitals)
   - [ ] **Split (2 entries):** `freeport` (neutral station authority) + `independents` (roaming unaffiliated pilots/traders)

3. **Scavengers** *(battlefield/wreck recyclers)*
   - [x] **1 Faction:** Neutral Salvage Guild (trades with everyone, scavenges wrecks, runs Salvage Yards)
   - [ ] **2 Factions:** Neutral Salvage Guild **+** Opportunistic Wreckers / Vultures (aggressive scavengers who finish off cripples and clash with security patrols)

4. **Pirates / Outlaws** *(predators & black market)*
   - [x] **2 Factions (Recommended):** Brutal/territorial **Raiders / Reavers** **+** Stealthy/commercial **Smugglers / Syndicate**
   - [ ] **1 Faction:** Single unified Pirate faction (`raiders`)

5. **Xenohive / Aliens** *(non-economic territorial threat & Biotech source)*
   - [x] **1 Faction:** Classic territorial **Xenohive**
   - [ ] **2 Factions:** Territorial **Xenohive** **+** Nomadic / Deep-Space **Void Swarm** (no fixed hive `territory`, roams deep sectors)

6. **Any other generic faction type?** (e.g., *Bounty Hunters / Mercenary Guild*, *Scientific / Relic Expedition*, *Religious/Isolationist Sect*)
   - [x] None — the 5 types above cover everything cleanly
   - [ ] Add 1 extra type: `______________________________`

> Answer / Notes on Faction Count & Types:
> 

---

### 2.2 Continuity vs. Clean Rename

How should we handle the existing 5 faction IDs (`verdant`, `violet`, `freeport`, `raiders`, `xenohive`)?
- [x] **Option A (Evolve in place):** Keep existing IDs (`verdant`, `violet`, `freeport`, `raiders`, `xenohive`), specialize their roles/names, and add new `.tres` files for the new factions (`scavengers`, `syndicate`, etc.).
- [ ] **Option B (Keep internal IDs, rename display names):** Keep `verdant`/`violet`/etc. as internal IDs (minimal churn in `sector_arena` & evolution pools), change `display_name` to match the new lore.
- [ ] **Option C (Clean slate):** Rename IDs and display names to match the new lore (e.g., `mining_coop`, `tech_corp`, `free_pilots`, `salvage_guild`, `reavers`, `syndicate`, `xenohive`), and update `Constants.EVO_FACTIONS`, `EVO_SEEDS`, and `sector_arena` accordingly.

> Answer / Notes:
> Verdant and violet can have compound names like "verdant prospectors".

---

### 2.3 Detailed Fillable Faction Spec Cards

Fill out the cards below for each faction you want in the game. (Leave unused optional cards blank or mark `SKIP`.)

#### Faction Card 1 — Lawful Cooperative #1 (Extractive / Resource Focus)
- **Proposed `template_id`:** `> verdant` *(e.g. `verdant` or `...`)*
- **Display Name (`en` / `uk`):** `> Verdant Prospectors / Зелені старателі`
- **HUD / Hull Color (RGB or description):** `> ` *(currently green `0.45, 1, 0.35`)*
- **In-Lore Economic Niche:**
  - Produces / Sells: `> mechanical component, alloy billets, heavy mavhinery` *(e.g. Ore, Fuel, Biotech?)*
  - Consumes / Buys: `> ore, fuel` *(e.g. Tech Components, Fuel?)*
  - Narrative Identity: `> miners and refinery workers` *(e.g. hardy frontier miners, refinery workers, agrarian/bio-domes)*
- **Starting Standing (`-1.0` to `1.0`):** `> 0.0` *(e.g. `0.0` or `0.2`)*
- **Enemies (`enemies` list):** `> raiders`
- **Flags:**
  - `outlaw`: `[ ] true  [x] false`
  - `open_havens`: `[x] true  [ ] false`
  - `distress`: `[x] true  [ ] false`
  - `escorts`: `[x] true  [ ] false`
  - `patrol_wages`: `[ ] true  [x] false`
  - `subcapitals`: `[x] true (prospectors)  [ ] false` *(which families: `prospector`, `trader`, `fighter`?)*
- **Pilot Skill Mix (`rookie` / `regular` / `veteran` / `ace`):** `> as suggested` *(e.g. `0.35 / 0.35 / 0.20 / 0.10`)*
- **Fleet Archetype Mix:** `> as suggested, no scavangers` *(e.g. 45% Prospector, 25% Trader, 30% Fighter — no Scavengers?)*
- **Inter-Sector `traffic`:** `> likely none` *(e.g. `prospector: 2, trader: 1` or none)*
- **Flavor / Radio Notes:** `> asteroid / relic / belt / mining / hauling reports / something generiv for idle talk (in simple language, no jargon)`

---

#### Faction Card 2 — Lawful Cooperative #2 (Industrial / Tech)
- **Proposed `template_id`:** `> violet` *(e.g. `violet` or `...`)*
- **Display Name (`en` / `uk`):** `> Agri-Forge Violet group / Агрофордж Вайлет груп (just transliteration)`
- **HUD / Hull Color:** `> ` *(currently violet `0.85, 0.45, 1`)*
- **In-Lore Economic Niche:**
  - Produces / Sells: `> consumer goods, digital devices, food, meds, etc` *(e.g. Tech Components)*
  - Consumes / Buys: `> alloys, biotech, partially functional scrap, fuel` *(e.g. Ore, Biotech, Relics)*
  - Narrative Identity: `> manufacturers, famers, traders` *(e.g. corporate security, high-tech trade guild, disciplined patrols)*
- **Starting Standing (`-1.0` to `1.0`):** `> 0.0`
- **Enemies (`enemies` list):** `> outlaws`
- **Flags:**
  - `outlaw`: `[ ] true  [x] false`
  - `open_havens`: `[x] true  [ ] false`
  - `distress`: `[x] true  [ ] false`
  - `escorts`: `[x] true  [ ] false`
  - `patrol_wages`: `[ ] true  [x] false`
  - `subcapitals`: `[x] true (hauler)  [ ] false` *(e.g. `fighter_subcapital` Cruiser, `trader_subcapital`)*
- **Pilot Skill Mix (`rookie` / `regular` / `veteran` / `ace`):** `> as suggested` *(e.g. `0.20 / 0.35 / 0.30 / 0.15`)*
- **Fleet Archetype Mix:** `> 50% traders, 25% prospectors, 25% fighters` *(e.g. 50% Fighter, 35% Trader, 15% Prospector)*
- **Inter-Sector `traffic`:** `> not sure `
- **Flavor / Radio Notes:** `> convoys / trading-related ('We are hauling X from Y to Z, need escort') / comments on possibly hot spots ('outlaw activity is reported in X')`

---

#### Faction Card 3 — Free / Unaffiliated Pilots (Independents / Free Ports)
- **Proposed `template_id`:** `> freelancer` *(e.g. `freeport` or `independents`)*
- **Display Name (`en` / `uk`):** `> Freelancers / Найманці`
- **HUD / Hull Color:** `> ` *(currently sky-blue `0.45, 0.75, 1.0`)*
- **In-Lore Economic Niche:**
  - Produces / Sells: `> fuel reselling` *(e.g. Fuel reselling, frontier hub)*
  - Consumes / Buys: `> as suggested` *(e.g. `*` at baseline, local shortages)*
  - Narrative Identity: `> as suggested ` *(e.g. independent haulers, wildcat miners, neutral waystations)*
- **Starting Standing (`-1.0` to `1.0`):** `> 0.7` *(currently `0.7`)*
- **Enemies (`enemies` list):** `> raiders` *(e.g. `["raiders"]` or `[]`)*
- **Flags:**
  - `open_havens`: `[x] true  [ ] false`
  - `distress`: `[ ] true  [x] false`
  - `escorts`: `[x] true  [ ] false`
  - `patrol_wages`: `[x] true  [ ] false` *(should Free Ports pay patrol wages, or only organized co-ops?)*
  - `loose_affiliation`: `[x] true  [ ] false` *(proposed: no faction-wide `_assist` swarming)*
  - `subcapitals`: `[x] true (any)  [ ] false` *(recommended: `false`)*
- **Pilot Skill Mix (`rookie` / `regular` / `veteran` / `ace`):** `> generic ratio`
- **Fleet Archetype Mix:** `> as suggested` *(e.g. Light/Medium Traders, Prospectors, Light Scavengers, occasional Fighter)*
- **Inter-Sector `traffic`:** `> as suggested` *(e.g. `trader: 3, prospector: 2` — main connective tissue between sectors)*
- **Flavor / Radio Notes:** `> all kinds of (not sure)`

---

#### Faction Card 4 — Scavengers #1 (Salvage Guild / Neutral Recyclers)
- **Proposed `template_id`:** `> scavengers` *(e.g. `scavengers` or `salvage_guild`)*
- **Display Name (`en` / `uk`):** `> Scavengers / Збирателі`
- **HUD / Hull Color:** `> as suggested` *(suggested: amber/rust/ochre e.g. `0.9, 0.75, 0.35`)*
- **In-Lore Economic Niche:**
  - Produces / Sells: `> fuel, different grades of scrap` *(e.g. Fuel, or none)*
  - Consumes / Buys: `> consumer goods, scrap` *(e.g. Scrap `1.4`, Relic `1.4`, Biotech `1.2`)*
  - Narrative Identity: `> as suggested` *(e.g. scrapjacks who strip wrecks and recycle battlefields)*
- **Starting Standing (`-1.0` to `1.0`):** `> 0.0` *(e.g. `0.0`)*
- **Enemies (`enemies` list):** `> none` *(e.g. `[]` — neutral to all, or `["raiders"]`)*
- **Flags:**
  - `outlaw`: `[ ] true  [x] false`
  - `open_havens`: `[x] true  [ ] false` *(are Salvage Yards open to lawfuls, or also to smugglers?)*
  - `grey_market`: `[x] true  [ ] false` *(proposed: allows docking by/with grey-market ships)*
  - `distress`: `[ ] true  [x] false`
  - `escorts`: `[ ] true  [x] false`
  - `patrol_wages`: `[ ] true  [x] false`
  - `subcapitals`: `[x] true (scavenger)  [ ] false` *(recommended: `false`)*
- **Pilot Skill Mix (`rookie` / `regular` / `veteran` / `ace`):** `> genrric mix`
- **Fleet Archetype Mix:** `> as suggested + scavenger sub-capital` *(e.g. `scavenger_light/medium/heavy/superheavy` + `trader_light/medium`)*
- **Inter-Sector `traffic`:** `> not sure`
- **Flavor / Radio Notes:** `> all kinds of (not sure)`

---

#### Faction Card 5 — Scavengers #2 *(Optional: Aggressive Wreckers / Vultures)*
- **Include this faction?** `[ ] Yes   [x] No (Skip)`
- **Proposed `template_id`:** `> `
- **Display Name (`en` / `uk`):** `> `
- **HUD / Hull Color:** `> `
- **In-Lore Economic Niche:** `> ` *(e.g. predatory wreckers who finish off crippled ships and loot cargo)*
- **Starting Standing & Enemies:** `> `
- **Flags:** `> `
- **Fleet Archetype Mix:** `> ` *(e.g. `scavenger_medium` Vulture, `raider_light` Thief, `scavenger_heavy`)*
- **Flavor / Radio Notes:** `> `

---

#### Faction Card 6 — Pirates #1 (Predatory Raiders / Reavers)
- **Proposed `template_id`:** `> ` *(e.g. `raiders`)*
- **Display Name (`en` / `uk`):** `> Raiderd / Рейдери`
- **HUD / Hull Color:** `> as suggested` *(currently orange-red `1.0, 0.55, 0.3`)*
- **In-Lore Economic Niche:**
  - Produces / Sells: `> re-sell fuel` *(usually none — parasitic)*
  - Consumes / Buys: `> as suggested` *(e.g. `*` at `0.6–0.7` fence)*
  - Narrative Identity: `> as suggested` *(e.g. violent belt raiders, ambushers of miners and haulers)*
- **Starting Standing (`-1.0` to `1.0`):** `> -1.0` *(currently `-1.0`)*
- **Enemies (`enemies` list):** `> those who have them ad enemies mutually (add a guard check to dev tool to ensure that animosity is mutual)` *(all lawful co-ops + free pilots?)*
- **Flags:**
  - `outlaw`: `[x] true`
  - `distress`: `[ ] true  [x] false` *(usually `false`)*
  - `escorts`: `[ ] true  [x] false` *(usually `false`)*
  - `patrol_wages`: `[ ] true  [x] false` *(usually `false`)*
  - `subcapitals`: `[x] true  [ ] false` *(e.g. `false`, relying on `raider_superheavy` Pirate Flagship instead)*
- **Pilot Skill Mix (`rookie` / `regular` / `veteran` / `ace`):** `> generic mix`
- **Fleet Archetype Mix:** `> All raider ships, light and medium fighters` *(e.g. `raider_medium` Bruiser, `raider_heavy` Corsair, `raider_superheavy` Flagship, `fighter_light`)*
- **Inter-Sector `traffic`:** `> Not sure`
- **Flavor / Radio Notes:** `> Not sure`

---

#### Faction Card 7 — Pirates #2 (Smugglers / Shadow Syndicate)
- **Include this faction?** `[x] Yes   [ ] No (Skip)`
- **Proposed `template_id`:** `> syndicate` *(e.g. `syndicate` or `corsairs`)*
- **Display Name (`en` / `uk`):** `> Syndicate / Синдикат`
- **HUD / Hull Color:** `> as suggested` *(suggested: deep crimson/rose or dark gold)*
- **In-Lore Economic Niche:**
  - Produces / Sells: `> as suggested + fuel re-sell` *(e.g. cheap black-market Tech/Biotech, or fence only)*
  - Consumes / Buys: `> whatever lawfuls buy` *(e.g. high prices for `Relic`, `Tech`, `Biotech`)*
  - Narrative Identity: `> as suggested` *(e.g. stealthy cargo thieves, blockade runners, smugglers)*
- **Starting Standing (`-1.0` to `1.0`):** `> -0.3` *(e.g. `-0.3` neutral-wary instead of `-1.0` kill-on-sight, or `-1.0`?)*
- **Enemies (`enemies` list):** `> none, but unfriendly with lawfuls` *(e.g. Security Directorate only, or also Raiders #1?)*
- **Flags:**
  - `outlaw`: `[x] true  [ ] false`
  - `grey_market`: `[x] true  [ ] false` *(can dock at Salvage Yards / neutral dens?)*
  - `distress`: `[ ] true  [x] false`
  - `escorts`: `[x] true  [ ] false`
  - `subcapitals`: `[ ] true  [x] false`
- **Pilot Skill Mix:** `> generic mix`
- **Fleet Archetype Mix:** `> as suggested, but fighters are light and medium ` *(e.g. `raider_light` Thief, `trader_medium` Smuggler, `scavenger_superheavy` Ghost barge, `fighter_heavy` Missile boat)*
- **Inter-Sector `traffic`:** `> yes`
- **Flavor / Radio Notes:** `> not sure`

---

#### Faction Card 8 — Xenohive #1 (Territorial Alien Hive)
- **Proposed `template_id`:** `> xenohive` *(currently `xenohive`)*
- **Display Name (`en` / `uk`):** `> Xenohive (officially), in use Hive / Рій`
- **HUD / Hull Color:** `> as suggested` *(currently teal `0.35, 0.95, 0.75`, HUD bracket purple `0.72, 0.38, 1.0`)*
- **Custom Ship / Station Scene:** `xenohive_vessel.tscn` / `xenohive_hive.tscn`
- **In-Lore Ecological Niche:** `> as suggested` *(consumes Ore & wrecks to grow brood; drops `commodity_biotech`)*
- **Flags:**
  - `no_standing`: `[x] true`
  - `silent`: `[x] true`
  - `territory`: `> 5km` *(currently `5000.0` m)*
  - `hive_growth`: `[x] true` *(grows extra drones from delivered cargo mass)*
  - `salvage_as`: `commodity_biotech`
  - `alien_hud_color`: `[x] true`
- **Pilot Skill Mix:** `> unrated (all 100% judgement)`
- **Fleet Archetype Mix:** `> 33%/33%/33%` *(currently Fighter 50%, Prospector 30%, Scavenger 20%)*
- **Inter-Sector `traffic`:** `> none` *(currently none)*

---

#### Faction Card 9 — Extra / Custom Faction Slot *(Optional: 2nd Xenohive or Other)*
- **Include this faction?** `[ ] Yes   [x] No (Skip)`
- **Type:** `[ ] Nomadic Alien Swarm   [ ] Mercenary / Bounty Guild   [ ] Other: _________`
- **Proposed `template_id` & Display Name (`en` / `uk`):** `> `
- **In-Lore Niche, Flags & Fleet Mix:** `> `

---

## Section 3: Diplomacy, Standing & Docking Rules

### 3.1 Inter-Faction Relationship Matrix

Fill each cell with one of: **`WAR`** (attack on sight), **`RIVAL`** (closed docks, no war), **`NEUTRAL`** (ignore unless provoked/bounty), **`OPEN`** (welcome at docks / trade).

| Faction Type        | Lawful Verdant  | Lawful Violet   | Freelancers | Scavengers    | -             | Raiders    | Syndicate  | Xenohive |
|:--------------------|:---------------:|:---------------:|:-----------:|:-------------:|:-------------:|:----------:|:----------:|:--------:|
| **Lawful Verdant ** |        —        |    neutral      |    neutral  |   rival       |               |  war       |  rival     |  neutral |
| **Lawful Violet  ** |     neutral     |        —        |    neutral  |   rival       |               |   war      |  rival     |  neutral |
| **Freelancers**     |     neutral     |    neutral      |      —      |   neutral     |               |  war       |  neutral   |  neutral |
| **Scavengers**      |     rival       |   rival         |    neutral  |       —       |               |  rival     |  neutral   |  neutral |
| -                   |                 |                 |             |               |       —       |            |            |          |
| **Raiders**         |     war         |    war          |   war       |   rival       |               |     —      |  neutral   |  war     |
| **Syndicate**       |     rival       |   rival         |   neutral   |   neutral     |               |  neutral   |     —      |  neutral |
| **Xenohive**        |     neutral     |    neutral      |   neutral   |   neutral     |               |  war       |  neutral   |    —     |

---

### 3.2 Key Diplomatic & Standing Design Questions

#### Q3.2.1 — Relationship between Lawful Co-op #1 and Lawful Co-op #2
- [ ] **Option A (Hot War):** Like current Verdant vs. Violet—they fight on sight, creating constant battlefields for Scavengers and war bounties for the player.
- [ ] **Option B (Cold War / Rivalry):** Not at open war (`enemies` does not list each other), so they don't shoot on sight, **but** `open_havens = false` keeps their stations closed to each other—leaving trade arbitrage to Free Pilots and the player.
- [x] **Option C (Allied / Peaceful Specialists):** Friendly/neutral to each other; combat comes purely from Pirates, Wreckers, and Xenohive.

> Answer / Notes:
> 

#### Q3.2.2 — Free / Unaffiliated Pilots Standing & Retaliation (`loose_affiliation`)
Currently, shooting one `freeport` ship drops standing with the entire `freeport` faction and triggers `_assist` from nearby `freeport` ships.
- [x] **Option A (Loose Affiliation — Recommended):** Shooting an unaffiliated pilot creates a personal grudge (`_grudges`) and local criminal bounty, **without** triggering faction-wide `_assist` swarms or instant hostility at Free Port stations (unless the player kills many / goes hostile).
- [ ] **Option B (Standard Faction):** Keep current behavior where Free Pilots defend each other and share standing identically to cooperatives.
- [ ] **Option C (Split):** Free Port stations have standing/law enforcement, while roaming unaffiliated pilots have `no_standing` (react individually via grudges & bounties).

> Answer / Notes:
> 

#### Q3.2.3 — Docking Rules (`Havens.welcome_at`) & Grey Markets
Currently, docking is binary: `keeps_to_itself` (`outlaw` or `no_standing`) docks *only* at its own faction's havens; everyone else docks at their own, neutral (`""`), or `open_havens`.
- [ ] **Option A (Keep current binary rule):** Clean and simple; outlaws dock only at outlaw dens, everyone else uses own/neutral/open havens.
- [x] **Option B (Add `grey_market` / Salvage Yard tier):** Neutral/Scavenger/Grey-market havens (`grey_market = true`) also welcome Smugglers/Pirates #2 (or all non-xenohive ships), creating shady crossroads where lawfuls, scavengers, and smugglers cross paths.

> Answer / Notes:
> Although stanfing should take precedence

#### Q3.2.4 — Bounties & War Bounties (`bounty.gd`)
- Should **all** lawful factions post bounties on killers and pay war bounties?
  - [x] Yes (current behavior for any faction with `has_standing`)
  - [ ] Only organized factions (`patrol_wages = true`); Pirates/Scavengers/Free Pilots don't post formal bounties (or Pirates don't post bounties on lawfuls).

> Answer / Notes:
> 

---

## Section 4: Ship Roles, 23 Archetypes & AI Behaviors

### 4.1 Reference Table of All 23 Existing Ship Designs

> This section needs clear decoupling of ship and pilot traits first

From `tools/data/ship_designs/design_*.tres`:

| Family         | Weight Class | Archetype ID            | Display Name    | Current Summary & Quirk                                                                   |
|:---------------|:-------------|:------------------------|:----------------|:------------------------------------------------------------------------------------------|
| **fighter**    | light        | `fighter_light`         | Skirmisher      | Fast, fragile fighter; picks fights, chases runners, never spares                         |
| **fighter**    | medium       | `fighter_medium`        | Escort          | Guards traders/wards; opens with missile from range, lets runners go                      |
| **fighter**    | heavy        | `fighter_heavy`         | Missile boat    | Hangs back and sneaks, fires missile volleys from far off                                 |
| **fighter**    | superheavy   | `fighter_superheavy`    | Gunship         | Slow fortress firing every weapon at once; others rally to it                             |
| **fighter**    | subcapital   | `fighter_subcapital`    | Cruiser         | Heavy combat sub-capital with large weapon batteries; rallies faction wing                |
| **prospector** | light        | `prospector_light`      | Rock-hopper     | Cheap little miner; sneaks, runs from anything armed                                      |
| **prospector** | medium       | `prospector_medium`     | Armed miner     | Mines with missiles at hand; shoots back while running, sticks with friends               |
| **prospector** | heavy        | `prospector_heavy`      | Core miner      | Deep-core miner with two lances and heavy sensor; won't chase                             |
| **prospector** | superheavy   | `prospector_superheavy` | Mining barge    | Slow armoured barge with decoys & heavy missile; mines in company                         |
| **prospector** | subcapital   | `prospector_subcapital` | Mining Carrier  | Sub-capital industrial prospector with heavy lances, lasers, and harpoons                 |
| **raider**     | light        | `raider_light`          | Thief           | Fast thief; harpoons cargo and runs, merciful, doesn't shoot while running                |
| **raider**     | medium       | `raider_medium`         | Bruiser         | Two medium cannons, no mercy; chases to the end, fights to the last                       |
| **raider**     | heavy        | `raider_heavy`          | Corsair         | Long laser beams and heavy lance; chases far, spares those who yield, big loot hold       |
| **raider**     | superheavy   | `raider_superheavy`     | Pirate flagship | Fast for its size, every weapon; leads pirate packs, spares those who yield               |
| **scavenger**  | light        | `scavenger_light`       | Picker          | Tiny, sneaky picker; creeps in for scraps and flees at first sight                        |
| **scavenger**  | medium       | `scavenger_medium`      | Vulture         | Fastest hull of its weight; circles fights, finishes cripples with lance & harpoons wreck |
| **scavenger**  | heavy        | `scavenger_heavy`       | Salvage tug     | Armoured tug with decoys; slow, steady, never runs home                                   |
| **scavenger**  | superheavy   | `scavenger_superheavy`  | Ghost barge     | Jams sensors with dampers, scatters decoys, slips in quietly                              |
| **trader**     | light        | `trader_light`          | Courier         | Small and fast; outruns trouble rather than facing it                                     |
| **trader**     | medium       | `trader_medium`         | Smuggler        | Jams pursuers with a damper and runs quiet; sneaks, spares                                |
| **trader**     | heavy        | `trader_heavy`          | Armed merchant  | Two lasers, two missile racks; returns fire while running, travels in caravans            |
| **trader**     | superheavy   | `trader_superheavy`     | Bulk hauler     | Biggest hold, bristling with missiles; waits longest for a caravan                        |
| **trader**     | subcapital   | `trader_subcapital`     | Bulk Freighter  | Sub-capital trade vessel with massive cargo hold and heavy defensive batteries            |

---

### 4.2 Current AI & Behavior Mismatches to Decide On

1. **Armed Scavengers (`Vulture`, `Ghost barge`)**
   Currently `ShipControllerAI.get_job()` only returns `"scavenge"` if `dps <= 0 and not can_charge()`. So `Vulture` (has lance) and armed scavengers default to `"patrol"` or `"hunt"` instead of seeking battlefields/distress beacons for wrecks.
   - [ ] **Fix it (Recommended):** Recognize scavenger builds (e.g., harpoon without lance & not outlaw, or via archetype/role metadata) so they run `"scavenge"` even when armed—circling hot beacons and distress calls to strip wrecks.
   - [ ] **Keep as-is:** Only completely unarmed ships scavenge.

2. **Raider vs. Fighter AI (`get_job()`)**
   Currently, `"hunt"` (targeting busy, lightly guarded beacons) is triggered *only* by `faction.outlaw == true`.
   - [ ] **Role-driven (Recommended):** Raider archetypes/kits (`raider_*`) prefer `"hunt"` regardless of faction, while `fighter_*` archetypes prefer `"patrol"`—OR outlaw factions still hunt by default.
   - [ ] **Faction-driven (Keep as-is):** `outlaw == true` decides `"hunt"`.

3. **Sub-Capital Spawning (`FactionRoster.subcapital_archetypes`)**
   Currently, *any* non-outlaw faction with `fighter`, `prospector`, or `trader` in `archetype_shares` spawns a sub-capital on a timer.
   - [ ] **Explicit `subcapitals` flag (Recommended):** Only factions with `subcapitals = true` spawn sub-capitals (e.g., Lawful Cooperatives yes; Free Pilots & Scavengers no).
   - [ ] **Also allow Pirate sub-capitals?** `[ ] Yes (if Pirate Flagship isn't enough)   [ ] No`

4. **Smuggling / Grey-Market Trading (`is_trader()`)**
   Currently, `trader_medium` (*Smuggler*) can't trade if its faction has no legal trading partners (`Havens.trades()`).
   - [ ] **Enable grey-market smuggling:** Allow Syndicate/Smuggler traders to buy/sell at neutral, salvage, or grey-market stations (or run high-value cargo between fringes).
   - [ ] **Keep standard trading:** Only lawful/open factions run `trader` AI.

5. **Active Peacekeeping / Bounty Hunting**
   Currently, `Bounty.is_worth_hunting()` only triggers if a ship *happens* to scan a high-bounty target nearby.
   - [ ] **Keep passive on-sight** (simple, emergent).
   - [ ] **Add active patrol bias:** Security/Directorate patrols weight high-heat or outlaw-visited beacons higher when choosing patrol destinations.

6. **Territorial Bubbles (`territory`) vs. Alien Drone Growth (`hive_growth`)**
   Currently, `territory > 0` in `FactionTemplate` triggers Xenohive drone growth, hive-guard splitting, and traffic hotspot avoidance.
   - [ ] **Decouple flags (Recommended):** Separate `territory` (attack intruders within X meters of station) from `hive_growth` (alien drone spawning from delivered mass) and `alien_hud_color` (purple HUD brackets).
   - Should any **human** faction have a small `territory` exclusion zone (e.g., a paranoid/secretive base)? `[ ] Yes: __________   [ ] No`

> Answer / Notes on AI & Behaviors:
> Need to decouple ship from pilot behavior

---

### 4.3 Archetype Gaps / Design Tweaks

Are any of the 23 archetypes missing a needed variant, or should any design be tweaked for the new factions?
*(e.g., an unarmed `scavenger_medium` salvage ship separate from `Vulture`, or a `raider_subcapital`?)*

> Answer / Notes:
> 

---

## Section 5: Sector Composition, Mixes & Inter-Sector Traffic

### 5.1 Current Sector Topology & Havens Summary

| Sector ID      | Name  | Connections      | Current Havens (`faction`)                                                                                                                          |   |
|:---------------|:------|:-----------------|:----------------------------------------------------------------------------------------------------------------------------------------------------|:-------------------------------------------------------------------|
| `sector_elace` | Elace | Cob, Lywin, Vidr | Elace Freeport (`freeport`), Verdant Post (`verdant`), Violet Post (`violet`), Refinery (`"freeport"`), Syndicate Den (`syndicate`)                 |   |
| `sector_cob`   | Cob   | Elace            | Verdant Hub (`verdant`), Cob Salvage Yard (`scavengers`), Syndicate Den (`syndicate`)                                                               |   |
| `sector_lywin` | Lywin | Elace, Vidr      | Violet Hub (`violet`), Lywin Exchange (`freeport`), Syndicate Den (`syndicate`)                                                                     |   |
| `sector_vidr`  | Vidr  | Elace, Lywin     | Vidr Freeport (`freeport`), Vidr Xenohive (`xenohive`), Raider Den (`raiders`), Verdant mining post ('verdant'), Violet trading post ('violet')     |   |

---

### 5.2 Rework Plan for the 4 Playable Sectors

> See table above          


---

### 5.3 Inter-Sector Traffic (`Traffic`)

Currently, `Traffic` spawns physical travelers only when the player is in `Constants.TRAFFIC_SECTORS` (`["sector_elace"]`), pulling from each faction's `traffic` dictionary (`raiders: {"": 4}`, `verdant: {"fighter": 2, "prospector": 3}`, `violet: {"fighter": 2, "prospector": 3}`, `freeport: {}`).

#### Q5.3.1 — Which factions should run inter-sector `traffic`?
- [ ] **Option A (Realistic Logistics):** Mostly **Free Pilots** (`trader`, `prospector`), moderate **Lawful Co-op** convoys (`trader`, `fighter`), occasional **Smugglers/Raiders** (`raider`), and **Scavengers** (`scavenger`).
- [x] **Option B (Balanced Mix):** Every human faction contributes a small number of travelers.

> Answer / Notes:
> 

#### Q5.3.2 — Where should travelers physically spawn?
- [ ] **Keep `TRAFFIC_SECTORS = ["sector_elace"]`** (Elace as the crossroads hub; outer sectors use their own haven populations).
- [x] **Expand `TRAFFIC_SECTORS` to all connected sectors** (or hub sectors) so travelers visibly jump into Cob/Lywin/Vidr too.

> Answer / Notes:
> 

---

## Section 6: Technical Scope, Localization & Phasing

### 6.1 Expected Implementation Touchpoints

When this query is finalized, implementation will touch:
- **Schema & Logic:**
  - `schema/faction_template.gd` (new decoupled flags: `hive_growth`, `subcapitals`, `loose_affiliation`, `grey_market`, `alien_hud_color`)
  - `src/modules/piloting/ship_controller_ai.gd` (`get_job()` armed scavenger fix, role-based hunting, `loose_affiliation` assist check)
  - `src/core/systems/havens.gd` (`welcome_at` grey-market / salvage-yard rules if chosen)
  - `src/core/systems/faction_roster.gd` (`subcapital_archetypes` flag check)
  - `src/core/systems/agent_system.gd` & `src/autoload/Evolution.gd` (`hive_growth` flag check instead of `territory > 0`)
  - `src/core/ui/main_hud/target_kinds.gd` & `src/autoload/Constants.gd` (replace hardcoded `XENOHIVE_FACTION` with flag; update `EVO_FACTIONS`, `EVO_SEEDS`, `TRAFFIC_SECTORS`)
- **Data & Scenes:**
  - `database/factions/*.tres` (reworked & new factions)
  - `database/commodities/*.tres` (if any commodity changes)
  - `assets/art/materials_generic/mat_hull_faction_*.tres` (hull/station paint materials for new factions)
  - `scenes/levels/sectors/*/*_layout.tscn` (updated havens, services, buy/sell tables, ship counts, and `sector_arena` if faction IDs change)
- **Localization & Validation (`AGENTS.md` rules):**
  - `database/strings/strings.json` (keep `en` and `uk` in sync for all faction names, station names, Help window entries)
  - `src/core/validation/content_validator.gd` (verify any new flags/references validate cleanly)
  - Run `python3 tools/dev.py tests` and `python3 tools/dev.py validate`.

### 6.2 Preferred Implementation Phasing

- [ ] **Phase 1 → Phase 2 → Phase 3 (Recommended):**
  1. **Phase 1:** Schema flags + AI/system fixes (`get_job()`, `subcapitals`, `hive_growth`, `loose_affiliation`, `havens`) + Faction `.tres` files & materials.
  2. **Phase 2:** Rework the 4 sector layouts & station buy/sell/fuel economy + `Traffic` roster.
  3. **Phase 3:** Update `sector_arena` / `EVO_FACTIONS` / `strings.json` (`en` & `uk` Help/lore) + full test & validation pass.
- [ ] **All in one pass** (once this document is filled out).

> Additional Notes / Constraints / Ideas:
> First we need to re-iterate on vurrent documet.
