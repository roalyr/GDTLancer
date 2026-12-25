# Getting started

Quick setup and two guided edits for working on GDTLancer (no code required).
Part of the [README](../README.md#documentation) guides. Next: [CONTENT.md](CONTENT.md).

**Contents**
- [Requirements](#requirements)
- [First run](#first-run)
- [Finding your way round the tool](#finding-your-way-round-the-tool)
- [Your first change: a word the player reads](#your-first-change-a-word-the-player-reads)
- [A change other files follow: tuning a part](#a-change-other-files-follow-tuning-a-part)
- [What next](#what-next)

## Requirements

Linux only (tools are made and tested on Linux):

| What | Version | Download | Needed for |
|---|---|---|---|
| Godot | 3.6.2, standard Linux x11 build | [3.6.2 page](https://godotengine.org/download/archive/3.6.2-stable/) ([x11 64-bit zip](https://github.com/godotengine/godot/releases/download/3.6.2-stable/Godot_v3.6.2-stable_x11.64.zip)) | Everything |
| Python | 3.9+ with `venv` and `pip` | Distro packages (`python3`, `python3-venv`) or [python.org](https://www.python.org/downloads/) | DevTool |
| git | Recent | Distro packages or [git-scm.com](https://git-scm.com/downloads) | Repo & commits |
| Blender | 3.6 LTS (3.6.22 tested) | [Blender 3.6 releases](https://download.blender.org/release/Blender3.6/) (`blender-3.6.22-linux-x64.tar.xz`) | Models only |

- **Use Godot 3.6.2 x11 even for CLI**: Godot 4 cannot open the project, and server/headless builds crash on its scenes.
- **Android APK (optional)**: run `python3 tools/dev.py apk` (or **apk** in Tools). It auto-downloads Godot 3.6 export templates, OpenJDK 17 (if missing), and Android SDK cmdline tools (`platform-tools`, `build-tools;33.0.2`, `platforms;android-33`), creates `~/.android/debug.keystore`, and updates `~/.config/godot/editor_settings-3.tres`. Manual reference: [Exporting for Android (Godot 3.6)](https://docs.godotengine.org/en/3.6/tutorials/export/exporting_for_android.html).
- **Already included**:
  - **GUT 7.4.3** in `addons/gut/` (Godot 3 test framework; do not upgrade to GUT 9).
  - **Textual 8.2.8** (`tools/devtool/requirements.txt`), auto-installed into `.dev/venv` on first run.
  - **GDFormat** plugin in `addons/gdformat/` (optional; requires `pip install "gdtoolkit==3.*"`).
- **Environment variables** (if binaries are not on `PATH`):
  - `GODOT=/path/to/godot` (Godot 3.6 x11 binary)
  - `BLENDER=/path/to/blender` (Blender 3.6; symlink `tools/blender` also works)
  - `GDTLANCER_APK=/path/to/file.apk` (Android debug APK output path)

## First run

1. Clone the repository.
2. Run `tools/dev.py` — creates `.dev/venv` with Textual and runs Godot import into `.import/` (< 1 min).
   - Standalone venv setup: `tools/devtool/setup.sh` (use `--fresh` to rebuild).
3. Check the **Overview** tab: red **Setup** lines flag missing/wrong Godot or Blender versions or missing import.
4. Play: Tools tab (`8`) → **Play**, or run `godot` in the repo root.

## Finding your way round the tool

Terminal UI for editing, validating, and reverting project data.

**Global keys:**
- `1`–`8`: switch tabs (press a parent tab again to cycle sub-tabs).
- `Tab` / `Shift+Tab`: move between panes.
- `Enter`: open or run selected item.
- `ctrl+s`: save. `ctrl+u`: undo last save (repeatable).
- `ctrl+k`: project search across scripts, docs, scenes, and data.
- `?`: key help (plain letters are per-tab actions shown in the footer).
- `q`: quit.

**Tabs** (per-tab keys in [CONTENT.md](CONTENT.md#the-development-tools-tabs)):

| Key | Tab | Purpose |
|---|---|---|
| `1` | Overview | Content checks, errors, and stale derived files |
| `2` | World | Sector scenes, havens/beacons/hazards, Economy, and Galaxy views |
| `3` | Factions | Diplomacy, rosters, and spawn mixes |
| `4` | Ships & Parts | **Archetypes** and **Parts & Economy** |
| `5` | Art & Audio | **Models** and **Shaders, Paints & Music** |
| `6` | Data & Constants | **Data files** and **Constants.gd** |
| `7` | Strings | Localized player-facing text (`en` / `uk`) |
| `8` | Tools | Play, tests, validation, APK export, git review/commit |

## Your first change: a word the player reads

1. Press `7` (**Strings**) and filter by `menu.button`.
2. Select `menu.button.new`, change English from `New` to `Begin`, and press `ctrl+s`.
3. Press `8` (**Tools**) → **Play** to verify the button reads `Begin`.
4. Quit the game and press `ctrl+u` in Strings to revert.

## A change other files follow: tuning a part

Part stats are derived from `law_genes`, and ship designs copy those genes. Edit the source genes; Overview flags and rebuilds derived files.

1. Press `4` (**Ships & Parts**) → **Parts & Economy** → `w` (weapons), select **Laser Mk I-light**, and press `Enter`.
2. Raise `law_genes.energy` slightly (e.g., `2.511` → `3`) and press `ctrl+s`.
3. Press `1` (**Overview**) → `a` to rebuild part stats from `law_genes`.
4. Press `f` on **Overview** to rebuild affected archetypes and `CATALOG.md` until all checks are green.
5. Press `8` (**Tools**) → `g` to review touched files (revert `energy` to `2.511`, save, and run `a`/`f` again to undo).

## What next

- **Authoring content:** [CONTENT.md](CONTENT.md) (start with [How the content fits together](CONTENT.md#how-the-content-fits-together) and [Common tasks](CONTENT.md#common-tasks)).
- **Terminology:** [CONTENT.md#glossary](CONTENT.md#glossary).
- **Tests, releases, and evolution:** [MAINTAINING.md](MAINTAINING.md).
