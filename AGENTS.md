# GDTLancer Project Rules

## Help & Localization
- Whenever gameplay mechanics, controls, HUD, docking/market/map tabs, or ship systems change, review and update Help window strings in `database/strings/strings.json` (`en` and `uk`).
- Keep `en` and `uk` entries in sync in `database/strings/strings.json` for every key.
- Never translate or transliterate proper/own names (ship names, faction names, station names, sector names, etc.) in `uk`; copy them as-is from `en`.
- Faction tags (`FactionTemplate.tag`) must make sense and follow the faction's display name (e.g., `AFV` for Agri-Forge Violet Group, `VP` for Verdant Prospectors).

## Balance & Module Stacking
- Utility/electronic-warfare modules that multiply or modify ship-wide capabilities (such as `sensor_strength`, `damper_mass`, and future similar modules) must be listed in `Constants.MODULE_STACK_PENALTY_STATS` so `ShipFit.compute_stats()` applies `ShipFit.stacked_sum()` diminishing returns across slots rather than linear stacking.

## Verification
- For fast iteration, use `python3 tools/dev.py tests_fast` (`unit` + `scenes` packs), `tests_content` (`validate` + live-content invariants), `tests_sim` (heavy physics/bridge), or `test_changed` (auto-selects packs from `git status`).
- After code or data changes, run `python3 tools/dev.py tests` and `python3 tools/dev.py validate`.
- Test hygiene: restore mutated globals in `before_each()`/`after_each()`, seed probabilistic tests (`seed(...)`), assert structural invariants rather than tunable numbers on live content, and suffix slow physics/integration tests `*_sim.gd`.
