# GDTLancer

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)

Harsh single-player space sandbox about fitting ships from parts and making a living on a frontier.

## Setting & Scope

- Raw, early-stage frontier: small isolated communities, logistically heavy spaceflight.
- 4 connected playable sectors: Elace (home), Cob, Lywin, Vidr.
- 7 factions: Verdant Prospectors, Agri-Forge Violet Group, Freelancers, Scavengers, Raiders, Syndicate, and roaming Xenohive.
- 19 canonical ship models across Combat, Industrial, Logistics, and Hive lines (light through sub-capital flagships).

## Gameplay

- Flight-first combat and autopilot: distance and relative velocity decide fights; tools fire automatically.
- Loadouts: lasers, cannons, guided missiles, kinetic lances, harpoons, PD/decoys, and utility modules (with diminishing-return stacking).
- Work: mining, salvage, hauling, escorting workers, leading wings, patrol duty, and faction-scoped bounty hunting / amnesty.
- Loss rule: losing a ship costs hull, fit, cargo, and unredeemed bounty vouchers; bank, home storage, and standing persist.

## Design Principles

- **One set of rules for everyone.** Player and AI follow the same rules; nothing is scripted.
- **Parts change verbs, not just numbers.** Every part has a distinct purpose.
- **A few interacting rules, not many rules.**
- **The world reacts by its rules.** E.g., predators weigh expected gain against risk.
- **Parity between player and NPCs.** Whatever an NPC knows or can do, the player gets an equivalent, and vice versa.

## Status

- 0.x playable sandbox (Linux & Android APK).
- Content and balance are still changing.

## Documentation

For developers (Linux, Godot 3.6; see [requirements](docs/GETTING_STARTED.md#requirements)), in reading order:

| # | Guide | For | Covers |
|---|---|---|---|
| 1 | [GETTING_STARTED.md](docs/GETTING_STARTED.md) | New contributors | Setup, first run, DevTool basics, two guided edits |
| 2 | [CONTENT.md](docs/CONTENT.md) | Content authors | Content structure, step-by-step tasks, per-kind reference |
| 3 | [MAINTAINING.md](docs/MAINTAINING.md) | Maintainers | Checks, releases, evolution balance runs, DevTool internals |

Additional docs:
- [ISLANDS.md](docs/ISLANDS.md): one-time setup for multi-machine evolution runs.
- [UI_LABELS.md](docs/UI_LABELS.md): UI text entries and their theme variations.
- [CATALOG.md](tools/data/CATALOG.md): generated list of ship designs, archetypes, and evolution drafts.
- [docs/godot/](docs/godot/): offline Godot 3.6 shader reference pages.

## License

- Licensed under **GPL-3.0-or-later** — see [LICENSE.md](LICENSE.md).
- AI usage disclosure — see [AI-ACKNOWLEDGEMENT.md](AI-ACKNOWLEDGEMENT.md).
