# Compiled Game Data — DO NOT EDIT BY HAND

Everything under `database/compiled/` is **tool-generated** `.tres` output from authored sources in `tools/data/`:

- `database/compiled/parts/` ← compiled from `tools/data/part_designs/` by `tools/apply_laws.gd` (DevTool Overview: `a`)
- `database/compiled/archetypes/` ← compiled from `tools/data/ship_designs/` by `tools/refit_archetypes.gd` (DevTool Overview: `f`)

Never edit files here directly or expose them in `tools/devtool/data.py`; edit the source designs in `tools/data/` and recompile.
