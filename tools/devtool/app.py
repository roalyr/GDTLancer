"""
The development tool's menu (Textual): the project's content and its checks in one place.

    Overview         every content rule (ContentValidator), models to re-import, stale starters, sound
                     loops, derived data out of date (part stats, archetypes, CATALOG.md: a, f fix
                     them), missing programs (Godot, Blender), data changed in git
    World            each sector: its scene's bodies and belts and its layout's markers (havens, beacons,
                     hazards) on a map, each in a form; add, copy, remove; new sectors, copies of one, new
                     bodies, all named by the sector rules (SectorNames); each save is checked
    Factions         who is at war with whom (toggled in a matrix), each faction's pilots, archetypes (the mix they fly) and havens
    Ships & Parts    compiled archetypes (fitted mass, speed, guns, ShipDesign tweaks & prices, duels)
                     and the part/commodity/starting-kit/trade tables side by side
    Art & Audio      3D models (import, Blender, review sheet), shaders, faction paints, paint patterns, and music
    Data & Constants authored data files (tools/data/*_designs, database/*, materials, UI theme) and Constants.gd
    Strings          the game's words in every language (database/strings/strings.json): find, edit,
                     add, delete; empty translations, placeholders that differ and keys the code asks
                     for but the file lacks are listed as problems (ctrl+e shows only those)
    Tools            the APK and the newest outputs at a glance; every tool (tasks.py) to run; the
                     Maintainer group (evolution, releases, probes) and evolution's status on m

Godot does the reading, writing and checking (bridge.py), so the files stay as Godot writes them.
Keys are listed in the footer and on the help screen (?).
"""

from datetime import datetime
import copy
import glob
import json
import os
import re
import time
import subprocess

from textual import on, work
from textual.app import App, ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.coordinate import Coordinate
from textual.css.query import NoMatches
from textual.screen import ModalScreen
from textual.suggester import SuggestFromList
from textual.message import Message
from textual.widgets import (Button, DataTable, Footer, Header, Input, Label, Select, Static, Switch,
                             TabbedContent, TabPane, TextArea, Tree)

from rich.markup import escape

from . import changes, characters, constants, data, economy, evolution, models, search, strings, tasks, worldmap
from .bridge import Bridge, BridgeError, file_path

RESOURCE_FILES = {  # Resource type -> the files a field of it can point at
    "PackedScene": ("*.tscn",), "AudioStream": ("*.wav", "*.ogg", "*.mp3"), "Material": ("*.tres",),
    "ShaderMaterial": ("*.tres",), "Texture": ("*.png",), "Resource": ("*.tres",), "Shader": ("*.gdshader",),
    "Font": ("font_*.tres",), "StyleBox": ("style_*.tres",), "DynamicFontData": ("*.ttf", "*.otf"),
}
SKIPPED_DIRS = (".git", ".import", ".dev", "addons")
SECTOR_SCENES = "scenes/levels/sectors/*/*.tscn"  # A sector is its folder's <folder>.tscn; its layout <folder>_layout.tscn
MARKERS = "res://src/scenes/game_world/sector_layout/markers/"
GROUP_MARKERS = {"Havens": "haven_marker.gd", "Beacons": "beacon_marker.gd", "Hazards": "hazard_marker.gd"}
COPY_OFFSET = 2000.0  # m along x between a marker and its copy
SCENE = "@"  # World keys of what the sector scene places: "@" + its node path; "@" alone: the group
BODY_SCENES = "scenes/levels/sectors/*/*/*.tscn"  # A body is its folder's <folder>.tscn (SectorNames)
PREFABS = "scenes/prefabs/celestial/*.tscn"  # Shared celestial scenes a sector places as often as it likes
BODY_KINDS = ("star", "planet", "moon", "belt")
SECTORS_DIR = "res://scenes/levels/sectors/"
LOCATIONS_DIR = "res://database/locations/"
FACTIONS_DIR = "res://database/factions/"

HAVEN_PRESETS = [
    ("blank", "Blank (empty haven)", {}),
    ("hub", "Hub / Shipyard", {
        "model": {"$": "Resource", "path": "res://scenes/prefabs/station/placeholders/haven.tscn"},
        "seen_anywhere": True,
        "platforms": 3,
        "repair": True,
        "rearm": True,
        "shipyard": True,
        "buys": {"*": 0.8},
        "sells": {"commodity_fuel": 1.0},
    }),
    ("outpost", "Outpost (mining / trade)", {
        "model": {"$": "Resource", "path": "res://scenes/prefabs/station/placeholders/post.tscn"},
        "seen_anywhere": True,
        "platforms": 1,
        "repair": True,
        "rearm": False,
        "rearm_utility": True,
        "rearm_weapons": False,
        "sells": {"commodity_fuel": 1.1},
    }),
    ("refinery", "Refinery", {
        "model": {"$": "Resource", "path": "res://scenes/prefabs/station/placeholders/refinery.tscn"},
        "seen_anywhere": True,
        "platforms": 1,
        "repair": True,
        "rearm": False,
        "rearm_utility": True,
        "rearm_weapons": False,
        "buys": {"commodity_ore": 1.4, "commodity_scrap": 1.3},
        "sells": {"commodity_alloys": 0.9, "commodity_fuel": 0.8},
    }),
    ("den", "Den (Raider / Syndicate)", {
        "model": {"$": "Resource", "path": "res://scenes/prefabs/station/placeholders/den.tscn"},
        "seen_anywhere": False,
        "platforms": 1,
        "repair": True,
        "rearm": True,
        "buys": {"*": 0.7},
        "sells": {"commodity_fuel": 1.2},
    }),
    ("hive", "Xenohive", {
        "faction": "xenohive",
        "model": {"$": "Resource", "path": "res://scenes/prefabs/station/xenohive_hive.tscn"},
        "seen_anywhere": False,
        "platforms": 0,
        "repair": False,
        "rearm": False,
        "buys": {"*": 1.0},
    }),
]
HAVEN_PRESETS_BY_KEY = {key: (label, values) for key, label, values in HAVEN_PRESETS}

BEACON_PRESETS = [
    ("patrol", "Patrol point", {"kind": "patrol"}),
    ("field", "Rock field", {"kind": "field", "radius": 6000.0, "rocks": 25}),
    ("landmark", "Landmark", {"kind": "landmark", "player_visible": True}),
    ("entry", "Entry beacon", {"kind": "entry", "radius": 8000.0}),
]
BEACON_PRESETS_BY_KEY = {key: (label, values) for key, label, values in BEACON_PRESETS}

FACTION_PRESETS = [
    ("blank", "Blank (minimal faction)", {}),
    ("house", "Lawful House", {
        "distress": True, "escorts": True, "patrol_wages": True, "open_havens": True, "subcapitals": True,
        "starting_standing": 0.0,
    }),
    ("freeport", "Open Freeport", {
        "distress": True, "escorts": True, "patrol_wages": True, "open_havens": True, "loose_affiliation": True,
        "subcapitals": True, "starting_standing": 0.0,
    }),
    ("outlaw", "Outlaw / Raiders", {
        "outlaw": True, "distress": False, "escorts": False, "patrol_wages": False, "starting_standing": -0.7,
    }),
    ("syndicate", "Syndicate / Grey Market", {
        "outlaw": True, "grey_market": True, "escorts": True, "starting_standing": -0.3,
    }),
    ("hive", "Alien Hive", {
        "no_standing": True, "hive_growth": True, "alien_hud_color": True, "unrated_pilots": True,
        "silent": True, "territory": 25000.0, "salvage_as": "commodity_biotech",
    }),
]
FACTION_PRESETS_BY_KEY = {key: (label, values) for key, label, values in FACTION_PRESETS}

ROSTER_JOBS = [("", "(any / default)"), ("mine", "mine"), ("scavenge", "scavenge"), ("hunt", "hunt"), ("patrol", "patrol"), ("trade", "trade")]


def paint_material_choices():
    """[(res_path, label)] for hull/station materials: paint_*.tres first, then other library materials."""
    folder = os.path.join(tasks.ROOT, "assets/art/materials_generic")
    paints, others = [], []
    if os.path.isdir(folder):
        for fname in sorted(os.listdir(folder)):
            if not fname.endswith(".tres"):
                continue
            res = "res://assets/art/materials_generic/" + fname
            label = fname[:-5]
            if fname.startswith("paint_"):
                paints.append((res, label))
            else:
                others.append((res, label + " [dim](material)[/dim]"))
    return [("", "(none)")] + paints + others


def humanize_node_name(name):
    """Splits CamelCase or snake_case node names into Title Case ('VerdantPicketNorth' -> 'Verdant Picket North')."""
    text = re.sub(r"[_\-]+", " ", str(name or "").strip())
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", text)
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1 \2", text)
    return " ".join(part.capitalize() if not part.isupper() or len(part) > 2 else part for part in text.split())


def snake_id(name):
    """Converts a node name to lower_snake_case ('ElaceFreePort' -> 'elace_free_port')."""
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", str(name or "").strip())
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", text)
    text = re.sub(r"[^a-zA-Z0-9]+", "_", text).strip("_").lower()
    return text or "haven"


def home_sector():
    """The game's home sector (Constants INITIAL_SECTOR_ID)."""
    import re
    found = re.search(r'^const INITIAL_SECTOR_ID: String = "([^"]+)"', read_text("res://src/autoload/Constants.gd"), re.M)
    return found.group(1) if found else ""


def body_scenes():
    """[(res path, is a star)] of every sector's bodies (<folder>/<folder>.tscn), to make a new one like."""
    out = []
    for path in sorted(glob.glob(os.path.join(tasks.ROOT, BODY_SCENES))):
        if os.path.basename(path) != os.path.basename(os.path.dirname(path)) + ".tscn":
            continue  # A body's part (a star's sprite)
        with open(path, errors="ignore") as handle:
            out.append(("res://" + os.path.relpath(path, tasks.ROOT), "is_star = true" in handle.read()))
    return out


def prefab_scenes():
    return ["res://" + os.path.relpath(path, tasks.ROOT) for path in sorted(glob.glob(os.path.join(tasks.ROOT, PREFABS)))]


def own_body(scene, sector):
    """(kind, suffix) if `scene` is one of `sector`'s own bodies (by the naming rules), else None."""
    folder = SECTORS_DIR + sector + "/"
    if not scene.startswith(folder) or scene.count("/") != folder.count("/") + 1:
        return None
    stem = os.path.basename(scene)[:-len(".tscn")]
    word = sector[len("sector_"):]
    for kind in BODY_KINDS:
        head = "%s_%s" % (kind, word)
        if stem == head or stem.startswith(head + "_"):
            return kind, stem[len(head) + 1:]
    return None


def folder_texts(scene):
    """[(path, text)] of the files in a body scene's folder (for ctrl+u, before it goes)."""
    folder = os.path.dirname(file_path(scene))
    out = []
    for name in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        if os.path.isfile(os.path.join(folder, name)):
            out.append((os.path.dirname(scene) + "/" + name, read_text(os.path.dirname(scene) + "/" + name)))
    return out


def sector_scenes():
    """Absolute paths of the sector scenes (scenes/levels/sectors/<sector>/<sector>.tscn), sorted."""
    return [path for path in sorted(glob.glob(os.path.join(tasks.ROOT, SECTOR_SCENES)))
            if os.path.basename(path) == os.path.basename(os.path.dirname(path)) + ".tscn"]


def title_of(scene):
    """A node name for a new instance of `scene`: "planet_elace_d.tscn" -> "Planet Elace D"."""
    return " ".join(word.capitalize() if len(word) > 1 else word.upper() for word in os.path.basename(scene)[:-5].split("_"))
FAMILIES = ["fighter", "raider", "prospector", "scavenger", "trader"]
WEIGHTS = ["light", "medium", "heavy", "superheavy", "subcapital"]
CANONICAL_ORDER = [
    "hornet", "boar", "tiger", "condor", "orca",
    "basalt", "quartz", "cobalt", "crag", "dune",
    "pulse", "courier", "transit", "frontier", "epoch",
    "xeno_drone", "xeno_stalker", "xeno_ravager", "xeno_harvester",
]
GENE_BAR = 30  # Characters of a gene's bar


def archetype_order(name):
    if name in CANONICAL_ORDER:
        return (0, CANONICAL_ORDER.index(name), name)
    family, _, weight = name.rpartition("_")
    return (1, FAMILIES.index(family) if family in FAMILIES else len(FAMILIES),
            WEIGHTS.index(weight) if weight in WEIGHTS else len(WEIGHTS), family)


PILOT_LEVELS = ["ROOKIE", "REGULAR", "VETERAN", "ACE"]  # As Constants PILOT_LEVELS
PILOT_MAX_WEIGHTS = ("light", "medium", "heavy", "superheavy")


def shares_line(pairs, what, empty):
    """A share table's line under its rows: each key's share in %, or what an empty one means."""
    total = sum(v for v in pairs.values() if v > 0)
    if total <= 0:
        return empty
    return "Of its %s: %s." % (what, ", ".join("%s %d%%" % (key, round(100.0 * v / total)) for key, v in pairs.items() if v > 0))


def roster_text(faction, characters=None):
    """A faction's pilots, and its archetypes: each one's listed share and the share of its spawns
    that comes out (the bridge's `mix`: pilot levels cap the hull), with its character's name."""
    characters = characters or {}
    lines = []
    pilots = faction.get("pilot_shares") or {}
    lines.append("Pilots: " + (shares_line(pilots, "pilots", "").replace("Of its pilots: ", "") if pilots
                               else "[dim]the default shares[/dim]"))
    listed = {name: share for name, share in (faction.get("archetype_shares") or {}).items() if share > 0}
    mix = faction.get("mix") or {}
    if not listed:
        lines.append("Archetypes: [red]none: its havens fly nothing[/red]")
        return "\n".join(lines)
    total = sum(listed.values())
    lines.append("")
    lines.append("[b]Its archetypes[/b] (listed share -> share of its spawns):")
    for name in sorted(set(listed) | set(mix), key=archetype_order):
        lines.append("  %-24s %-16s %5.1f%% -> %5.1f%%  %s" % (name, characters.get(name, ("",))[0], 100.0 * listed.get(name, 0.0) / total,
                                                             100.0 * mix.get(name, 0.0), "#" * int(round(mix.get(name, 0.0) * 40))))
    previews = faction.get("variant_previews") or []
    if previews:
        lines.append("")
        lines.append("[b]Roster & variants[/b] (%d entries):" % len(previews))
        for entry in previews:
            name = entry.get("archetype", "?")
            if entry.get("variant"):
                name = "%s/%s" % (name, entry["variant"])
            job = " (%s)" % entry["job"] if entry.get("job") else ""
            pct = 100.0 * float(entry.get("spawn_share", 0.0))
            stats = "hull %.0f · %.0f m/s · %.1f dps · hold %d" % (
                float(entry.get("hull", 0.0)), float(entry.get("top_speed", 0.0)),
                float(entry.get("gun_dps", 0.0)), int(entry.get("cargo", 0)))
            lines.append("  %-26s %5.1f%%%s  [dim]%s[/dim]" % (name, pct, job, stats))
            if entry.get("behavior"):
                btext = ", ".join("%s=%.2g" % (k, v) for k, v in sorted(entry["behavior"].items()))
                lines.append("    [dim]behavior: %s[/dim]" % btext)
            for warn in entry.get("warnings") or []:
                lines.append("    [yellow]! %s[/yellow]" % escape(str(warn)))
    else:
        variants = [entry for entry in (faction.get("roster") or []) if isinstance(entry, dict) and entry.get("variant")]
        if variants:
            lines.append("")
            lines.append("[b]Named variants[/b] (%d):" % len(variants))
            for entry in variants:
                job = " (%s)" % entry["job"] if entry.get("job") else ""
                lines.append("  %s/%s%s  share %.2g" % (entry.get("archetype", "?"), entry["variant"], job, float(entry.get("share", 0.0))))
    subs = faction.get("subcapital_archetypes") or []
    if subs:
        sub_labels = ["%s (%s)" % (name, characters[name][0]) if name in characters else name for name in subs]
        lines.append("")
        lines.append("[b]Subcapitals:[/b] %s  [dim](timed spawns; edit subcapitals / subcapital_families in Data)[/dim]" % ", ".join(sub_labels))
    return "\n".join(lines)


def character_lines(character, price=None):
    """An archetype's character for the Archetypes tab: name and summary, its tweaks (the base's
    value -> its own) and their price (characters.py)."""
    if not character:
        return ["[yellow]No ship design[/yellow] (tools/data/ship_designs/): pick_archetypes makes one."]
    lines = ["Design: [b]%s[/b]%s" % (escape(character.get("name") or "(unnamed)"),
                                        (": " + escape(character["summary"])) if character.get("summary") else "")]
    tweaks = []
    for key, base_key, prefix in (("genes", "base_genes", ""), ("shares", "base_shares", "share ")):
        for name in sorted(character.get(key) or {}):
            base = (character.get(base_key) or {}).get(name)
            tweaks.append("%s%s %s -> %.2f" % (prefix, name, "%.2f" % base if isinstance(base, (int, float)) else "?", character[key][name]))
    tweaks += ["+" + part for part in character.get("add_parts") or []] + ["-" + part for part in character.get("remove_parts") or []]
    lines.append("  Tweaks: %s  [dim](base: %s)[/dim]" % (", ".join(tweaks) if tweaks else "none", escape(character.get("base_origin") or "?")))
    lines.append("  Price: %s" % (escape(price) if price else "[dim]not priced yet (p)[/dim]"))
    return lines


def gene_bar(value, low, high, default):
    """A gene's value on a bar from `low` to `high`: = up to it, | at the default."""
    def column(x):
        return min(GENE_BAR - 1, max(0, int(round((x - low) / max(high - low, 1e-9) * (GENE_BAR - 1)))))
    cells = ["=" if index <= column(value) else "-" for index in range(GENE_BAR)]
    cells[column(default)] = "|"
    return "".join(cells)


def swatch(color):
    """Two blocks in a colour ({"v": [r, g, b, a]}), as markup."""
    if not isinstance(color, dict) or "v" not in color:
        return "  "
    r, g, b = [max(0, min(255, int(c * 255))) for c in color["v"][:3]]
    return "[rgb(%d,%d,%d)]██[/]" % (r, g, b)


def project_files(patterns):
    """res:// paths of project files matching any of `patterns` (e.g. "*.tres")."""
    import fnmatch
    out = []
    for folder, dirs, names in os.walk(tasks.ROOT):
        dirs[:] = [d for d in dirs if d not in SKIPPED_DIRS]
        for name in names:
            if any(fnmatch.fnmatch(name, pattern) for pattern in patterns):
                out.append("res://" + os.path.relpath(os.path.join(folder, name), tasks.ROOT))
    return sorted(out)


def same(a, b):
    return json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)


def read_text(path):
    with open(file_path(path)) as handle:
        return handle.read()


def write_text(path, text):
    with open(file_path(path), "w") as handle:
        handle.write(text)


def catalog_stale():
    """What tools/data/CATALOG.md and the preset labels lack (classify_presets --check; [] when current)."""
    try:
        out = subprocess.run(tasks.godot_script("tools/classify_presets.gd", "--", "--check"), cwd=tasks.ROOT,
                             env=tasks.environment(), capture_output=True, text=True, timeout=300).stdout
    except (OSError, subprocess.TimeoutExpired):
        return []
    return [line[len("CLASSIFY stale: "):] for line in out.splitlines() if line.startswith("CLASSIFY stale: ")]


def plural(count, word):
    return "%d %s%s" % (count, word, "" if count == 1 else "s")


def open_file(path):
    """Opens a file in the desktop's program for it."""
    try:
        subprocess.Popen(["xdg-open", path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError:
        pass


def newest_files(folder, count, skip=(".import",)):
    out = []
    for base, _dirs, names in os.walk(folder) if folder and os.path.isdir(folder) else []:
        out += [os.path.join(base, name) for name in names if not name.endswith(skip)]
    return sorted(out, key=os.path.getmtime, reverse=True)[:count]


def age(path):
    import time
    seconds = max(0, time.time() - os.path.getmtime(path))
    for unit, size in (("d", 86400), ("h", 3600), ("min", 60)):
        if seconds >= size:
            return "%d %s ago" % (seconds // size, unit)
    return "just now"


def tools_status(evolution_dir, maintainer=True):
    """Evolution (with the maintainer tasks shown), the APK and the newest outputs, as markup lines."""
    lines = []
    if not maintainer:
        lines.append("[dim]m shows the maintainer tasks (evolution, new eras, releases, probes) and evolution's status[/dim]")
    elif evolution_dir is None:
        lines.append("[b]Evolution[/b]: (waiting for Godot to say where user:// is)")
    else:
        status_file = os.path.join(evolution_dir, "status.json")
        info = evolution.status(evolution_dir)
        number, label, guessed = evolution.era(evolution_dir)
        era_text = ("era %d%s%s" % (number, " (%s)" % label if label else "", ", guessed from backup names" if guessed else "")) if number else "era unknown"
        if info and info["running"] and info.get("islands"):
            waiting = info.get("waiting")
            lines.append("[b]Evolution[/b]: [green]islands running[/green] %s, a segment from t=%.1f h%s (updated %s) · x stops the run after it%s"
                         % (era_text, float(info.get("game_time", 0)) / 3600.0,
                            ", waiting for island%s %s" % ("s" if len(waiting) > 1 else "", ", ".join(str(k) for k in waiting)) if waiting else "",
                            age(status_file), " ([yellow]stop asked[/yellow])" if os.path.exists(os.path.join(evolution_dir, "stop")) else ""))
        elif info and info["running"]:
            lines.append("[b]Evolution[/b]: [green]running[/green] %s, t=%.1f h, %s lives, %s genomes, pace x%.1f (updated %s) · x asks it to stop"
                         % (era_text, float(info.get("game_time", 0)) / 3600.0, info.get("lives", "?"), info.get("genomes", "?"),
                            float(info.get("pace", 0)), age(status_file)))
        else:
            ended = (", last run %s %s at t=%.1f h" % (info.get("state", "?"), age(status_file), float(info.get("game_time", 0)) / 3600.0)) if info else ""
            lines.append("[b]Evolution[/b]: stopped, %s%s · n starts a new era (backs up and exports first)" % (era_text, ended))
        save = os.path.join(evolution_dir, "save_0.sav")
        backups = newest_files(os.path.join(evolution_dir, "backups"), 1)
        logs = newest_files(os.path.join(evolution_dir, "logs"), 1)
        lines.append("  save %s · newest backup %s · newest life log %s" % (
            age(save) if os.path.exists(save) else "none", ("%s, %s" % (os.path.basename(backups[0]), age(backups[0]))) if backups else "none",
            age(logs[0]) if logs else "none"))
    if os.path.exists(tasks.APK):
        lines.append("[b]APK[/b]: %s, %.0f MB, exported %s" % (tasks.APK, os.path.getsize(tasks.APK) / 1e6, age(tasks.APK)))
    else:
        lines.append("[b]APK[/b]: none at %s (Tools: apk)" % tasks.APK)
    newest = newest_files(tasks.OUT_DIR, 3)
    lines.append("[b]Newest outputs[/b] (.dev/out/, o opens the first): " + (", ".join("%s (%s)" % (os.path.relpath(path, tasks.OUT_DIR), age(path))
                                                                                    for path in newest) if newest else
                                                                                    "none yet (review sheets, previews and screenshots made from the menu land here; the probes write under user://)"))
    return "\n".join(lines)


def constant_number(name, fallback):
    """A number constant's value from Constants.gd, or `fallback`."""
    try:
        with open(os.path.join(tasks.ROOT, constants.PATH)) as handle:
            entry = next((e for e in constants.parse(handle.read()) if e.name == name), None)
        return float(entry.value) if entry else fallback
    except (OSError, ValueError):
        return fallback


def rock_list_text(paths):
    """FIELD_ROCK_MODELS's value as GDScript: two paths a line."""
    lines = ["\t" + ", ".join('"%s"' % path for path in paths[i:i + 2]) + "," for i in range(0, len(paths), 2)]
    return "[\n" + "\n".join(lines) + "\n]"


def standing_words(value):
    """What a standing means in play (Standing: at Constants STANDING_HOSTILE or below, hostile)."""
    if value <= constant_number("STANDING_HOSTILE", -0.6):
        return "hostile: its ships attack, its stations refuse docking"
    return "trusted" if value >= 0.5 else ("liked" if value > 0.1 else ("disliked" if value < -0.1 else "neutral"))


def traffic_count(faction):
    """How many of a faction's ships travel (FactionTemplate.traffic)."""
    traffic = faction.get("traffic") or {}
    return sum(int(n) for n in traffic.values()) if isinstance(traffic, dict) else 0


# --- Form fields ----------------------------------------------------------------------------------

class Special:
    """How one field gets an editor of its own instead of the generic one: `choices` for a text
    field picked from a list, `pairs` for a {key: number} dictionary edited row by row, `multi`
    for a list of strings picked from a dropdown, `roster` for FactionTemplate.roster entries, or
    `read_only` for informational fields displayed with optional `display(value)` formatting."""

    def __init__(self, choices=None, pairs=None, integer=False, default=1, about=None, total=None, any_key=None, multi=None,
                 allow_duplicates=False, roster=None, read_only=False, display=None):
        self.choices = choices or []  # [(value, label)]
        self.pairs = pairs  # [(key, label)] the rows' keys come from; None: not a pairs editor
        self.multi = multi  # [(value, label)] the rows' values come from; None: not a list editor
        self.allow_duplicates = allow_duplicates
        self.roster = roster  # {"archetypes": [...], "parts": [...], "ranges": {...}} or None
        self.integer, self.default = integer, default
        self.about = about  # (key, number) -> what that row means, e.g. its price
        self.total = total  # {key: number} -> a line under the rows
        self.any_key = any_key  # (key, label) offered first, e.g. ("*", "anything else")
        self.read_only = read_only
        self.display = display  # value -> str for read-only display


class PairRow(Horizontal):
    DEFAULT_CSS = """
    PairRow { height: auto; }
    PairRow Select { width: 44; }
    PairRow Input { width: 14; }
    PairRow .pair-about { width: 1fr; padding: 1 1; color: $text-muted; }
    PairRow Button { min-width: 5; width: 5; }
    """

    def __init__(self, options, key, number, integer):
        super().__init__()
        self.options, self.key, self.number, self.integer = options, key, number, integer

    def compose(self) -> ComposeResult:
        options = list(self.options)
        if self.key not in [value for value, _ in options]:
            options.insert(0, (self.key, "%s [red](unknown)[/red]" % self.key))
        yield Select([(label, value) for value, label in options], value=self.key, allow_blank=False)
        yield Input(value=str(self.number), type="integer" if self.integer else "number")
        yield Static("", classes="pair-about")
        yield Button("×", classes="pair-remove", tooltip="Remove this row")

    def pair(self):
        text = self.query_one(Input).value.strip()
        if text == "":
            raise ValueError("a row has no number")
        return self.query_one(Select).value, int(text) if self.integer else float(text)


class PairsEditor(Vertical):
    """A {key: number} field as rows: a key picked from a list, its number, what it means, and a
    button to remove it; "+ Add" adds a row, a line under them sums them up."""

    DEFAULT_CSS = """
    PairsEditor { height: auto; }
    PairsEditor .pairs-rows { height: auto; }
    PairsEditor .pairs-bottom { height: auto; }
    PairsEditor .pairs-total { padding: 1 1; width: 1fr; }
    """

    def __init__(self, special, value):
        super().__init__()
        self.special = special
        self.start = dict(value) if isinstance(value, dict) else {}
        self.options = ([special.any_key] if special.any_key else []) + list(special.pairs)

    def compose(self) -> ComposeResult:
        with Vertical(classes="pairs-rows"):
            for key, number in self.start.items():
                yield PairRow(self.options, key, number, self.special.integer)
        with Horizontal(classes="pairs-bottom"):
            yield Button("+ Add", classes="pair-add")
            yield Static("", classes="pairs-total")

    def on_mount(self):
        self.call_after_refresh(self.refresh_notes)

    def rows(self):
        return list(self.query(PairRow))

    def value(self):
        out = {}
        for row in self.rows():
            key, number = row.pair()
            if key in out:
                raise ValueError("%s is listed twice" % key)
            out[key] = number
        return out

    @on(Button.Pressed, ".pair-add")
    def add_row(self, event=None):
        if event is not None:
            event.stop()
        used = {row.query_one(Select).value for row in self.rows()}
        free = [key for key, _ in self.options if key not in used]
        if not free:
            self.app.notify("Every one is listed already", severity="warning")
            return
        self.query_one(".pairs-rows").mount(PairRow(self.options, free[0], self.special.default, self.special.integer))
        self.call_after_refresh(self.refresh_notes)

    @on(Button.Pressed, ".pair-remove")
    def remove_row(self, event):
        event.stop()
        event.button.parent.remove()
        self.call_after_refresh(self.refresh_notes)

    @on(Select.Changed)
    @on(Input.Changed)
    def _changed(self, event):
        event.stop()
        self.refresh_notes()

    def refresh_notes(self):
        pairs = {}
        for row in self.rows():
            try:
                key, number = row.pair()
            except ValueError:
                row.query_one(".pair-about", Static).update("[red]a number[/red]")
                continue
            pairs[key] = number
            row.query_one(".pair-about", Static).update(self.special.about(key, number) if self.special.about else "")
        total = self.query(".pairs-total")
        if total:
            total.first().update(self.special.total(pairs) if self.special.total else "")


class ListRow(Horizontal):
    DEFAULT_CSS = """
    ListRow { height: auto; }
    ListRow Select { width: 44; }
    ListRow Button { min-width: 5; width: 5; }
    """

    def __init__(self, options, value):
        super().__init__()
        self.options, self.selected = options, value

    def compose(self) -> ComposeResult:
        options = list(self.options)
        if self.selected not in [value for value, _ in options]:
            options.insert(0, (self.selected, "%s [red](unknown)[/red]" % self.selected))
        yield Select([(label, value) for value, label in options], value=self.selected, allow_blank=False)
        yield Button("×", classes="list-remove", tooltip="Remove this item")

    def item(self):
        return self.query_one(Select).value


class ListEditor(Vertical):
    """A PoolStringArray / Array field as rows: each item picked from a list, with "+ Add" and "×"."""

    DEFAULT_CSS = """
    ListEditor { height: auto; }
    ListEditor .list-rows { height: auto; }
    ListEditor .list-bottom { height: auto; }
    """

    def __init__(self, special, value):
        super().__init__()
        self.special = special
        self.start = list(value) if isinstance(value, (list, tuple)) else []
        self.options = list(special.multi or [])
        self.allow_duplicates = bool(getattr(special, "allow_duplicates", False))

    def compose(self) -> ComposeResult:
        with Vertical(classes="list-rows"):
            for item in self.start:
                yield ListRow(self.options, str(item))
        with Horizontal(classes="list-bottom"):
            yield Button("+ Add", classes="list-add")

    def rows(self):
        return list(self.query(ListRow))

    def value(self):
        out = []
        for row in self.rows():
            item = row.item()
            if not self.allow_duplicates and item in out:
                raise ValueError("%s is listed twice" % item)
            out.append(item)
        return out

    def _notify_form(self):
        for ancestor in self.ancestors:
            if isinstance(ancestor, Form):
                ancestor._refresh_title()
                break

    @on(Button.Pressed, ".list-add")
    def add_row(self, event=None):
        if event is not None:
            event.stop()
        if not self.options:
            self.app.notify("Nothing to add", severity="warning")
            return
        if self.allow_duplicates:
            choice = self.options[0][0]
        else:
            used = {row.query_one(Select).value for row in self.rows()}
            free = [value for value, _ in self.options if value not in used]
            if not free:
                self.app.notify("Every one is listed already", severity="warning")
                return
            choice = free[0]
        self.query_one(".list-rows").mount(ListRow(self.options, choice))
        self.call_after_refresh(self._notify_form)

    @on(Button.Pressed, ".list-remove")
    def remove_row(self, event):
        event.stop()
        event.button.parent.remove()
        self.call_after_refresh(self._notify_form)

    @on(Select.Changed)
    def _changed(self, event):
        event.stop()
        self._notify_form()


class RosterEntryScreen(ModalScreen):
    """Edits one FactionTemplate.roster entry: archetype, variant, share, job, add/remove parts, behavior overrides."""

    DEFAULT_CSS = """
    RosterEntryScreen { align: center middle; }
    RosterEntryScreen > Vertical { width: 92; max-width: 96%; height: 90%; border: thick $accent; background: $surface; padding: 1 2; }
    RosterEntryScreen #re-scroll { height: 1fr; }
    RosterEntryScreen Label { margin-top: 1; }
    RosterEntryScreen #re-buttons { height: auto; margin-top: 1; }
    RosterEntryScreen #re-buttons Button { margin-right: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Cancel")]

    def __init__(self, entry, meta):
        super().__init__()
        self.entry = dict(entry) if isinstance(entry, dict) else {}
        self.meta = meta or {}

    def compose(self) -> ComposeResult:
        archetypes = self.meta.get("archetypes") or []
        parts = self.meta.get("parts") or []
        ranges = self.meta.get("ranges") or {}
        arch_val = str(self.entry.get("archetype") or (archetypes[0][0] if archetypes else ""))
        arch_opts = list(archetypes)
        if arch_val and arch_val not in [k for k, _ in arch_opts]:
            arch_opts.insert(0, (arch_val, arch_val))
        job_val = str(self.entry.get("job") or "")
        add_sp = Special(multi=parts, allow_duplicates=True)
        rem_sp = Special(multi=parts, allow_duplicates=True)
        beh_sp = Special(pairs=[(g, g) for g in sorted(ranges)], default=0.5,
                         about=lambda k, _v: "%s .. %s" % tuple(ranges[k][:2]) if k in ranges else "")
        with Vertical():
            yield Static("[b]Roster Entry[/b]  [dim](empty variant/job/parts/behavior are omitted on save)[/dim]")
            with VerticalScroll(id="re-scroll"):
                yield Label("Archetype")
                yield Select([(label, val) for val, label in arch_opts], value=arch_val, allow_blank=False, id="re-archetype")
                yield Label("Variant name (optional)")
                yield Input(value=str(self.entry.get("variant") or ""), placeholder="e.g. stealth, lancer, defender", id="re-variant")
                yield Label("Share")
                yield Input(value=str(self.entry.get("share", 0.2)), type="number", id="re-share")
                yield Label("Job (optional)")
                yield Select([(label, val) for val, label in ROSTER_JOBS], value=job_val if job_val in [v for v, _ in ROSTER_JOBS] else "",
                             allow_blank=False, id="re-job")
                yield Label("Add parts (duplicates allowed)")
                yield ListEditor(add_sp, list(self.entry.get("add_parts") or []))
                yield Label("Remove parts (duplicates allowed)")
                yield ListEditor(rem_sp, list(self.entry.get("remove_parts") or []))
                yield Label("Behavior gene overrides")
                yield PairsEditor(beh_sp, dict(self.entry.get("behavior") or {}))
            with Horizontal(id="re-buttons"):
                yield Button("Save Entry", variant="primary", id="re-ok")
                yield Button("Cancel", id="re-cancel")

    @on(Button.Pressed, "#re-ok")
    def _done(self, _event=None):
        try:
            share = float(self.query_one("#re-share", Input).value or 0.0)
        except ValueError:
            self.app.notify("Share must be a number", severity="error")
            return
        editors = list(self.query(ListEditor))
        add_parts = editors[0].value() if len(editors) > 0 else []
        rem_parts = editors[1].value() if len(editors) > 1 else []
        try:
            behavior = self.query_one(PairsEditor).value()
        except ValueError as error:
            self.app.notify("Behavior: %s" % error, severity="error")
            return
        out = {
            "archetype": self.query_one("#re-archetype", Select).value,
            "share": share,
        }
        variant = self.query_one("#re-variant", Input).value.strip()
        if variant:
            out["variant"] = variant
        job = self.query_one("#re-job", Select).value
        if job:
            out["job"] = job
        if add_parts:
            out["add_parts"] = add_parts
        if rem_parts:
            out["remove_parts"] = rem_parts
        if behavior:
            out["behavior"] = behavior
        self.dismiss(out)

    @on(Button.Pressed, "#re-cancel")
    def action_cancel(self):
        self.dismiss(None)


class RosterEditor(Vertical):
    """Structured editor for FactionTemplate.roster: DataTable + Add/Edit/Duplicate/Remove buttons."""

    DEFAULT_CSS = """
    RosterEditor { height: auto; }
    RosterEditor .roster-table { height: auto; max-height: 14; }
    RosterEditor .roster-buttons { height: auto; margin-top: 1; }
    RosterEditor .roster-buttons Button { min-width: 10; margin-right: 1; }
    """

    def __init__(self, special, value):
        super().__init__()
        self.special = special
        self.meta = dict(special.roster or {})
        self.entries = [copy.deepcopy(e) for e in (value if isinstance(value, (list, tuple)) else []) if isinstance(e, dict)]

    def compose(self) -> ComposeResult:
        table = DataTable(classes="roster-table", cursor_type="row", zebra_stripes=True)
        table.add_columns("Archetype", "Variant", "Share", "Job", "Parts", "Behavior")
        yield table
        with Horizontal(classes="roster-buttons"):
            yield Button("+ Add", classes="roster-add")
            yield Button("Edit", classes="roster-edit")
            yield Button("Duplicate", classes="roster-dup")
            yield Button("Remove", classes="roster-remove")

    def on_mount(self):
        self._refresh_table()

    def _refresh_table(self, select_row=None):
        table = self.query_one(DataTable)
        table.clear()
        for idx, entry in enumerate(self.entries):
            adds = len(entry.get("add_parts") or [])
            rems = len(entry.get("remove_parts") or [])
            parts_txt = ("+%d/-%d" % (adds, rems)) if (adds or rems) else "-"
            beh_txt = ",".join(sorted((entry.get("behavior") or {}).keys())) or "-"
            table.add_row(str(entry.get("archetype", "?")), str(entry.get("variant", "") or "-"),
                          "%.2g" % float(entry.get("share", 0.0)), str(entry.get("job", "") or "-"),
                          parts_txt, beh_txt, key=str(idx))
        if select_row is not None and 0 <= select_row < len(self.entries):
            table.move_cursor(row=select_row)

    def _notify_form(self):
        for ancestor in self.ancestors:
            if isinstance(ancestor, Form):
                ancestor.apply_when()
                break

    def value(self):
        return [copy.deepcopy(e) for e in self.entries]

    @on(DataTable.RowSelected)
    def _row_selected(self, event):
        event.stop()
        self._edit_index(event.cursor_row)

    def _edit_index(self, idx):
        if not (0 <= idx < len(self.entries)):
            return

        def saved(entry):
            if entry is None:
                return
            self.entries[idx] = entry
            self._refresh_table(idx)
            self._notify_form()
        self.app.push_screen(RosterEntryScreen(self.entries[idx], self.meta), saved)

    @on(Button.Pressed, ".roster-add")
    def _add(self, event):
        event.stop()

        def saved(entry):
            if entry is None:
                return
            self.entries.append(entry)
            self._refresh_table(len(self.entries) - 1)
            self._notify_form()
        self.app.push_screen(RosterEntryScreen({}, self.meta), saved)

    @on(Button.Pressed, ".roster-edit")
    def _edit(self, event):
        event.stop()
        table = self.query_one(DataTable)
        if table.cursor_row is not None:
            self._edit_index(table.cursor_row)

    @on(Button.Pressed, ".roster-dup")
    def _dup(self, event):
        event.stop()
        table = self.query_one(DataTable)
        idx = table.cursor_row
        if idx is None or not (0 <= idx < len(self.entries)):
            return
        copy = dict(self.entries[idx])
        if "add_parts" in copy:
            copy["add_parts"] = list(copy["add_parts"])
        if "remove_parts" in copy:
            copy["remove_parts"] = list(copy["remove_parts"])
        if "behavior" in copy:
            copy["behavior"] = dict(copy["behavior"])
        self.entries.insert(idx + 1, copy)
        self._refresh_table(idx + 1)
        self._notify_form()

    @on(Button.Pressed, ".roster-remove")
    def _remove(self, event):
        event.stop()
        table = self.query_one(DataTable)
        idx = table.cursor_row
        if idx is None or not (0 <= idx < len(self.entries)):
            return
        self.entries.pop(idx)
        self._refresh_table(min(idx, len(self.entries) - 1))
        self._notify_form()


def applies(value, rule):
    """Whether a SHOWN_WHEN rule holds for the other field's value: [values], or {"not": [values]}."""
    if isinstance(rule, dict):
        return value not in rule.get("not", [])
    return value in rule


class FieldEditor(Vertical):
    """One field of a data file or scene node: its name, type and comment, and an editor fit for
    its type (or a Special one), with a notice if the game does not read it yet."""

    DEFAULT_CSS = """
    FieldEditor { height: auto; margin: 0 0 1 0; }
    FieldEditor .field-name { text-style: bold; }
    FieldEditor .field-about { color: $text-muted; }
    FieldEditor .field-readonly { color: $text-muted; padding: 0 1; }
    FieldEditor TextArea { height: 8; }
    FieldEditor .color-row { height: auto; }
    FieldEditor .color-row Input { width: 1fr; }
    FieldEditor .swatch { width: 8; height: 3; }
    FieldEditor .not-in-game { color: $warning; }
    """

    def __init__(self, field, value, special=None, notice=""):
        super().__init__()
        self.field, self.original = field, value
        self.special, self.notice = special, notice
        self.editor = None

    def compose(self) -> ComposeResult:
        field, value = self.field, self.original
        yield Label("%s  [dim]%s[/dim]" % (field["name"].replace("shader_param/", ""), self._type_label()), classes="field-name")
        if field.get("comment"):
            yield Label(escape(field["comment"]), classes="field-about")
        if self.notice:
            yield Label("%s: %s" % (data.NOT_IN_GAME_TITLE, escape(self.notice)), classes="not-in-game")
        kind = field["type"]
        hint = field.get("hint_name", "")
        special = self.special
        if special is not None and special.read_only:
            if special.display is not None:
                text = special.display(value)
            elif value is None or value == "" or value == {} or value == []:
                text = "(empty)"
            else:
                text = str(value)
            yield Static(escape(text), classes="field-readonly")
            return
        if special is not None and special.roster is not None and kind == "Array":
            self.editor = RosterEditor(special, value)
        elif special is not None and special.pairs is not None and kind == "Dictionary":
            self.editor = PairsEditor(special, value)
        elif special is not None and special.multi is not None and (kind == "Array" or kind == "PoolStringArray"):
            self.editor = ListEditor(special, value)
        elif special is not None and special.choices and kind == "Object":
            path = value.get("path", "") if isinstance(value, dict) else ""
            choices = list(special.choices)
            if path not in [c for c, _ in choices]:
                choices.insert(0, (path, "%s [red](unknown)[/red]" % path if path else "(none)"))
            self.editor = Select([(label, choice) for choice, label in choices], value=path, allow_blank=False)
        elif special is not None and special.choices and kind == "String":
            choices = list(special.choices)
            if value not in [c for c, _ in choices]:
                choices.insert(0, (value, "%s [red](unknown)[/red]" % value if value else "(none)"))
            self.editor = Select([(label, choice) for choice, label in choices], value=value, allow_blank=False)
        elif kind == "bool":
            self.editor = Switch(value=bool(value))
        elif hint == "enum" and kind in ("String", "int"):
            options = [option.split(":")[0] for option in field.get("hint_string", "").split(",") if option != ""]
            choices = [(option, option if kind == "String" else index) for index, option in enumerate(options)]
            self.editor = Select(choices, value=value if value in [c[1] for c in choices] else Select.NULL, allow_blank=False)
        elif kind in ("int", "float"):
            self.editor = Input(value=self._number_text(value), type="integer" if kind == "int" else "number")
        elif kind == "String":
            suggester = None
            if hint == "file":
                suggester = SuggestFromList(project_files(field.get("hint_string", "*").split(",")), case_sensitive=False)
            if hint == "multiline":
                self.editor = TextArea(str(value or ""))
            else:
                self.editor = Input(value=str(value or ""), suggester=suggester, placeholder="(empty)")
        elif kind in ("Color", "Vector3"):
            numbers = (value or {}).get("v", [1, 1, 1, 1] if kind == "Color" else [0, 0, 0])
            self.editor = Input(value=", ".join(self._number_text(c) for c in numbers),
                                placeholder="r, g, b, a (0..1)" if kind == "Color" else "x, y, z")
        elif kind == "Object":
            patterns = RESOURCE_FILES.get(field.get("hint_string", ""), ("*.tres", "*.tscn"))
            path = value.get("path", "") if isinstance(value, dict) else ""
            self.editor = Input(value=path, suggester=SuggestFromList(project_files(patterns), case_sensitive=False),
                                placeholder="(none) a res:// path to a %s" % (field.get("hint_string") or "resource"))
        elif kind in ("Array", "Dictionary") or kind.startswith("Pool"):
            self.editor = TextArea(json.dumps(value, indent=1), language="json")
        else:
            text = value.get("text", "") if isinstance(value, dict) else json.dumps(value)
            self.editor = Input(value=text, placeholder="Godot text, e.g. Vector2( 0, 0 )")
        if kind == "Color":
            with Horizontal(classes="color-row"):
                yield self.editor
                yield Static("", classes="swatch")
        else:
            yield self.editor

    def on_mount(self):
        self._paint_swatch()

    @on(Input.Changed)
    def _color_changed(self, _event):
        self._paint_swatch()

    def _paint_swatch(self):
        if self.field["type"] != "Color":
            return
        try:
            r, g, b = self._numbers(4)[:3]
            self.query_one(".swatch", Static).styles.background = "rgb(%d,%d,%d)" % (r * 255, g * 255, b * 255)
        except (ValueError, IndexError):
            pass

    def _type_label(self):
        hint = self.field.get("hint_string", "")
        return self.field["type"] + (" " + hint if hint and self.field["type"] == "Object" else "")

    @staticmethod
    def _number_text(value):
        return repr(value) if isinstance(value, float) else str(value if value is not None else 0)

    def _numbers(self, count):
        parts = [float(part) for part in self.editor.value.replace("(", " ").replace(")", " ").split(",") if part.strip()]
        if count == 4 and len(parts) == 3:
            parts.append(1.0)
        if len(parts) != count:
            raise ValueError("%s is %s" % (self.field["name"], "r, g, b, a" if count == 4 else "x, y, z"))
        return parts

    def value(self):
        """The edited value, encoded the way the bridge reads it; ValueError when it does not parse."""
        if self.editor is None:
            return self.original
        kind, editor = self.field["type"], self.editor
        if isinstance(editor, RosterEditor):
            return editor.value()
        if isinstance(editor, PairsEditor):
            return editor.value()
        if isinstance(editor, ListEditor):
            return editor.value()
        if kind == "Object" and isinstance(editor, Select):
            return {"$": "Resource", "path": editor.value} if editor.value else None
        if kind == "bool":
            return bool(editor.value)
        if isinstance(editor, Select):
            return editor.value
        if kind == "int":
            return int(editor.value or 0)
        if kind == "float":
            return float(editor.value or 0)
        if kind == "String":
            return editor.text if isinstance(editor, TextArea) else editor.value
        if kind == "Color":
            return {"$": "Color", "v": self._numbers(4)}
        if kind == "Vector3":
            return {"$": "Vector3", "v": self._numbers(3)}
        if kind == "Object":
            path = editor.value.strip()
            if path and not os.path.exists(file_path(path)):
                raise ValueError("no file %s" % path)
            return {"$": "Resource", "path": path} if path else None
        if isinstance(editor, TextArea):
            try:
                return json.loads(editor.text)
            except ValueError as error:
                raise ValueError("not JSON: %s" % error)
        if isinstance(self.original, dict) and "$" in self.original:
            return {"$": self.original["$"], "text": editor.value}
        return json.loads(editor.value)

    def current(self):
        """value(), or the value as loaded while the editor does not parse (or a list has no pick yet, as it mounts)."""
        if isinstance(self.editor, Select) and type(self.editor.value).__name__ == "NoSelection":
            return self.original.get("path", "") if isinstance(self.original, dict) and self.field["type"] == "String" else self.original
        try:
            return self.value()
        except Exception:  # Does not parse, or is still being built
            return self.original

    def encoded(self):
        """value() as sent to the bridge: whole counts marked int, since JSON numbers reach Godot as floats."""
        value = self.value()
        if isinstance(self.editor, PairsEditor) and self.editor.special.integer:
            return {key: {"$": "int", "v": number} for key, number in value.items()}
        return value

    def changed(self):
        if self.editor is None or (self.special is not None and self.special.read_only):
            return False
        value = self.value()
        if self.field["type"] == "Object":
            before = self.original.get("path", "") if isinstance(self.original, dict) else ""
            return (value or {}).get("path", "") != before
        if self.field["type"] in ("Color", "Vector3") and isinstance(self.original, dict):
            return value["v"] != [float(c) for c in self.original.get("v", [])]
        return not same(value, self.original)


class Form(Vertical):
    """A title, a status line (the rules' verdict on the last save) and fields."""

    DEFAULT_CSS = """
    Form .form-title, Form .form-status { height: auto; min-height: 1; }
    """

    def __init__(self, hint, **kwargs):
        super().__init__(**kwargs)
        self.hint, self._base_title, self.fields = hint, hint, []

    def compose(self) -> ComposeResult:
        yield Static(self.hint, classes="form-title")
        yield Static("", classes="form-status")
        yield VerticalScroll(classes="form-fields")

    def is_dirty(self):
        for editor in self.fields:
            if not editor.display or editor.editor is None or not editor.editor.is_mounted:
                continue
            try:
                if editor.changed():
                    return True
            except ValueError:
                return True
        return False

    def _refresh_title(self):
        suffix = "  [yellow](unsaved)[/yellow]" if self.is_dirty() else ""
        self.query_one(".form-title", Static).update(self._base_title + suffix)

    def title(self, text):
        self._base_title = text
        self._refresh_title()

    def show(self, title, fields, values, script=""):
        """`script`: the file's or node's script, for its special editors and not-in-game notices."""
        scroll = self.query_one(".form-fields", VerticalScroll)
        scroll.remove_children()
        specials = self.app.specials(script, values) if hasattr(self.app, "specials") else {}
        active = [f for f in fields if not data.not_in_game(script, f["name"])]
        inactive = [f for f in fields if data.not_in_game(script, f["name"])]
        ordered = active + inactive
        self.fields = [FieldEditor(field, values.get(field["name"], field.get("default")), specials.get(field["name"]),
                                   data.not_in_game(script, field["name"])) for field in ordered]
        scroll.mount_all(self.fields)
        self.title(title)
        self.result(None)
        self.call_after_refresh(self.apply_when)

    def apply_when(self):
        """Hides the fields that do not apply with the others' values (the script's SHOWN_WHEN); the
        game does not read them then either."""
        ruled = [editor for editor in self.fields if editor.field.get("when") and editor.editor is not None]
        others = {other for editor in ruled for other in editor.field["when"]}
        values = {editor.field["name"]: editor.current() for editor in self.fields if editor.field["name"] in others}
        for editor in ruled:
            editor.display = all(applies(values.get(other), rule) for other, rule in editor.field["when"].items())
        self._refresh_title()

    def on_input_changed(self, _event):
        self.apply_when()

    def on_select_changed(self, _event):
        self.apply_when()

    def on_switch_changed(self, _event):
        self.apply_when()

    def on_text_area_changed(self, _event):
        self._refresh_title()

    def clear(self, title):
        self.query_one(".form-fields", VerticalScroll).remove_children()
        self.fields = []
        self.title(title)
        self.result(None)

    def changes(self):
        """{field: value} of the fields changed; ValueError if one does not parse. A hidden field's
        edit is dropped: it does not apply."""
        return {editor.field["name"]: editor.encoded() for editor in self.fields if editor.display and editor.changed()}

    def result(self, result):
        status = self.query_one(".form-status", Static)
        if result is None:
            status.update("")
        elif result["problems"]:
            status.update("[red]Saved, but the rules find:[/red]\n" + "\n".join("- %s" % escape(p["problem"]) for p in result["problems"])
                          + "\n[dim]ctrl+u puts the file back as it was before this save.[/dim]")
        else:
            status.update("[green]Saved; every rule holds.[/green]")


# --- Dialogs --------------------------------------------------------------------------------------

class AskScreen(ModalScreen):
    """A task's questions as a form; dismisses with the answers, or None."""

    DEFAULT_CSS = """
    AskScreen { align: center middle; }
    AskScreen > Vertical { width: 90; max-width: 95%; height: auto; max-height: 90%; border: thick $accent; background: $surface; padding: 1 2; }
    AskScreen Label { margin-top: 1; }
    AskScreen #ask-buttons { height: auto; margin-top: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Cancel")]

    def __init__(self, task, values):
        super().__init__()
        self.task_, self.values = task, values
        self.widgets = {}
        self.typed = {}  # File questions' typed paths, which win over the list

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Static("[b]%s[/b]\n%s" % (self.task_.title, self.task_.about))
            with VerticalScroll():
                for ask in self.task_.asks:
                    yield Label(ask.label)
                    current = str(self.values.get(ask.key, ask.default))
                    if ask.kind in ("choice", "flag", "file"):
                        options = [option for option in ask.options() if option != tasks.TYPE_A_PATH]
                        if current and current not in options:
                            options.insert(0, current)
                        widget = Select([(option, option) for option in options], value=current if current in options else Select.NULL,
                                        allow_blank=ask.optional or not options)
                    else:
                        widget = Input(value=current, type={"int": "integer", "float": "number"}.get(ask.kind, "text"))
                    self.widgets[ask.key] = widget
                    yield widget
                    if ask.kind == "file":  # Any file, not only those the list finds
                        typed = Input(placeholder="or type a path (from the project folder)", id="typed-" + ask.key)
                        self.typed[ask.key] = typed
                        yield typed
            with Horizontal(id="ask-buttons"):
                yield Button("Run", variant="primary", id="run")
                yield Button("Cancel", id="cancel")

    @on(Input.Submitted)
    @on(Button.Pressed, "#run")
    def _run(self):
        answers = {}
        for key, widget in self.widgets.items():
            value = widget.value
            answers[key] = "" if value is Select.NULL or value is Select.BLANK or value is None else str(value)
            if key in self.typed and self.typed[key].value.strip():
                answers[key] = self.typed[key].value.strip()
        wrong = tasks.invalid(self.task_, answers)
        if wrong:
            self.app.notify("\n".join(wrong), severity="error")
            return
        self.dismiss(answers)

    @on(Button.Pressed, "#cancel")
    def action_cancel(self):
        self.dismiss(None)


class NameScreen(ModalScreen):
    """Asks for one line (a new file's or node's name); dismisses with it, or None."""

    DEFAULT_CSS = """
    NameScreen { align: center middle; }
    NameScreen > Vertical { width: 70; max-width: 95%; height: auto; border: thick $accent; background: $surface; padding: 1 2; }
    NameScreen #name-buttons { height: auto; margin-top: 1; }
    NameScreen #name-buttons Button { margin-right: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Cancel")]

    def __init__(self, title, placeholder="lower_case_name"):
        super().__init__()
        self.title_, self.placeholder = title, placeholder

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label(self.title_)
            yield Input(placeholder=self.placeholder)
            with Horizontal(id="name-buttons"):
                yield Button("OK", variant="primary", id="name-ok")
                yield Button("Cancel", id="name-cancel")

    @on(Input.Submitted)
    @on(Button.Pressed, "#name-ok")
    def _done(self, _event=None):
        self.dismiss(self.query_one(Input).value.strip() or None)

    @on(Button.Pressed, "#name-cancel")
    def action_cancel(self):
        self.dismiss(None)


class MarkerCreateScreen(ModalScreen):
    """Creates a haven or beacon with an optional preset/kind and faction.
    The name Input is focused on mount so typing a name and pressing Enter works immediately.
    Dismisses with {"name", "preset", "faction"}, or None."""

    DEFAULT_CSS = """
    MarkerCreateScreen { align: center middle; }
    MarkerCreateScreen > Vertical { width: 76; max-width: 95%; height: auto; border: thick $accent; background: $surface; padding: 1 2; }
    MarkerCreateScreen Label { margin-top: 1; }
    MarkerCreateScreen #marker-buttons { height: auto; margin-top: 1; }
    MarkerCreateScreen #marker-buttons Button { margin-right: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Cancel")]

    def __init__(self, title, preset_label, presets, default_preset, factions=None, placeholder="CamelCaseName", hide_faction_for=()):
        super().__init__()
        self.title_ = title
        self.preset_label = preset_label
        self.presets = presets  # [(key, label, values)]
        self.default_preset = default_preset
        self.factions = list(factions or [])  # [(id, display_name)]
        self.placeholder = placeholder
        self.hide_faction_for = tuple(hide_faction_for)

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Static("[b]%s[/b]" % self.title_)
            yield Label("Node name (CamelCase)")
            yield Input(placeholder=self.placeholder, id="marker-name")
            yield Label(self.preset_label)
            yield Select([(label, key) for key, label, _ in self.presets], value=self.default_preset, allow_blank=False, id="marker-preset")
            yield Label("Faction (optional)", id="marker-faction-label")
            yield Select([("(none / neutral)", "")] + [(label, fid) for fid, label in self.factions], value="", allow_blank=False, id="marker-faction")
            with Horizontal(id="marker-buttons"):
                yield Button("Create", variant="primary", id="marker-ok")
                yield Button("Cancel", id="marker-cancel")

    def _sync_faction_visibility(self):
        preset = self.query_one("#marker-preset", Select).value
        show = preset not in self.hide_faction_for
        self.query_one("#marker-faction-label", Label).display = show
        self.query_one("#marker-faction", Select).display = show

    @on(Select.Changed, "#marker-preset")
    def _preset_changed(self, _event):
        self._sync_faction_visibility()

    def on_mount(self):
        self._sync_faction_visibility()
        self.query_one("#marker-name", Input).focus()

    @on(Input.Submitted)
    @on(Button.Pressed, "#marker-ok")
    def _done(self, _event=None):
        name = self.query_one("#marker-name", Input).value.strip()
        if not name:
            self.dismiss(None)
            return
        preset = self.query_one("#marker-preset", Select).value
        faction = self.query_one("#marker-faction", Select).value
        self.dismiss({"name": name, "preset": preset, "faction": faction})

    @on(Button.Pressed, "#marker-cancel")
    def action_cancel(self):
        self.dismiss(None)


class BodyScreen(ModalScreen):
    """A new body for a sector, named by the rules (SectorNames): its kind and the body it is made
    like (a copy of its scene), a moon's planet, a belt's word; or a shared prefab placed as it is.
    Dismisses with {"kind", "from", "of", "word"} or {"kind": "prefab", "from", "name"}, or None."""

    DEFAULT_CSS = """
    BodyScreen { align: center middle; }
    BodyScreen > Vertical { width: 96; max-width: 95%; height: auto; border: thick $accent; background: $surface; padding: 1 2; }
    BodyScreen Label { margin-top: 1; }
    BodyScreen #body-buttons { height: auto; margin-top: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Cancel")]
    KINDS = [("A new star", "star"), ("A new planet", "planet"), ("A new moon", "moon"), ("A new belt", "belt"), ("A shared prefab", "prefab")]
    RULE = {"star": "Named star_<sector>, then star_<sector>_b, c ...: the next free one.",
            "planet": "Named planet_<sector>_<letter>: the next free letter.",
            "moon": "Named moon_<sector>_<its planet's letter><number>: the planet's next moon.",
            "belt": "Named belt_<sector>_<word>: give the word (lower_snake_case).",
            "prefab": "Placed as it is (no copy); its node is named after it."}

    def __init__(self, title, planets, bodies, prefabs):
        super().__init__()
        self.title_, self.planets, self.bodies, self.prefabs = title, planets, bodies, prefabs

    def _sources(self, kind):
        if kind == "prefab":
            return self.prefabs
        if kind == "star":
            return [path for path, star in self.bodies if star]
        others = [path for path, star in self.bodies if not star]
        return sorted(others, key=lambda path: (not os.path.basename(path).startswith(kind + "_"), path))  # Its kind first

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label(self.title_)
            yield Select(self.KINDS, id="body-kind", allow_blank=False, value="planet")
            yield Label("Made like (a copy of its scene, to change in the Godot editor)", id="body-from-label")
            yield Select([], id="body-from", allow_blank=True)
            yield Label("Its planet", id="body-of-label")
            yield Select([("Planet " + letter.upper(), letter) for letter in self.planets], id="body-of", allow_blank=not self.planets,
                         value=self.planets[0] if self.planets else Select.NULL)
            yield Label("Its word", id="body-word-label")
            yield Input(placeholder="deep", id="body-word")
            yield Static("", id="body-rule")
            with Horizontal(id="body-buttons"):
                yield Button("Make", id="body-ok", variant="primary")
                yield Button("Cancel", id="body-cancel")

    def on_mount(self):
        self._kind_shown("planet")

    @on(Select.Changed, "#body-kind")
    def _kind_changed(self, event):
        if event.value is not Select.NULL and event.value is not Select.BLANK:
            self._kind_shown(event.value)

    def _kind_shown(self, kind):
        sources = self._sources(kind)
        chooser = self.query_one("#body-from", Select)
        chooser.set_options([(path.replace("res://scenes/", ""), path) for path in sources])
        if sources:
            chooser.value = sources[0]
        for widget in ("#body-of-label", "#body-of"):
            self.query_one(widget).display = kind == "moon"
        for widget in ("#body-word-label", "#body-word"):
            self.query_one(widget).display = kind in ("belt", "prefab")
        self.query_one("#body-word-label", Label).update("Its node name" if kind == "prefab" else "Its word")
        if kind == "prefab" and sources:
            self.query_one("#body-word", Input).value = title_of(sources[0])
        self.query_one("#body-rule", Static).update("[dim]%s[/dim]" % self.RULE[kind])

    @on(Button.Pressed, "#body-ok")
    @on(Input.Submitted, "#body-word")
    def _done(self, _event):
        kind = self.query_one("#body-kind", Select).value
        source = self.query_one("#body-from", Select).value
        if source is Select.NULL or source is Select.BLANK or source is None:
            self.notify("Nothing to make it like", severity="warning")
            return
        word = self.query_one("#body-word", Input).value.strip()
        if kind == "prefab":
            self.dismiss({"kind": kind, "from": source, "name": word or title_of(source)})
            return
        of = self.query_one("#body-of", Select).value
        if kind == "moon" and (of is Select.NULL or of is Select.BLANK or of is None):
            self.notify("A moon needs a planet: make one first", severity="warning")
            return
        self.dismiss({"kind": kind, "from": source, "of": of if kind == "moon" else "", "word": word if kind == "belt" else ""})

    @on(Button.Pressed, "#body-cancel")
    def action_cancel(self, _event=None):
        self.dismiss(None)


class ConfirmScreen(ModalScreen):
    """A yes/no question; dismisses with True or False."""

    DEFAULT_CSS = """
    ConfirmScreen { align: center middle; }
    ConfirmScreen > Vertical { width: 70; max-width: 95%; height: auto; border: thick $warning; background: $surface; padding: 1 2; }
    ConfirmScreen Horizontal { height: auto; margin-top: 1; }
    """
    BINDINGS = [Binding("escape,n", "no", "No"), Binding("y", "yes", "Yes")]

    def __init__(self, question):
        super().__init__()
        self.question = question

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label(self.question)
            with Horizontal():
                yield Button("Yes (y)", variant="error", id="yes")
                yield Button("No", id="no")

    @on(Button.Pressed, "#yes")
    def action_yes(self):
        self.dismiss(True)

    @on(Button.Pressed, "#no")
    def action_no(self):
        self.dismiss(False)


class ChangesScreen(ModalScreen):
    """Every change since the last commit (changes.py): a file's diff below the list, a tick per file
    (space; all ticked at first, the house rule), a message line that commits the ticked ones
    (nothing is pushed), and Put back for the picked file. Files outside the usual places are marked.
    Dismisses with the commit's line, or None."""

    DEFAULT_CSS = """
    ChangesScreen { align: center middle; }
    ChangesScreen > Vertical { width: 95%; height: 95%; border: thick $accent; background: $surface; padding: 0 1; }
    ChangesScreen #change-list { height: 12; }
    ChangesScreen #change-diff { height: 1fr; border: round $panel; }
    ChangesScreen #change-buttons { height: auto; }
    ChangesScreen #change-buttons Button { margin-right: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Close"), Binding("space", "tick", "Tick / untick"),
                Binding("a", "toggle_all", "Tick / untick all")]

    def __init__(self, git=changes):
        super().__init__()
        self.git, self.files = git, []
        self.unticked = set()  # Paths left out of the commit

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label("[b]Changes since the last commit[/b] (the ticked files are committed together; space ticks or "
                        "unticks; [yellow]![/yellow] marks a file outside the usual folders; nothing is pushed)", id="change-title")
            table = DataTable(id="change-list", cursor_type="row", zebra_stripes=True)
            table.add_columns("", "", "File")
            yield table
            with VerticalScroll(id="change-diff"):
                yield Static("", id="change-text")
            yield Input(placeholder="What changed, for the commit message", id="change-message")
            with Horizontal(id="change-buttons"):
                yield Button("Commit ticked", id="change-commit", variant="primary")
                yield Button("Put back this file", id="change-put-back", variant="warning")
                yield Button("Close", id="change-close")

    def on_mount(self):
        self._list()

    def _list(self):
        table = self.query_one("#change-list", DataTable)
        table.clear()
        try:
            self.files = self.git.status()
        except RuntimeError as error:
            self.query_one("#change-text", Static).update("[red]%s[/red]" % escape(str(error)))
            return
        self.unticked &= {path for _, path in self.files}
        for index, (word, path) in enumerate(self.files):
            table.add_row(self._tick(path), word, ("[yellow]! %s[/yellow]" % escape(path)) if changes.unusual(path) else escape(path),
                          key=str(index))
        if not self.files:
            self.query_one("#change-text", Static).update("Nothing changed since the last commit.")
        else:
            self._show(0)
        self._update_commit_button()

    def _update_commit_button(self):
        button = self.query_one("#change-commit", Button)
        if not self.files:
            button.label = "Commit ticked"
            return
        ticked = sum(1 for _, path in self.files if path not in self.unticked)
        button.label = "Commit ticked (%d/%d)" % (ticked, len(self.files))

    def _tick(self, path):
        return "[ ]" if path in self.unticked else "[x]"

    def _current(self):
        table = self.query_one("#change-list", DataTable)
        return table.cursor_row if self.files and 0 <= table.cursor_row < len(self.files) else None

    def check_action(self, action, parameters):
        if action in ("tick", "toggle_all") and isinstance(self.focused, Input):
            return False  # Typing in the commit message is typing
        return True

    def action_tick(self):
        index = self._current()
        if index is None:
            return
        path = self.files[index][1]
        self.unticked.symmetric_difference_update({path})
        table = self.query_one("#change-list", DataTable)
        table.update_cell_at(Coordinate(index, 0), self._tick(path))
        self._update_commit_button()

    def action_toggle_all(self):
        if not self.files:
            return
        all_paths = {path for _, path in self.files}
        if len(self.unticked) == len(self.files):
            self.unticked.clear()
        else:
            self.unticked = set(all_paths)
        table = self.query_one("#change-list", DataTable)
        for index, (_, path) in enumerate(self.files):
            table.update_cell_at(Coordinate(index, 0), self._tick(path))
        self._update_commit_button()

    @on(Button.Pressed, "#change-put-back")
    def _put_back(self, _event=None):
        index = self._current()
        if index is None:
            return
        word, path = self.files[index]
        question = ("Put back %s as the last commit has it? This change is lost." if word != "new" else
                    "Remove %s? It is new: it goes for good.") % path

        def answered(yes):
            if not yes:
                return
            ok, words = self.git.put_back(path)
            self.app.notify(words, severity="information" if ok else "error")
            self._list()
        self.app.push_screen(ConfirmScreen(question), answered)

    @on(DataTable.RowHighlighted, "#change-list")
    def _picked(self, event):
        self._show(int(event.row_key.value))

    def _show(self, index):
        lines = []
        for line in self.git.diff(self.files[index][1]):
            text = escape(line)
            if line.startswith("+") and not line.startswith("+++"):
                text = "[green]%s[/green]" % text
            elif line.startswith("-") and not line.startswith("---"):
                text = "[red]%s[/red]" % text
            elif line.startswith("@@"):
                text = "[cyan]%s[/cyan]" % text
            lines.append(text)
        self.query_one("#change-text", Static).update("\n".join(lines))

    @on(Input.Submitted, "#change-message")
    @on(Button.Pressed, "#change-commit")
    def _commit(self, _event=None):
        if not self.files:
            self.app.notify("Nothing to commit", severity="warning")
            return
        picked = [path for _, path in self.files if path not in self.unticked]
        ok, words = self.git.commit(self.query_one("#change-message", Input).value, paths=picked if self.unticked else None)
        if not ok:
            self.app.notify(words, severity="error")
            return
        self.dismiss(words)

    @on(Button.Pressed, "#change-close")
    def action_cancel(self):
        self.dismiss(None)


ECONOMY_VIEWS = [("market", "Market", "m"), ("routes", "Routes", "r"), ("ships", "Hulls", "h"),
                 ("activities", "Activities", "a"), ("problems", "Problems", "p"), ("scope", "Scope", "o")]


class EconomyScreen(ModalScreen):
    """One sector's economy (economy.py, the bridge's economy command): its market, trade routes
    timed for a ship, every hull's trading, its problems, and the 0.x scope. Dismisses with
    {"ship": the ship picked, "node": the haven to open in World (enter on a haven, route or problem) or None}."""

    DEFAULT_CSS = """
    EconomyScreen { align: center middle; }
    EconomyScreen > Vertical { width: 95%; height: 95%; border: thick $accent; background: $surface; padding: 0 1; }
    EconomyScreen #economy-buttons { height: auto; }
    EconomyScreen #economy-buttons Button { min-width: 10; margin-right: 1; }
    EconomyScreen #economy-table { height: 1fr; }
    EconomyScreen #economy-detail { height: auto; max-height: 8; }
    """
    BINDINGS = [Binding("escape", "cancel", "Close")] + [Binding(key, "view('%s')" % view, title) for view, title, key in ECONOMY_VIEWS] + [
        Binding("left_square_bracket", "ship(-1)", "Ship before"), Binding("right_square_bracket", "ship(1)", "Next ship")]

    def __init__(self, view, ship_id=""):
        super().__init__()
        self.economy, self.kind, self.rows = view, "problems" if any(p["hard"] for p in view.get("problems", [])) else "routes", []
        self.ship = economy.ship(view, ship_id)

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label("", id="economy-title")
            with Horizontal(id="economy-buttons"):
                for view, title, key in ECONOMY_VIEWS:
                    yield Button("%s (%s)" % (title, key), id="economy-" + view)
                yield Button("< Ship", id="economy-ship-before", tooltip="The ship routes are timed for ([)")
                yield Button("Ship >", id="economy-ship-next", tooltip="The ship routes are timed for (])")
                yield Button("Close", id="economy-close")
            yield DataTable(id="economy-table", cursor_type="row", zebra_stripes=True)
            yield Static("", id="economy-detail")

    def on_mount(self):
        self.action_view(self.kind)

    def action_view(self, kind):
        self.kind = kind
        self._show()

    def action_ship(self, step):
        ships = self.economy.get("ships", [])
        if ships and self.ship is not None:
            index = next((i for i, entry in enumerate(ships) if entry["id"] == self.ship["id"]), 0)
            self.ship = ships[(index + step) % len(ships)]
            self._show()

    @on(Button.Pressed, "#economy-buttons Button")
    def _button(self, event):
        name = event.button.id.replace("economy-", "")
        if name == "close":
            self.action_cancel()
        elif name.startswith("ship-"):
            self.action_ship(1 if name == "ship-next" else -1)
        else:
            self.action_view(name)

    def _show(self):
        for view, _title, _key in ECONOMY_VIEWS:
            self.query_one("#economy-" + view, Button).variant = "primary" if view == self.kind else "default"
        view, label = self.economy, economy.names(self.economy)
        problems = view.get("problems", [])
        hard = sum(1 for problem in problems if problem["hard"])
        flags = "[red]%d problem(s)[/red]" % hard if hard else "[green]no problems[/green]" if not problems else "[yellow]%d warning(s)[/yellow]" % len(problems)
        ship_text = "%s (hold %d, %.0f m/s)" % (self.ship["id"], self.ship["hold"], economy.top_speed(self.ship, view["drag"])) if self.ship else "no ships"
        self.query_one("#economy-title", Label).update(
            "[b]Economy of %s[/b]%s  ·  %s  ·  routes timed for %s  ·  [dim]a stranger's prices (standing 0) at even markups[/dim]" % (
                view["sector"], " (the evolution arena: its problems are warnings)" if view.get("practice") else "", flags, ship_text))
        table = self.query_one("#economy-table", DataTable)
        table.clear(columns=True)
        self.rows = []
        if self.kind == "market":
            goods, grid = economy.market_grid(view)
            table.add_columns("Haven", "Owner", *[label.get(good, good) for good in goods])
            for haven, cells in grid:
                table.add_row(haven["name"], haven["faction"] or "-", *[
                    ("%s / %s" % ("[b]%d[/b]" % sold if sold is not None else "-", paid if paid is not None else "-")) if sold is not None or paid is not None else ""
                    for sold, paid in cells])
                self.rows.append(haven)
        elif self.kind == "routes":
            table.add_columns("Commodity", "From", "WP", "To", "WP", "Margin", "Markups", "km", "Trip", "Load WP", "WP/h", "Flown by")
            for route, done in economy.ranked_routes(view, self.ship) if self.ship else []:
                margin = route["sale"] - route["buy"]
                colour = "green" if margin > 0 else "red"
                table.add_row(route["name"], route["from_name"], str(route["buy"]), route["to_name"], str(route["sale"]),
                              "[%s]%+d[/%s]" % (colour, margin, colour), "%+d..%+d" % (route["worst"], route["best"]), "%.1f" % route["km"],
                              economy.duration(done["total"]), str(done["load"]), "[%s]%+.0f[/%s]" % (colour, done["wp_hour"], colour),
                              ", ".join(route["factions"]) or "[dim]no NPC[/dim]")
                self.rows.append((route, done))
        elif self.kind == "ships":
            table.add_columns("Hull", "m/s", "Loaded m/s", "Hold", "Value WP", "Best route", "WP/h", "Earns its value in")
            for row in economy.ship_rows(view):
                route = row["route"]
                table.add_row(row["ship"]["id"], "%.0f" % row["speed"], "%.0f" % row["loaded_speed"], str(row["ship"]["hold"]),
                              str(row["ship"]["value"]), "%s, %s > %s" % (route["name"], route["from_name"], route["to_name"]) if route else "[dim]none pays[/dim]",
                              "%+.0f" % row["trip"]["wp_hour"] if row["trip"] else "-", economy.duration(row["hours"] * 3600.0))
                self.rows.append(row)
        elif self.kind == "activities":
            table.add_columns("Activity", "Detail", "WP/h or Price", "Notes")
            if self.ship:
                mine = economy.mining_estimate(self.ship, view)
                table.add_row("Mining (ore)", "%d units, %.1f km to %s" % (mine["units"], mine["haul_km"], mine["buyer"] or "-"),
                              "%+.0f WP/h" % mine["wp_hour"], "trip %s, payback %s" % (economy.duration(mine["trip_s"]), economy.duration(mine["payback_h"] * 3600.0)))
                self.rows.append(("Mining", "Estimated ore mining for %s: %d WP/trip at %d WP/unit (%s)." % (self.ship["id"], mine["trip_wp"], mine["unit_price"], mine["buyer"] or "no buyer")))
                bw = economy.bounty_and_wage_estimate(self.ship, view)
                table.add_row("Patrol wage", "share %.0f%% of ship value/h" % (bw["patrol_roi_hour"] * 100.0),
                              "%+.0f WP/h" % bw["patrol_wp_hour"], "payback %s" % economy.duration(bw["patrol_payback_h"] * 3600.0))
                self.rows.append(("Patrol wage", "Armed patrol wage for %s: %.0f WP/h (equals %.1f war kills/h)." % (self.ship["id"], bw["patrol_wp_hour"], bw["kills_for_patrol"])))
                table.add_row("War / Posted bounty", "equal-value kill",
                              "%.0f / %.0f WP" % (bw["war_bounty"], bw["post_bounty"]), "%.1f war kills for 1x hull" % bw["kills_for_1h"])
                self.rows.append(("Bounties", "Equal-value kill bounty: war %.0f WP, posted %.0f WP; escort share %.0f%%." % (bw["war_bounty"], bw["post_bounty"], bw["escort_share"] * 100.0)))
                rc = economy.running_costs_estimate(self.ship, view)
                table.add_row("Running costs", "50% / 100% hull repair",
                              "%.0f / %.0f WP" % (rc["half_repair_wp"], rc["full_repair_wp"]), "trade-in loss %.0f WP" % rc["trade_in_loss_wp"])
                self.rows.append(("Running costs", "Half-hull repair %.0f WP (%.1f war kills); full %.0f WP; trade-in loss %.0f WP." % (rc["half_repair_wp"], rc["half_repair_bounties"], rc["full_repair_wp"], rc["trade_in_loss_wp"])))
            for salv in economy.salvage_estimate(view):
                table.add_row("Salvage: " + salv["name"], "best buyer: " + salv["buyer"], "%d WP/unit" % salv["unit_price"], "")
                self.rows.append(("Salvage: " + salv["name"], "Best buyer in %s is %s at %d WP/unit." % (view["sector"], salv["buyer"], salv["unit_price"])))
        elif self.kind == "problems":
            table.add_columns("", "Haven", "Commodity", "What")
            for problem in problems:
                table.add_row("[red]problem[/red]" if problem["hard"] else "[yellow]warning[/yellow]", label.get(problem["haven"], problem["haven"]),
                              label.get(problem["commodity"], problem["commodity"]), problem["kind"].replace("_", " "))
                self.rows.append(problem)
        else:
            table.add_columns("What", "Status", "How")
            for what, about, status in economy.scope_lines(view):
                colour = economy.STATUS_COLOURS.get(status, "white")
                table.add_row(what, "[%s]%s[/%s]" % (colour, status, colour), about)
                self.rows.append((what, about, status))
        table.focus()
        self._detail()

    @on(DataTable.RowHighlighted, "#economy-table")
    def _detail(self, _event=None):
        table = self.query_one("#economy-table", DataTable)
        row = self.rows[table.cursor_row] if self.rows and table.cursor_row is not None and table.cursor_row < len(self.rows) else None
        view, text = self.economy, ""
        if row is None:
            text = "Nothing here." if self.kind != "problems" else "[green]No problems: every haven's stock pays somewhere here, and none pays to buy and sell back.[/green]"
        elif self.kind == "market":
            text = "[b]%s[/b]: cells are what it charges / what it pays, WP a unit (bold: it sells it). Markups add 0..%d%% to both; standing moves them %d%%. Enter opens it in World." % (
                row["name"], 100 * view["markup_max"], 100 * view["standing_share"])
        elif self.kind == "routes":
            route, done = row
            text = ("[b]%s[/b], %s to %s, %.1f km: a full hold is %d units (%.0f kg), costs %d WP and makes %+d.\n"
                    "Out loaded %s, back empty %s, stops %s (docking %ds and about %ds lining up, each): %s a trip, %+.0f WP an hour. Enter opens the seller in World.") % (
                route["name"], route["from_name"], route["to_name"], route["km"], done["units"], done["cargo_kg"], done["load"], done["profit"],
                economy.duration(done["loaded"]), economy.duration(done["empty"]), economy.duration(done["stops"]), view["dock_time"], economy.APPROACH_TIME,
                economy.duration(done["total"]), done["wp_hour"])
        elif self.kind == "ships":
            text = "[b]%s[/b]: %.0f kg fitted, %.0f kN, hold %d units; worth %d WP with its fit. Times are estimates from its numbers, not flown." % (
                row["ship"]["id"], row["ship"]["mass"], row["ship"]["thrust"] / 1000.0, row["ship"]["hold"], row["ship"]["value"])
        elif self.kind == "activities":
            text = "[b]%s[/b]: %s" % row
        elif self.kind == "problems":
            rule = "a content problem (the Overview lists it)" if row["hard"] else "a warning: the evolution arena keeps its own rules" if view.get("practice") else "a warning"
            text = "%s\n[dim]%s. Fix it in the haven's buys and sells (World; enter opens it).[/dim]" % (row["text"], rule)
        else:
            text = "[b]%s[/b] (%s): %s" % row
        self.query_one("#economy-detail", Static).update(text)

    @on(DataTable.RowSelected, "#economy-table")
    def _open(self, event):
        row = self.rows[event.cursor_row] if event.cursor_row < len(self.rows) else None
        node = None
        if self.kind == "market":
            node = row["node"]
        elif self.kind == "routes":
            node = row[0]["node"]
        elif self.kind == "problems":
            node = next((haven["node"] for haven in self.economy["havens"] if haven["id"] == row["haven"]), None)
        if node:
            self.dismiss({"ship": self.ship["id"] if self.ship else "", "node": node})

    def action_cancel(self):
        self.dismiss({"ship": self.ship["id"] if self.ship else "", "node": None})


class GalaxyScreen(ModalScreen):
    """All sectors from database/locations/ side by side (bridge: galaxy).
    Enter opens the picked sector in World; l opens its LocationTemplate in Data."""

    DEFAULT_CSS = """
    GalaxyScreen { align: center middle; }
    GalaxyScreen > Vertical { width: 95%; height: 85%; border: thick $accent; background: $surface; padding: 0 1; }
    GalaxyScreen #galaxy-buttons { height: auto; }
    GalaxyScreen #galaxy-buttons Button { min-width: 12; margin-right: 1; }
    GalaxyScreen #galaxy-table { height: 1fr; }
    GalaxyScreen #galaxy-detail { height: auto; max-height: 5; }
    """
    BINDINGS = [Binding("escape,q", "cancel", "Close"), Binding("l", "open_location", "Location in Data")]

    def __init__(self, view):
        super().__init__()
        self.sectors = list(view.get("sectors", []))

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label("[b]Galaxy Overview[/b]  ·  %d sector(s)  ·  [dim]Enter: open in World · l: Location in Data · Esc: close[/dim]" % len(self.sectors))
            with Horizontal(id="galaxy-buttons"):
                yield Button("Open in World", id="galaxy-open", variant="primary")
                yield Button("Location (l)", id="galaxy-location")
                yield Button("Close", id="galaxy-close")
            table = DataTable(id="galaxy-table", cursor_type="row", zebra_stripes=True)
            table.add_columns("Sector", "Name", "Position (km)", "Connections", "Traffic", "Minerals", "Danger", "Havens")
            yield table
            yield Static("", id="galaxy-detail")

    def on_mount(self):
        table = self.query_one("#galaxy-table", DataTable)
        for row in self.sectors:
            pos = row.get("global_position", [0, 0, 0])
            pos_str = "%.0f, %.0f, %.0f" % (pos[0] / 1000.0, pos[1] / 1000.0, pos[2] / 1000.0)
            conns = ", ".join(c.replace("sector_", "") for c in row.get("connections", [])) or "[dim](isolated)[/dim]"
            haven_str = str(row.get("havens", 0)) if row.get("has_layout") else "[dim]no layout[/dim]"
            table.add_row(row["id"], row.get("name", ""), pos_str, conns,
                          "%.1f" % row.get("traffic_weight", 0.0), "%.1f" % row.get("mineral_density", 0.0),
                          str(row.get("danger_level", 0)), haven_str, key=row["id"])
        table.focus()
        self._detail()

    def _current(self):
        table = self.query_one("#galaxy-table", DataTable)
        if not self.sectors or table.cursor_row is None or table.cursor_row >= len(self.sectors):
            return None
        return self.sectors[table.cursor_row]

    @on(DataTable.RowHighlighted, "#galaxy-table")
    def _detail(self, _event=None):
        row = self._current()
        if row is None:
            self.query_one("#galaxy-detail", Static).update("")
            return
        conns = ", ".join(row.get("connections", [])) or "none"
        self.query_one("#galaxy-detail", Static).update(
            "[b]%s[/b] (%s) · type: %s · connections: %s" % (row.get("name", ""), row["id"], row.get("sector_type", "system"), conns))

    @on(DataTable.RowSelected, "#galaxy-table")
    @on(Button.Pressed, "#galaxy-open")
    def _open_world(self, _event=None):
        row = self._current()
        if row is not None:
            self.dismiss({"action": "world", "sector": row})

    @on(Button.Pressed, "#galaxy-location")
    def action_open_location(self):
        row = self._current()
        if row is not None:
            self.dismiss({"action": "location", "sector": row})

    @on(Button.Pressed, "#galaxy-close")
    def action_cancel(self):
        self.dismiss(None)


class SearchScreen(ModalScreen):
    """Lazy, human-friendly project search backed by grep (ctrl+k).
    No regex syntax needed: plain words (all must match) or 'quoted phrases'."""

    DEFAULT_CSS = """
    SearchScreen { align: center middle; }
    SearchScreen > Vertical { width: 95%; height: 92%; border: thick $accent; background: $surface; padding: 0 1; }
    SearchScreen #search-top { height: auto; }
    SearchScreen #search-query { width: 1fr; }
    SearchScreen #search-scopes { height: auto; margin-top: 0; }
    SearchScreen #search-scopes Button { min-width: 10; margin-right: 1; }
    SearchScreen #search-status { height: auto; color: $text-muted; }
    SearchScreen #search-results { height: 1fr; max-height: 50%; }
    SearchScreen #search-preview-scroll { height: 1fr; border: round $panel; padding: 0 1; }
    SearchScreen #search-buttons { height: auto; }
    SearchScreen #search-buttons Button { min-width: 10; margin-right: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Close")]

    def __init__(self, initial_query="", scope="all"):
        super().__init__()
        self.scope = scope
        self.initial_query = initial_query
        self.results = []

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Static("[b]Project Search[/b]  [dim]Type plain words or \"quoted phrases\" (no regex needed) · Enter searches · Esc closes[/dim]")
            with Horizontal(id="search-top"):
                yield Input(value=self.initial_query, placeholder="e.g. shipyard faction  or  \"patrol wage\"  or  HAVEN_BEACON_RADIUS", id="search-query")
                yield Button("Search", id="search-go", variant="primary")
            with Horizontal(id="search-scopes"):
                for key, label in search.SCOPES:
                    btn = Button(label, id="search-scope-" + key, variant="primary" if key == self.scope else "default")
                    btn.can_focus = False
                    yield btn
            yield Static("Enter keywords and press Enter.", id="search-status")
            table = DataTable(id="search-results", cursor_type="row", zebra_stripes=True)
            table.add_columns("File", "Line", "Section / Function", "Match")
            yield table
            with VerticalScroll(id="search-preview-scroll"):
                yield Static("", id="search-preview")
            with Horizontal(id="search-buttons"):
                yield Button("Open", id="search-open")
                yield Button("Close", id="search-close")

    def on_mount(self):
        self.query_one("#search-query", Input).focus()
        if self.initial_query.strip():
            self._run_search()

    @on(Button.Pressed, "#search-scopes Button")
    def _scope_pressed(self, event):
        key = event.button.id.replace("search-scope-", "")
        self.scope = key
        for skey, _ in search.SCOPES:
            self.query_one("#search-scope-" + skey, Button).variant = "primary" if skey == key else "default"
        if self.query_one("#search-query", Input).value.strip():
            self._run_search()

    @on(Input.Submitted, "#search-query")
    @on(Button.Pressed, "#search-go")
    def _run_search(self, _event=None):
        query = self.query_one("#search-query", Input).value.strip()
        if not query:
            self.results = []
            self.query_one("#search-results", DataTable).clear()
            self.query_one("#search-preview", Static).update("")
            self.query_one("#search-status", Static).update("Enter keywords and press Enter.")
            return
        self.query_one("#search-status", Static).update("Searching...")
        self._search_worker(query, self.scope)

    @work(thread=True, exclusive=True, group="search")
    def _search_worker(self, query, scope):
        found = search.search(query, scope=scope)
        self.app.call_from_thread(self._show_search_results, query, scope, found)

    def _show_search_results(self, query, scope, found):
        if not self.is_mounted:
            return
        self.results = found
        table = self.query_one("#search-results", DataTable)
        table.clear()
        for idx, row in enumerate(self.results):
            table.add_row(escape(row["path"]), str(row["line"]), escape(row["section"] or "-"), escape(row["preview"]), key=str(idx))
        files = len({r["path"] for r in self.results})
        self.query_one("#search-status", Static).update(
            "%d match(es) in %d file(s) [dim](scope: %s)[/dim]" % (len(self.results), files, scope)
            if self.results else "No matches for %r in %s." % (query, scope))
        if self.results:
            table.focus()
            self._show_preview(0)
        else:
            self.query_one("#search-preview", Static).update("")

    def _show_preview(self, idx):
        if not (0 <= idx < len(self.results)):
            return
        self.query_one("#search-preview", Static).update(search.format_snippet(self.results[idx]))

    @on(DataTable.RowHighlighted, "#search-results")
    def _highlighted(self, event):
        if event.cursor_row is not None:
            self._show_preview(event.cursor_row)

    @on(DataTable.RowSelected, "#search-results")
    @on(Button.Pressed, "#search-open")
    def _open_result(self, _event=None):
        table = self.query_one("#search-results", DataTable)
        idx = table.cursor_row
        if idx is None or not (0 <= idx < len(self.results)):
            return
        self.dismiss(self.results[idx])

    @on(Button.Pressed, "#search-close")
    def action_cancel(self):
        self.dismiss(None)


HELP = """\
[b]Keys, the same on every tab[/b]
  1-8         switch tabs (again: sub-tab)    ?          this help
  tab         next box in a tab              shift+tab  the box before
  enter       open or run what is picked     q          quit (not while typing)
  ctrl+s      save                           ctrl+u     undo the last save (again: the one before)
  ctrl+r      refresh: read the files again  ctrl+n     new (file, marker, model)
  ctrl+k      lazy project search (scripts, docs, scenes, data; highlights paragraphs/functions)
  Plain letters are a tab's own actions (only on tabs where nothing is typed); the footer lists them.

[b]Tabs[/b]
  1 Overview          every content rule, checked; enter opens a problem's file; a compiles parts,
                      f compiles archetypes & catalog, y syncs stale shaders, g reviews & commits changes
  2 World             a sector: its scene's bodies and belts, its layout's markers, on a map (top or side,
                      +/-/0 zoom/fit, v side/top, m show/hide map; e opens the picked body's scene, or the
                      layout, in the Godot editor; l opens its Location data; filters); New sector and
                      Copy sector buttons; station & beacon presets on ctrl+n; Economy (m market, r routes,
                      h hulls, a activities, p problems, o scope) and Galaxy overview buttons
  3 Factions          war/peace (w), rival/clear (r), new faction with presets (ctrl+n), pilots,
                      per-variant roster fit previews (e: edit in Data), traffic, havens (enter: World)
  4 Ships & Parts     sub-tabs: Archetypes (the nineteen canonical ship models: e edits ShipDesign, f recompiles, p prices, d duels)
                      and Parts & Economy (weapons w, modules m, commodities c, starting kits k, trade routes t; a compiles parts)
  5 Art & Audio       sub-tabs: Models (import i, Blender o, review sheet s, placeholder shape c, field rock f, scene e)
                      and Shaders, Paints & Music (y syncs shader blocks, g patterns, v pattern sheet, ctrl+s saves music)
  6 Data & Constants  sub-tabs: Data files (authored .tres forms; delete removes one nothing names) and Constants.gd
  7 Strings           database/strings/strings.json: find, edit, add, delete (delete key), check missing/broken keys (ctrl+e)
  8 Tools             every other tool (enter asks its questions and runs it); the APK and outputs;
                      g reviews the changes since the last commit and commits the ticked ones
                      (space unticks; a ticks/unticks all; Put back returns a file as committed);
                      m shows the maintainer tasks and evolution (x stops it, n starts a new era)

[b]Saving[/b]
  Godot writes every file and checks the content rules on each save: green means every rule holds,
  red lists what broke (the file is saved; ctrl+u puts it back). Constants are checked before saving.
"""


class HelpScreen(ModalScreen):
    DEFAULT_CSS = """
    HelpScreen { align: center middle; }
    HelpScreen > VerticalScroll { width: 110; max-width: 95%; height: auto; max-height: 90%; border: thick $accent; background: $surface; padding: 1 2; }
    """
    BINDINGS = [Binding("escape,question_mark,q", "close", "Close")]

    def compose(self) -> ComposeResult:
        with VerticalScroll():
            yield Static(HELP)

    def action_close(self):
        self.dismiss(None)


# --- Tabs -----------------------------------------------------------------------------------------

class OpenTable(DataTable):
    """A table whose enter opens the picked row (shown in the footer)."""
    BINDINGS = [Binding("enter", "select_cursor", "Open")]


class RunTable(DataTable):
    """A table whose enter runs the picked row (shown in the footer)."""
    BINDINGS = [Binding("enter", "select_cursor", "Run")]


class OverviewPane(Vertical):
    BINDINGS = [Binding("ctrl+r", "app.check_all", "Check again"),
                Binding("l", "app.fix_loops", "Fix sound loops"),
                Binding("a", "app.fix('apply_laws')", "Compile parts"),
                Binding("f", "app.fix('refit_archetypes')", "Compile archetypes"),
                Binding("y", "app.look_task('shaders_sync')", "Sync shaders"),
                Binding("g", "app.review_changes", "Review and commit")]

    def compose(self) -> ComposeResult:
        yield Static("Starting Godot...", id="summary")
        table = OpenTable(id="problems", cursor_type="row", zebra_stripes=True)
        table.add_columns("Section", "File", "Problem")
        yield table


class ModelsPane(Vertical):
    BINDINGS = [
        Binding("i", "app.model('import')", "Import"), Binding("o", "app.model('open')", "Open in Blender"),
        Binding("s", "app.model('sheet')", "Review sheet"), Binding("ctrl+n", "app.new_model", "New model"),
        Binding("f", "app.toggle_field_rock", "Rock in fields"), Binding("c", "app.model('form')", "Placeholder shape"),
        Binding("e", "app.edit_model_scene", "Scene in Godot"),
        Binding("t", "app.cycle_model_sort", "Sort"),
        Binding("ctrl+f", "app.find_models", "Find"),
        Binding("ctrl+r", "app.refresh_models", "Refresh"),
    ]

    def compose(self) -> ComposeResult:
        yield Input(placeholder="Find: a model name, kind or status", id="models-filter")
        table = DataTable(id="models", cursor_type="row", zebra_stripes=True)
        table.add_columns("Model", "Kind", "Source", "Modified", "LODs", "Hit", "Used by", "Status")
        yield table
        yield Static("", id="model-detail")


class DataPane(Horizontal):
    BINDINGS = [
        Binding("ctrl+s", "app.save_file", "Save"), Binding("ctrl+r", "app.reload_file", "Refresh"),
        Binding("ctrl+n", "app.new_file", "New file"),
        Binding("ctrl+f", "app.find_data", "Find"),
        Binding("delete", "app.delete_file", "Delete file"),
    ]
    DEFAULT_CSS = """
    DataPane #data-left { width: 42; }
    DataPane #data-tree { height: 1fr; }
    DataPane #data-form { width: 1fr; }
    """

    def compose(self) -> ComposeResult:
        with Vertical(id="data-left"):
            yield Input(placeholder="Find: a data file", id="data-filter")
            tree = Tree("Data", id="data-tree")
            tree.show_root = False
            yield tree
        yield Form("Pick a file on the left.", id="data-form")


class ArchetypesPane(Vertical):
    BINDINGS = [
        Binding("e", "app.archetype('design')", "Design in Data"), Binding("f", "app.fix('refit_archetypes')", "Compile archetypes"),
        Binding("p", "app.archetype('price')", "Price designs"), Binding("d", "app.archetype('duel')", "Duel"),
        Binding("s", "app.archetype('sheet')", "Review sheet"),
        Binding("ctrl+r", "app.refresh_views", "Refresh"),
    ]
    DEFAULT_CSS = """
    ArchetypesPane #archetypes { height: auto; max-height: 60%; }
    ArchetypesPane #archetype-detail { height: auto; padding: 0 1; }
    ArchetypesPane .caption { height: auto; padding: 0 1; }
    """

    def compose(self) -> ComposeResult:
        table = DataTable(id="archetypes", cursor_type="row", zebra_stripes=True)
        table.add_columns("Archetype", "Design", "Role", "Temper", "Len m", "Mass t", "Hull", "Speed", "Acc", "DPS",
                          "Cargo", "Slots", "WP", "Lives", "Fit", "Flown by")
        yield table
        yield Static("[dim]Speed m/s (with afterburner) · Acc m/s² · DPS: guns, as the AI rates a fight · Slots: small/medium/large"
                     " + modules · WP: hull price · Fit: fitness when exported[/dim]", classes="caption")
        yield Static("Starting Godot...", id="archetype-detail")


class FactionCreateScreen(ModalScreen):
    """Creates a new faction in database/factions/<id>.tres with a starter preset."""

    DEFAULT_CSS = """
    FactionCreateScreen { align: center middle; }
    FactionCreateScreen > Vertical { width: 76; max-width: 95%; height: auto; border: thick $accent; background: $surface; padding: 1 2; }
    FactionCreateScreen Label { margin-top: 1; }
    FactionCreateScreen #fc-buttons { height: auto; margin-top: 1; }
    FactionCreateScreen #fc-buttons Button { margin-right: 1; }
    """
    BINDINGS = [Binding("escape", "cancel", "Cancel")]

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Static("[b]New Faction[/b]  [dim](saved to database/factions/<id>.tres)[/dim]")
            yield Label("Faction id (lower_snake_case)")
            yield Input(placeholder="e.g. iron_guild", id="fc-id")
            yield Label("Display name")
            yield Input(placeholder="e.g. Iron Guild", id="fc-name")
            yield Label("Tag (2-4 letters)")
            yield Input(placeholder="e.g. IG", id="fc-tag")
            yield Label("Starter preset")
            yield Select([(label, key) for key, label, _ in FACTION_PRESETS], value="house", allow_blank=False, id="fc-preset")
            with Horizontal(id="fc-buttons"):
                yield Button("Create", variant="primary", id="fc-ok")
                yield Button("Cancel", id="fc-cancel")

    def on_mount(self):
        self.query_one("#fc-id", Input).focus()

    @on(Input.Submitted)
    @on(Button.Pressed, "#fc-ok")
    def _done(self, _event=None):
        fid = snake_id(self.query_one("#fc-id", Input).value) if self.query_one("#fc-id", Input).value.strip() else ""
        if not fid:
            self.app.notify("Enter a faction id", severity="error")
            return
        name = self.query_one("#fc-name", Input).value.strip() or humanize_node_name(fid)
        tag = self.query_one("#fc-tag", Input).value.strip().upper() or "".join(w[0] for w in name.split() if w)[:3].upper()
        preset = self.query_one("#fc-preset", Select).value
        self.dismiss({"id": fid, "display_name": name, "tag": tag, "preset": preset})

    @on(Button.Pressed, "#fc-cancel")
    def action_cancel(self):
        self.dismiss(None)


class FactionsPane(Horizontal):
    BINDINGS = [
        Binding("w", "app.toggle_war", "War / peace"),
        Binding("r", "app.toggle_rival", "Rival / clear"),
        Binding("ctrl+n", "app.new_faction", "New faction"),
        Binding("e", "app.edit_faction", "Faction in Data"),
        Binding("ctrl+r", "app.refresh_views", "Refresh"),
    ]
    DEFAULT_CSS = """
    FactionsPane #faction-left { width: 3fr; }
    FactionsPane #faction-right { width: 2fr; padding: 0 1; }
    FactionsPane #factions { height: auto; max-height: 12; }
    FactionsPane #wars { height: auto; max-height: 12; }
    FactionsPane #roster-scroll { height: 1fr; min-height: 6; }
    FactionsPane #roster { height: auto; }
    FactionsPane #havens { height: auto; max-height: 14; }
    FactionsPane .caption { height: auto; margin-top: 1; color: $text-muted; }
    FactionsPane #faction-detail { height: auto; }
    """

    def compose(self) -> ComposeResult:
        with Vertical(id="faction-left"):
            table = DataTable(id="factions", cursor_type="row", zebra_stripes=True, cursor_foreground_priority="renderable")
            table.add_columns("", "Faction", "Tag", "Name", "Paint", "Standing", "Flags", "Designs", "Havens", "Ships", "Traffic")
            yield table
            yield Static("Diplomacy (row against column). \"(theirs)\": only the column's list has it."
                         " Pick a cell: w toggles war/peace, r toggles rival/clear.", classes="caption")
            yield DataTable(id="wars", cursor_type="cell")
            yield Static("", id="faction-detail")
        with Vertical(id="faction-right"):
            yield Static("What its havens fly: pilots first, then a ship family, then the hull the pilot's level flies (e: edit in Data).",
                         classes="caption", id="roster-caption")
            with VerticalScroll(id="roster-scroll"):
                yield Static("", id="roster")
            yield Static("Havens (Enter opens one in World).", classes="caption")
            table = OpenTable(id="havens", cursor_type="row", zebra_stripes=True)
            table.add_columns("Sector", "Haven", "Name", "Ships")
            yield table


PART_COLUMNS = {
    "weapons": ("Weapon", "Type", "Mount", "Sits", "Mass kg", "Damage", "Cycle s", "DPS", "Range m", "Ammo", "Power", "WP", "Origin", "Used by"),
    "modules": ("Module", "Kind", "Sits", "Mass kg", "Effects", "WP", "Origin", "Used by"),
    "commodities": ("Commodity", "WP", "kg/unit", "WP/t", "Used by"),
    "starts": ("Game start", "Ship", "Docked at", "Bank WP", "Storage"),
    "trade": ("Commodity", "Sector", "Bought at", "WP", "Sold at", "WP", "Margin", "Markups", "km", "WP/t", "Flown by"),
}
def _sits(row):
    """Where a part sits: "inside" (internal: no hardpoint, not drawn) or "outside" (at a hardpoint)."""
    return "inside" if row.get("internal") else "outside"


PART_TITLES = {"weapons": "Weapons and tools", "modules": "Modules", "commodities": "Commodities", "starts": "Starting kit",
               "trade": "Trade routes"}


def trade_cells(row):
    """A trade route's cells (bridge _trade_routes): a margin per unit at even markups, its range
    with the markups against and for it, and per tonne carried."""
    margin = row["sale"] - row["buy"]
    colour = "green" if margin > 0 else "red"
    per_tonne = margin / row["mass"] * 1000.0 if row["mass"] else 0.0
    flown = ", ".join(row["factions"]) if row["factions"] else "[dim]no NPC[/dim]"
    return (row["name"], row["sector"].replace("sector_", ""), row["from_name"] or row["from"], str(row["buy"]), row["to_name"] or row["to"],
            str(row["sale"]), "[%s]%+d[/%s]" % (colour, margin, colour), "%+d..%+d" % (row["worst"], row["best"]), "%.1f" % row["km"],
            "%+.0f" % per_tonne, flown)


def trade_detail(row, routes):
    """What the picked route means, and what else its commodity's market looks like in its sector."""
    same = [r for r in routes if r["commodity"] == row["commodity"] and r["sector"] == row["sector"]]
    sellers = sorted({r["from_name"] or r["from"] for r in same})
    buyers = sorted({r["to_name"] or r["to"] for r in same})
    margin = row["sale"] - row["buy"]
    lines = ["[b]%s[/b]: bought at %s for %d WP a unit, sold at %s for %d (%+d; %+d to %+d as the stations' markups roll), %.1f km apart." % (
                 row["name"], row["from_name"] or row["from"], row["buy"], row["to_name"] or row["to"], row["sale"], margin, row["worst"], row["best"], row["km"]),
             "Flown by: %s." % (", ".join(row["factions"]) if row["factions"] else "no NPC faction is welcome at both ends"),
             "In %s it is sold at %s and bought at %s." % (row["sector"], ", ".join(sellers), ", ".join(buyers)),
             "[dim]Prices as a stranger pays them (standing 0); standing moves both by up to a tenth. Change them in each haven's sells and buys (World).[/dim]"]
    return "\n".join(lines)


PART_MODES = [("weapons", "Weapons", "w"), ("modules", "Modules", "m"), ("commodities", "Commodities", "c"),
               ("starts", "Starting kit", "k"), ("trade", "Trade routes", "t")]


class PartsPane(Vertical):
    BINDINGS = [
        Binding("w", "app.parts('weapons')", "Weapons"), Binding("m", "app.parts('modules')", "Modules"),
        Binding("c", "app.parts('commodities')", "Commodities"), Binding("k", "app.parts('starts')", "Starting kit"),
        Binding("t", "app.parts('trade')", "Trade routes"), Binding("e", "app.parts_economy", "Economy"),
        Binding("p", "app.play_start", "Play this start"), Binding("a", "app.fix('apply_laws')", "Compile parts"),
        Binding("ctrl+r", "app.refresh_parts", "Refresh"),
    ]
    DEFAULT_CSS = """
    PartsPane #parts-buttons { height: auto; }
    PartsPane #parts-buttons Button { min-width: 10; margin-right: 1; }
    PartsPane #parts { height: 1fr; }
    PartsPane #parts-title, PartsPane #part-detail { height: auto; padding: 0 1; }
    """

    def compose(self) -> ComposeResult:
        with Horizontal(id="parts-buttons"):
            for kind, title, key in PART_MODES:
                btn = Button("%s (%s)" % (title, key), id="parts-" + kind)
                btn.can_focus = False
                yield btn
            eco = Button("Economy (e)", id="parts-economy")
            eco.can_focus = False
            yield eco
        yield Static("", id="parts-title")
        yield OpenTable(id="parts", cursor_type="row", zebra_stripes=True)
        yield Static("", id="part-detail")


class LookPane(Horizontal):
    BINDINGS = [
        Binding("ctrl+s", "app.save_music", "Save music"),
        Binding("y", "app.look_task('shaders_sync')", "Sync shader blocks"), Binding("g", "app.look_task('paint_patterns')", "Remake patterns"),
        Binding("v", "app.view_pattern_sheet", "Pattern sheet"), Binding("ctrl+r", "app.refresh_look", "Refresh"),
    ]
    DEFAULT_CSS = """
    LookPane #look-tree { width: 42; }
    LookPane #look-side { width: 1fr; padding: 0 1; }
    LookPane #look-detail { height: auto; }
    LookPane #music-form { height: 1fr; }
    """

    def compose(self) -> ComposeResult:
        tree = Tree("Look", id="look-tree")
        tree.show_root = False
        yield tree
        with Vertical(id="look-side"):
            yield Static("Starting Godot...", id="look-detail")
            yield Form("", id="music-form")


class FilterChip(Static):
    """One line of the map's legend that is also its filter: a click (or enter) shows or hides that kind."""

    can_focus = False
    BINDINGS = [Binding("enter,space", "toggle", "Show/hide", show=False)]

    class Toggled(Message):
        def __init__(self, chip, key):
            super().__init__()
            self.chip, self.key = chip, key

    def __init__(self, text, key, **kwargs):
        super().__init__(text, **kwargs)
        self.key = key
        self.tooltip = "Show or hide them on the map"

    def on_click(self, _event):
        self.action_toggle()

    def action_toggle(self):
        self.post_message(self.Toggled(self, self.key))

    def press(self):
        self.action_toggle()


class WorldPane(Horizontal):
    BINDINGS = [
        Binding("ctrl+s", "app.save_node", "Save"), Binding("ctrl+r", "app.reload_sector", "Refresh"),
        Binding("ctrl+n", "app.new_marker", "New"),
        Binding("ctrl+d", "app.copy_marker", "Copy"), Binding("delete", "app.remove_marker", "Remove"),
        Binding("[", "app.move_world_node(-1)", "Move up"), Binding("]", "app.move_world_node(1)", "Move down"),
        Binding("alt+up", "app.move_world_node(-1)", "Move up", show=False),
        Binding("alt+down", "app.move_world_node(1)", "Move down", show=False),
        Binding("e", "app.edit_world_scene", "Scene in Godot"), Binding("l", "app.open_world_location", "Location in Data"),
        Binding("plus,equal", "app.map_zoom_key('map-in')", "Zoom in", show=False),
        Binding("minus", "app.map_zoom_key('map-out')", "Zoom out", show=False),
        Binding("0", "app.map_zoom_key('map-fit')", "Whole sector", show=False),
        Binding("v", "app.map_side_toggle", "Side / top", show=False),
        Binding("m", "app.map_visibility_toggle", "Show / hide map", show=False),
    ]
    DEFAULT_CSS = """
    WorldPane #world-left { width: 42; }
    WorldPane #sector-buttons { height: auto; layout: grid; grid-size: 3; grid-gutter: 0 1; }
    WorldPane #sector-buttons Button { width: 1fr; min-width: 0; margin-right: 0; padding: 0 1; }
    WorldPane #world-side { width: 1fr; }
    WorldPane #world-map { height: auto; }
    WorldPane #map-buttons { height: auto; }
    WorldPane #map-buttons Button { min-width: 0; margin-right: 1; padding: 0 1; }
    WorldPane #map-filters { height: auto; layout: grid; grid-size: 6; grid-gutter: 0 1; grid-rows: 1; }
    WorldPane .map-filter { width: 1fr; height: 1; background: $boost; padding: 0 1; }
    WorldPane .map-filter:hover { background: $accent 40%; }
    WorldPane .map-filter:focus { text-style: bold; }
    WorldPane .map-filter.off { text-style: strike; color: $text-disabled; background: transparent; }
    WorldPane #world-form { height: 1fr; }
    """

    def compose(self) -> ComposeResult:
        with Vertical(id="world-left"):
            with Horizontal(id="sector-buttons"):
                yield Button("New", id="sector-new", tooltip="A new sector: its folder, scene, layout and location, named by the rules")
                yield Button("Copy", id="sector-clone", tooltip="The open sector copied apart (no connections), its bodies and havens renamed")
                yield Button("Economy", id="sector-economy", tooltip="The open sector's market, trade routes timed for a ship, hulls' WP an hour, problems")
                yield Button("Location", id="sector-location", tooltip="Open this sector's Location data (music, connections, position) in Data")
                yield Button("Galaxy", id="sector-galaxy", tooltip="Overview of all sectors, positions, connections, traffic, and danger")
            tree = Tree("Sectors", id="world-tree")
            tree.show_root = False
            yield tree
        with Vertical(id="world-side"):
            with Horizontal(id="map-buttons"):
                for label, btn_id, tip in (
                    ("Hide map", "map-toggle", "Hide the map: the picked one's form gets the room"),
                    ("Zoom in", "map-in", None),
                    ("Zoom out", "map-out", None),
                    ("Fit", "map-fit", "Whole sector (reset zoom & pan)"),
                    ("Side view", "map-side", "From the side (heights) or from above"),
                    ("←", "map-left", "Pan left (-X)"),
                    ("→", "map-right", "Pan right (+X)"),
                    ("↑", "map-up", "Pan up (-Z in top view / +Y in side view)"),
                    ("↓", "map-down", "Pan down (+Z in top view / -Y in side view)"),
                ):
                    btn = Button(label, id=btn_id, tooltip=tip)
                    btn.can_focus = False
                    yield btn
            yield Static("", id="world-map")
            with Horizontal(id="map-filters"):
                for key, symbol, label in worldmap.FILTERS:
                    yield FilterChip("%s %s" % (symbol, label), key, id="filter-" + key, classes="map-filter")
            yield Form("Opening the first sector...", id="world-form")


class ConstantsPane(Horizontal):
    BINDINGS = [
        Binding("ctrl+s", "app.save_constant", "Save"),
        Binding("ctrl+r", "app.reload_constants", "Refresh"),
        Binding("ctrl+g", "app.group_constants", "By section / by kind"), Binding("ctrl+f", "app.find_constant", "Find"),
    ]
    DEFAULT_CSS = """
    ConstantsPane #const-left { width: 52; }
    ConstantsPane #const-tree { height: 1fr; }
    ConstantsPane #const-side { width: 1fr; padding: 0 1; }
    ConstantsPane #const-detail { height: auto; }
    ConstantsPane #const-text { height: 1fr; }
    ConstantsPane #const-status { height: auto; min-height: 1; }
    """

    def compose(self) -> ComposeResult:
        with Vertical(id="const-left"):
            yield Input(placeholder="Find: a name or a word of its comment", id="const-filter")
            tree = Tree("Constants", id="const-tree")
            tree.show_root = False
            yield tree
        with Vertical(id="const-side"):
            yield Static("Pick a constant on the left (open a section with enter), or find one: ctrl+f.\n"
                         "Change its value on the right, then ctrl+s: Godot checks the script before it is saved.", id="const-detail")
            yield Input(id="const-value", placeholder="Its value, as GDScript")
            yield TextArea(id="const-text")
            yield Static("", id="const-status")


class StringsPane(Horizontal):
    """The game's words (strings.py): a key per row with its text in each language; pick one, edit
    its texts on the right, ctrl+s writes database/strings/strings.json. The running game reads the
    file when it starts (a language switch in Options needs no restart)."""
    BINDINGS = [
        Binding("ctrl+s", "app.save_string", "Save"),
        Binding("ctrl+n", "app.new_string", "New key"), Binding("delete", "app.delete_string", "Delete key"),
        Binding("ctrl+e", "app.strings_problems_only", "Problems only / all"), Binding("ctrl+f", "app.find_string", "Find"),
        Binding("ctrl+r", "app.reload_strings", "Refresh"),
    ]
    DEFAULT_CSS = """
    StringsPane #strings-left { width: 3fr; }
    StringsPane #strings { height: 1fr; }
    StringsPane #strings-side { width: 2fr; padding: 0 1; }
    StringsPane #string-detail { height: auto; }
    StringsPane .string-text { height: 1fr; min-height: 4; }
    StringsPane #string-status { height: auto; min-height: 1; }
    """

    def compose(self) -> ComposeResult:
        with Vertical(id="strings-left"):
            yield Input(placeholder="Find: a key or a word in any language", id="strings-filter")
            table = OpenTable(id="strings", cursor_type="row", zebra_stripes=True)
            table.add_columns("Key", *[strings.LANGUAGE_NAMES[language] for language in strings.LANGUAGES], "Problem")
            yield table
        with Vertical(id="strings-side"):
            yield Static("Pick a key on the left. Its texts are edited here, one box a language; %d, %s and the like "
                         "are filled in by the game and must match in every language. ctrl+s saves.", id="string-detail")
            for language in strings.LANGUAGES:
                yield Label(strings.LANGUAGE_NAMES[language])
                yield TextArea(id="string-" + language, classes="string-text")
            yield Static("", id="string-status")


class TasksPane(Vertical):
    BINDINGS = [Binding("m", "app.toggle_maintainer", "Maintainer tasks"),
                Binding("x", "app.stop_evolution", "Stop evolution"), Binding("n", "app.new_era", "New era"),
                Binding("g", "app.review_changes", "Review and commit"),
                Binding("o", "app.open_output", "Open newest output"),
                Binding("t", "app.cycle_task_sort", "Sort"),
                Binding("ctrl+f", "app.find_tasks", "Find"),
                Binding("ctrl+r", "app.refresh_status", "Refresh")]
    DEFAULT_CSS = """
    TasksPane #tools-status { height: auto; padding: 0 1; border-bottom: solid $panel; }
    """

    def compose(self) -> ComposeResult:
        yield Static("", id="tools-status")
        yield Input(placeholder="Find: a task or group", id="tasks-filter")
        table = RunTable(id="tasks", cursor_type="row", zebra_stripes=True)
        table.add_columns("Group", "Task", "tools/dev.py ...")
        yield table
        yield Static("", id="task-detail")


# --- The app --------------------------------------------------------------------------------------

UNDO_DEPTH = 50  # Saves ctrl+u can step back through in one session
NAMED_IN_SHOWN = 6  # Files a form's 'Named in' line spells out
STRING_CELL = 40  # Characters of each language's text the Strings table shows (the whole text is on the right)
TABS = ["overview", "world", "factions-tab", "ships-parts-tab", "art-audio-tab", "data-constants-tab", "strings-tab", "tasks-tab"]
TAB_KEYS = "12345678"
SUB_TABS = {
    "archetypes-tab": ("ships-parts-tab", "#ships-parts-tabs"),
    "parts-tab": ("ships-parts-tab", "#ships-parts-tabs"),
    "models-tab": ("art-audio-tab", "#art-audio-tabs"),
    "look-tab": ("art-audio-tab", "#art-audio-tabs"),
    "data": ("data-constants-tab", "#data-constants-tabs"),
    "constants": ("data-constants-tab", "#data-constants-tabs"),
}
PARENT_SUB_TABS = {"ships-parts-tab": "#ships-parts-tabs", "art-audio-tab": "#art-audio-tabs", "data-constants-tab": "#data-constants-tabs"}
TAB_FOCUS = {"overview": "#problems", "models-tab": "#models", "archetypes-tab": "#archetypes", "factions-tab": "#factions",
             "world": "#world-tree", "parts-tab": "#parts", "look-tab": "#look-tree", "data": "#data-tree", "constants": "#const-tree",
             "tasks-tab": "#tasks", "strings-tab": "#strings"}


class DevApp(App):
    TITLE = "GDTLancer"
    SUB_TITLE = "development tool"
    BINDINGS = [Binding("q", "quit", "Quit"), Binding("question_mark,f1", "help", "Help"),
                Binding("ctrl+k", "project_search", "Search"),
                Binding("ctrl+u", "undo_save", "Undo last save"),
                Binding("tab", "app.focus_next", "Next box", show=False), Binding("shift+tab", "app.focus_previous", "Box before", show=False)] + [
        Binding(TAB_KEYS[index], "tab(%d)" % index, tab, show=False) for index, tab in enumerate(TABS)]
    CSS = """
    #summary, #model-detail, #task-detail { height: auto; padding: 0 1; }
    #problems, #models, #tasks { height: 1fr; }
    """

    def __init__(self, bridge_factory=Bridge, constants_path=constants.PATH, outside_checks=None):
        super().__init__()
        self.bridge_factory, self.bridge = bridge_factory, None
        # The checks that run programs of their own (Godot's and Blender's versions, the catalog): with
        # the real bridge only, unless asked (the tests' stand-in bridges skip them)
        self.outside_checks = (bridge_factory is Bridge) if outside_checks is None else outside_checks
        self.setup = []  # What is missing to run the tools (tasks.setup_problems)
        self.maintainer = False  # The Tools tab shows the Maintainer tasks and evolution (m)
        self.catalog = None  # What CATALOG.md lacks (catalog_stale); None: not checked yet
        self.stale_shaders = []  # Shaders out of date with shader_common.glsl
        self.model_rows = []
        self._shown_model_rows = []
        self.model_sort = "kind"
        self.task_sort = "group"
        self._models_report = None
        self.problems = []
        self.open_file = None
        self.changes_source = changes  # Git, for the review screen (tests give a stand-in)
        self.editor_starter = self._start_editor  # Starts the Godot editor detached (tests record instead)
        self.undo_stack = []  # Saves, newest last: ([(path, its text before that save)], what to reload after its undo)
        self.archetype_view = {"ranges": {}, "archetypes": []}
        self.characters = {}  # Archetype -> (name, summary), its character's (the bridge's archetypes)
        self.duel_first = None  # The archetype d picked first (Archetypes tab)
        self.faction_view = {"factions": [], "archetypes": []}
        self.faction_picked = None
        self.parts_view = {"weapons": [], "modules": [], "commodities": [], "starts": []}
        self.parts_kind = "weapons"
        self.parts_rows = []
        self.look_view = {}
        self.user_dir = None
        self.world = {}  # The open sector: sector, path, nodes, map, picked
        self.economy_ship = ""  # The ship the economy screen times routes for (economy.DEFAULT_SHIP at first)
        self.constants_path = "res://" + constants_path
        self.constant_entries = []
        self.constant_picked = None
        self.constants_by_kind = False
        self.strings_table = {}  # strings.json as loaded or last saved
        self.strings_used = {}  # Keys the code names (strings.used_keys)
        self.strings_rows = []  # The keys the table shows, in order
        self.string_picked = None
        self.strings_problems_only = False

    @property
    def fields(self):
        return self.query_one("#data-form", Form).fields

    def compose(self) -> ComposeResult:
        yield Header()
        with TabbedContent(initial="overview", id="main-tabs"):
            with TabPane("1 Overview", id="overview"):
                yield OverviewPane()
            with TabPane("2 World", id="world"):
                yield WorldPane()
            with TabPane("3 Factions", id="factions-tab"):
                yield FactionsPane()
            with TabPane("4 Ships & Parts", id="ships-parts-tab"):
                with TabbedContent(initial="archetypes-tab", id="ships-parts-tabs"):
                    with TabPane("Archetypes", id="archetypes-tab"):
                        yield ArchetypesPane()
                    with TabPane("Parts & Economy", id="parts-tab"):
                        yield PartsPane()
            with TabPane("5 Art & Audio", id="art-audio-tab"):
                with TabbedContent(initial="models-tab", id="art-audio-tabs"):
                    with TabPane("Models", id="models-tab"):
                        yield ModelsPane()
                    with TabPane("Shaders, Paints & Music", id="look-tab"):
                        yield LookPane()
            with TabPane("6 Data & Constants", id="data-constants-tab"):
                with TabbedContent(initial="data", id="data-constants-tabs"):
                    with TabPane("Data files", id="data"):
                        yield DataPane()
                    with TabPane("Constants.gd", id="constants"):
                        yield ConstantsPane()
            with TabPane("7 Strings", id="strings-tab"):
                yield StringsPane()
            with TabPane("8 Tools", id="tasks-tab"):
                yield TasksPane()
        yield Footer()

    def on_mount(self):
        self._fill_tasks()
        self._fill_data_tree()
        self._fill_world_tree()
        if self.world:
            exists = any((child.data or {}).get("sector") == self.world["sector"]
                         for child in self.query_one("#world-tree", Tree).root.children)
            if not exists:
                self.world = {}
            elif self.query_one("#world-form", Form).is_dirty():
                self._rebuild_open_sector_tree()
            else:
                self.load_sector(self.world["sector"], self.world["path"], self.world.get("picked", "."))
        self._load_constants()
        self._load_strings()
        self.start_bridge()

    def _activate_tab(self, tab_id):
        main = self.query_one("#main-tabs", TabbedContent)
        if tab_id in SUB_TABS:
            parent_id, sub_selector = SUB_TABS[tab_id]
            main.active = parent_id
            self.query_one(sub_selector, TabbedContent).active = tab_id
        else:
            main.active = tab_id

    def action_tab(self, index):
        tab_id = TABS[index]
        main = self.query_one("#main-tabs", TabbedContent)
        if main.active == tab_id and tab_id in PARENT_SUB_TABS:
            sub = self.query_one(PARENT_SUB_TABS[tab_id], TabbedContent)
            panes = [sub_id for sub_id, (parent, _) in SUB_TABS.items() if parent == tab_id]
            if panes:
                next_id = panes[(panes.index(sub.active) + 1) % len(panes)] if sub.active in panes else panes[0]
                sub.active = next_id
                target = TAB_FOCUS.get(next_id)
                if target:
                    try:
                        self.query_one(target).focus()
                    except NoMatches:
                        pass
                return
        self._activate_tab(tab_id)

    def check_action(self, action, parameters):
        """Typing a digit, q or ? into a field types it. Evolution's keys are there with the maintainer tasks only."""
        typing_blocked = (
            "tab", "quit", "help", "review_changes", "toggle_maintainer", "stop_evolution", "new_era", "open_output",
            "model", "toggle_field_rock", "edit_model_scene", "cycle_model_sort", "cycle_task_sort", "fix_loops", "fix", "look_task",
            "view_pattern_sheet", "edit_world_scene", "open_world_location", "move_world_node", "map_zoom_key", "map_side_toggle",
            "map_visibility_toggle", "parts", "parts_economy", "play_start", "archetype", "toggle_war", "toggle_rival", "edit_faction",
        )
        if action in typing_blocked and isinstance(self.focused, (Input, TextArea)):
            return False
        if action in ("stop_evolution", "new_era") and not self.maintainer:
            return False
        return True

    def has_unsaved_changes(self):
        for selector in ("#data-form", "#world-form", "#music-form"):
            try:
                if self.query_one(selector, Form).is_dirty():
                    return True
            except NoMatches:
                pass
        if self.constant_picked:
            entry = self._entry(self.constant_picked)
            if entry is not None:
                try:
                    current = self.query_one("#const-text", TextArea).text if entry.multiline() else self.query_one("#const-value", Input).value
                    if current != entry.value:
                        return True
                except NoMatches:
                    pass
        if self.string_picked is not None:
            entry = self.strings_table.get(self.string_picked, {})
            try:
                for language in strings.LANGUAGES:
                    if self.query_one("#string-" + language, TextArea).text != str(entry.get(language, "")):
                        return True
            except NoMatches:
                pass
        return False

    def action_quit(self):
        if self.has_unsaved_changes():
            self.push_screen(ConfirmScreen("You have unsaved changes. Quit anyway?"), lambda yes: self.exit() if yes else None)
        else:
            self.exit()

    def _set_loading(self, selector, value):
        if not self.is_mounted:
            return
        try:
            self.query_one(selector).loading = value
        except NoMatches:
            pass

    def action_help(self):
        self.push_screen(HelpScreen())

    @on(TabbedContent.TabActivated)
    def _focus_tab(self, event):
        """Focus moves into the tab, so its keys show in the footer."""
        pane_id = event.pane.id
        try:
            if pane_id in PARENT_SUB_TABS:
                pane_id = self.query_one(PARENT_SUB_TABS[pane_id], TabbedContent).active
            target = TAB_FOCUS.get(pane_id)
            if target:
                self.query_one(target).focus()
        except NoMatches:
            return
        if pane_id == "world" and not self.world:
            self._open_first_sector()

    # --- Godot ---

    def _godot_status(self, text):
        self.sub_title = "development tool · " + text

    @work(thread=True, exclusive=True, group="bridge")
    def start_bridge(self):
        self.call_from_thread(self._godot_status, "starting Godot...")
        try:
            self.bridge = self.bridge_factory()
            version = self.bridge.call("ping")["godot"]
        except (BridgeError, OSError) as error:
            problem = tasks.godot_problem() or tasks.display_problem()
            self.call_from_thread(self._set_summary, "[red]Godot did not start.[/red] %s" % escape(problem or str(error))
                                  + "\n(docs/GETTING_STARTED.md, Requirements; then restart the tool)")
            self.call_from_thread(self._godot_status, "Godot did not start")
            return
        self.call_from_thread(self._godot_status, "Godot %s" % version)
        try:
            self.user_dir = self.bridge.call("user_dir")["path"]
            tasks.set_user_dir(self.user_dir)  # Godot's answer for every part of the tool
        except BridgeError:
            pass
        self.call_from_thread(self._show_status)
        self._check_all()
        self._refresh_models()
        self._refresh_views()
        self._refresh_parts()
        self._refresh_look()

    def restart_bridge(self):
        """After Constants.gd changes: the autoload Godot runs has the old values."""
        old, self.bridge = self.bridge, None
        if old is not None:
            old.close()
        self.start_bridge()

    def ask(self, command, **args):
        if self.bridge is None:
            raise BridgeError("Godot is still starting")
        bridge = self.bridge
        try:
            return bridge.call(command, **args)
        except BridgeError as error:
            alive = getattr(bridge, "alive", None)
            if alive is not None and not alive() and self.bridge is bridge:
                self.bridge = None  # A hung or crashed Godot: start a new one rather than leave every call failing
                try:
                    self.call_from_thread(self.start_bridge)
                except RuntimeError:  # Already on the app's thread
                    self.start_bridge()
                raise BridgeError("%s\nGodot is starting again; try again once the status says it is up." % error)
            raise

    def on_unmount(self):
        if self.bridge is not None:
            self.bridge.close()

    @property
    def saved_text(self):
        """The newest save ctrl+u would undo, or None."""
        return self.undo_stack[-1] if self.undo_stack else None

    def _undo_point(self, files, reload):
        """`files`: [(path, its text before the save, None: it was not there)], put back by ctrl+u;
        each ctrl+u goes one save further back (UNDO_DEPTH)."""
        self.undo_stack.append((files, reload))
        del self.undo_stack[:-UNDO_DEPTH]
        self._recheck()  # Every save: the Overview's problems follow it

    def _recheck(self):
        """The Overview's full check, from the app's thread or a worker's."""
        try:
            self.call_from_thread(self.check_all_worker)
        except RuntimeError:  # Already on the app's thread
            self.check_all_worker()

    def action_undo_save(self):
        if not self.undo_stack:
            self.notify("No save to undo")
            return
        files, reload = self.undo_stack.pop()
        for path, text in files:
            if text is None:  # It did not exist before the save
                if os.path.exists(file_path(path)):
                    os.remove(file_path(path))
                folder = os.path.dirname(file_path(path))
                while folder.startswith(tasks.ROOT + os.sep) and os.path.isdir(folder) and not os.listdir(folder):
                    os.rmdir(folder)  # A folder made with it
                    folder = os.path.dirname(folder)
            else:
                os.makedirs(os.path.dirname(file_path(path)), exist_ok=True)  # A deleted body's folder
                write_text(path, text)
        left = len(self.undo_stack)
        self.notify("Put back %s as %s%s" % (", ".join(os.path.basename(path) for path, _ in files), "it was" if len(files) == 1 else "they were",
                                            "; ctrl+u again undoes the save before (%d more)" % left if left else ""))
        reload()

    # --- Overview ---

    def _set_summary(self, text):
        if not self.is_mounted:
            return
        try:
            self.query_one("#summary", Static).update(text)
        except NoMatches:
            pass

    def action_check_all(self):
        self.check_all_worker()

    @work(thread=True, exclusive=True, group="check")
    def check_all_worker(self):
        self._check_all()

    def _check_all(self):
        problems = []
        try:
            sections = self.ask("validate", sections=True)  # Every rule the game's validator has
        except BridgeError as error:
            self.call_from_thread(self._show_problems, [("", "", "Check failed: %s" % error)], self._git_changes())
            return
        for section in sections:
            self.call_from_thread(self._set_summary, "Checking %s..." % section)
            try:
                for problem in self.ask("validate", section=section):
                    problems.append((section, problem["file"], problem["problem"]))
            except BridgeError as error:
                problems.append((section, "", "Check failed: %s" % error))
        changed = self._git_changes()
        self.call_from_thread(self._show_problems, problems, changed)
        if self.outside_checks:
            self.setup = tasks.setup_problems()
            self.catalog = catalog_stale()
            self.stale_shaders = self._stale_shaders()
            self.call_from_thread(self._show_problems, problems, changed)

    @staticmethod
    def _git_changes():
        try:
            out = subprocess.run(["git", "status", "--porcelain", "--", "schema", "database", "tools/data/ship_designs", "tools/data/part_designs", "assets", "scenes", "src/autoload/Constants.gd"],
                                 cwd=tasks.ROOT, capture_output=True, text=True, timeout=20).stdout
        except (OSError, subprocess.TimeoutExpired):
            return []
        return [line[3:] for line in out.splitlines() if line.strip()]

    @staticmethod
    def _starters_stale():
        import sys
        sys.path.insert(0, os.path.join(tasks.ROOT, "tools"))
        try:
            import material_library
            return material_library.starters_stale()
        except OSError:
            return False

    def _show_problems(self, problems, changed):
        self.problems = problems
        table = self.query_one("#problems", DataTable)
        table.clear()
        for row in problems:
            table.add_row(*[escape(str(cell)) for cell in row])
        stale = [row.name for row in self.model_rows if row.stale]
        lines = ["[green]Every content rule holds.[/green]" if not problems else "[red]%s[/red] (below)." % plural(len(problems), "problem")]
        if stale:
            lines.append("[yellow]Changed in Blender since the last import:[/yellow] %s (5 Art & Audio > Models: i)" % ", ".join(stale))
        if any(section == "sounds" and "should" in problem and "loop" in problem for section, _, problem in problems):
            lines.append("[yellow]Sounds that loop wrong for their slot:[/yellow] l sets their import loop setting")
        if self._starters_stale():
            lines.append("[yellow]The material library changed since the starter .blends were built:[/yellow] Tools: starters")
        if any("run apply_laws" in problem for _, _, problem in problems):
            lines.append("[yellow]Part stats are not what their law genes give:[/yellow] a runs apply_laws (edit law_genes, not the stats)")
        if any("refit_archetypes" in problem for _, _, problem in problems):
            lines.append("[yellow]Archetypes are not what their genomes give:[/yellow] f runs refit_archetypes")
        if self.catalog:
            lines.append("[yellow]tools/data/CATALOG.md is out of date[/yellow] (%s): f compiles archetypes & catalog" % escape(
                ", ".join(self.catalog[:2]) + (" ..." if len(self.catalog) > 2 else "")))
        if self.stale_shaders:
            lines.append("[yellow]Shaders out of date with shader_common.glsl:[/yellow] %s (y syncs shader blocks)" % escape(", ".join(self.stale_shaders)))
        for problem in self.setup:
            lines.append("[red]Setup:[/red] " + escape(problem))
        lines.append("Content changed since the last commit: %s%s" % (plural(len(changed), "file"),
                                                                    (": " + ", ".join(changed[:6]) + (" ..." if len(changed) > 6 else "")) if changed else ""))
        self._set_summary("\n".join(lines))

    def action_open_problem(self):
        """The picked problem's file, where it is edited: World for a sector/layout, Models for a model, else Data."""
        table = self.query_one("#problems", DataTable)
        if not self.problems or table.cursor_row is None or table.cursor_row >= len(self.problems):
            return
        section, path, problem_text = self.problems[table.cursor_row]
        if not path:
            self.notify("This problem is not in one file", severity="warning")
            return
        if path.startswith(SECTORS_DIR) and path.endswith(".tscn"):
            sector = os.path.basename(os.path.dirname(path))
            layout_path = SECTORS_DIR + "%s/%s_layout.tscn" % (sector, sector)
            if path.endswith("_layout.tscn"):
                needle = ""
                match = re.search(r"(?:Haven(?: id)?|Beacon)\s+'([^']+)'", problem_text or "")
                if match:
                    needle = match.group(1)
                else:
                    econ_match = re.match(r"^(.+?)\s+sells\s+", problem_text or "")
                    if econ_match:
                        needle = econ_match.group(1).strip()

                def go_layout():
                    self._activate_tab("world")
                    self.load_sector(sector, path, ".", find_needle=needle)
                self._guard_world_dirty(sector, go_layout)
            else:
                def go_scene():
                    self._activate_tab("world")
                    self.load_sector(sector, layout_path, SCENE)
                self._guard_world_dirty(sector, go_scene)
        elif section == "models" or path.endswith(".tscn"):
            self._activate_tab("models-tab")
            for index, row in enumerate(self.model_rows):
                if row.scene == path:
                    self.query_one("#models", DataTable).move_cursor(row=index)
        else:
            if path.startswith("res://database/compiled/parts/"):
                stem = os.path.basename(path)[len("preset_"):-len(".tres")]
                path = "res://tools/data/part_designs/design_%s.tres" % stem
            elif path.startswith("res://database/compiled/archetypes/ships/"):
                stem = os.path.basename(path)[len("preset_ship_archetype_"):-len(".tres")]
                path = "res://tools/data/ship_designs/design_%s.tres" % stem
            elif path.startswith("res://database/compiled/archetypes/agents/"):
                stem = os.path.basename(path)[len("agent_archetype_"):-len(".tres")]
                path = "res://tools/data/ship_designs/design_%s.tres" % stem
            self.open_in_data(path)

    @on(DataTable.RowSelected, "#problems")
    def _problem_selected(self, _event):
        self.action_open_problem()

    def action_fix_loops(self):
        self.run_task(tasks.TASKS_BY_KEY["fix_loops"], {})

    def action_fix(self, key):
        """A task that puts derived data right (apply_laws, refit_archetypes, classify_presets); the check runs again after."""
        self.run_task(tasks.TASKS_BY_KEY[key], {})

    # --- Models ---

    def action_refresh_models(self):
        self.refresh_models_worker()

    @work(thread=True, exclusive=True, group="models")
    def refresh_models_worker(self):
        self._refresh_models()

    def _refresh_models(self):
        try:
            report = self.ask("models")
        except BridgeError as error:
            self.call_from_thread(self.notify, "Models: %s" % error, severity="error")
            return
        self._models_report = report
        self.call_from_thread(self._show_models, models.rows(report, self.model_sort))

    def action_cycle_model_sort(self):
        modes = models.SORT_MODES
        self.model_sort = modes[(modes.index(self.model_sort) + 1) % len(modes)]
        if self._models_report is not None:
            self._show_models(models.rows(self._models_report, self.model_sort))
        elif self.model_rows:
            self._show_models(models.sort_rows(self.model_rows, self.model_sort))
        labels = {"kind": "kind", "name": "name (A-Z)", "date": "date (newest first)"}
        self.notify("Models sorted by %s" % labels[self.model_sort])

    def action_find_models(self):
        self.query_one("#models-filter", Input).focus()

    @on(Input.Changed, "#models-filter")
    def _models_filtered(self, _event):
        self._render_models()

    @staticmethod
    def _model_status_markup(status):
        if status == "OK":
            return "[green]OK[/green]"
        if status in ("re-import", "not imported"):
            return "[yellow]%s[/yellow]" % escape(status)
        return "[red]%s[/red]" % escape(status)

    def _show_models(self, rows):
        self.model_rows = rows
        self._render_models()

    def _render_models(self):
        try:
            words = self.query_one("#models-filter", Input).value.lower().split()
        except NoMatches:
            words = []
        shown = []
        for row in self.model_rows:
            haystack = " ".join((row.name, row.kind, row.source, row.status)).lower()
            if words and not all(word in haystack for word in words):
                continue
            shown.append(row)
        self._shown_model_rows = shown
        table = self.query_one("#models", DataTable)
        table.clear()
        for row in shown:
            modified = datetime.fromtimestamp(row.mtime).strftime("%Y-%m-%d %H:%M") if row.mtime > 0 else "-"
            table.add_row(row.name, row.kind, row.source, modified,
                          str(row.lods) if row.glb else "-", "yes" if row.hit else "-", str(len(row.users)),
                          self._model_status_markup(row.status), key=row.row_key)
        self._show_model_detail()

    def _current_model(self):
        table = self.query_one("#models", DataTable)
        if not self._shown_model_rows or table.cursor_row is None or table.cursor_row >= len(self._shown_model_rows):
            return None
        return self._shown_model_rows[table.cursor_row]

    @on(DataTable.RowHighlighted, "#models")
    def _show_model_detail(self, _event=None):
        row = self._current_model()
        if row is None:
            return
        where = row.scene if row.scene else (row.script.replace("res://", "") if row.script else "(not imported yet)")
        lines = ["[b]%s[/b]  %s" % (row.name, where)]
        if row.glb:
            lines.append("Model: %s%s" % (row.glb, ("  (source %s)" % os.path.relpath(row.blend, tasks.ROOT)) if row.blend else ""))
        elif row.blend:
            lines.append("Source: %s  (press i to import, o to open in Blender)" % os.path.relpath(row.blend, tasks.ROOT))
        elif row.placeholder and row.kind == "equipment":
            lines.append("Primitive placeholder in Constants.PART_FORMS (press f to edit shape)")
        elif not row.scene and row.script:
            lines.append("Procedural model built in code: %s" % row.script.replace("res://", ""))
        lines.append("Used by: " + (", ".join(user.replace("res://", "") for user in row.users) if row.users else "nothing"))
        if row.carries_line():
            lines.append(row.carries_line())
        for problem in row.problems:
            lines.append("[red]- %s[/red]" % escape(problem))
        self.query_one("#model-detail", Static).update("\n".join(lines))

    def open_placeholder_form(self, row):
        """The Constants tab at a placeholder's shape: its family's entry in HULL_FORMS (a weapon
        platform: PLATFORM_FORM) or its form's in STATION_FORMS, the cursor on it."""
        if not row.placeholder:
            self.notify("%s is a model, not a placeholder: open it in Blender (o)" % row.name, severity="warning")
            return
        if row.kind == "station":
            name, key = "STATION_FORMS", row.name
        elif row.kind == "equipment":
            name, key = "PART_FORMS", row.name
        elif row.name.startswith("platform"):
            name, key = "PLATFORM_FORM", None
        else:
            name, key = "HULL_FORMS", row.name.rsplit("_", 1)[0]
        self._activate_tab("constants")
        self._show_constant(name, "[dim]%s's shape: change it, ctrl+s, then s on the Models tab shows it.[/dim]" % row.name)
        entry = self._entry(name)
        if entry is not None and entry.multiline() and key:
            lines = entry.value.split("\n")
            at = next((index for index, line in enumerate(lines) if line.lstrip().startswith('"%s":' % key)), 0)
            text_area = self.query_one("#const-text", TextArea)
            text_area.cursor_location = (at, 0)
            text_area.scroll_cursor_visible(center=True)
            text_area.focus()

    def action_toggle_field_rock(self):
        """Puts the picked rock in the asteroid fields (Constants.FIELD_ROCK_MODELS) or takes it out."""
        row = self._current_model()
        if row is None or row.kind != "rock":
            self.notify("Pick a rock (kind rock) first", severity="warning")
            return
        listed = [r.scene for r in self.model_rows if r.kind == "rock" and r.users]
        if row.scene in listed:
            if len(listed) == 1:
                self.notify("The fields need one rock at least", severity="error")
                return
            listed.remove(row.scene)
        else:
            listed.append(row.scene)
        self.constant_worker("FIELD_ROCK_MODELS", rock_list_text(sorted(listed)))

    def action_model(self, what):
        row = self._current_model()
        if row is None:
            if what == "import":
                self._ask_task(tasks.TASKS_BY_KEY["import_model"])
            return
        if what == "form":
            self.open_placeholder_form(row)
            return
        if row.kind == "rock" and what != "open":
            self.notify("A rock is a .glb: f puts it in the asteroid fields or takes it out", severity="warning")
            return
        if what == "sheet":
            if not row.scene:
                self.notify("%s has not been imported yet: press i to import it first" % row.name, severity="warning")
                return
            self.run_task(tasks.TASKS_BY_KEY["model_sheet"], {"scene": row.scene.replace("res://", "")})
            return
        target = row.import_target()
        if row.placeholder or target is None:
            self.notify("%s is built in code (%s): nothing to %s" % (row.name, row.source, what), severity="warning")
            return
        if what == "import":
            self.run_task(tasks.TASKS_BY_KEY["import_model"], {"model": target, "kind": row.kind, "ratio": "0.7", "levels": "3"})
        elif what == "open":
            if row.blend is None:
                self.notify("%s has no .blend beside its .glb" % row.name, severity="warning")
                return
            self.run_task(tasks.TASKS_BY_KEY["open_blender"], {"model": target}, wait=False)

    def open_in_editor(self, scene):
        """The Godot editor at `scene` (res://), detached: the menu stays usable while it is open."""
        if not scene:
            self.notify("No scene to open", severity="warning")
            return
        problem = tasks.godot_problem()
        if problem:
            self.notify(problem, severity="error")
            return
        self.editor_starter(tasks.godot("-e", scene))
        self.notify("Opening %s in the Godot editor; ctrl+r here reads it again after you save there" % scene.replace("res://", ""))

    @staticmethod
    def _start_editor(command):
        subprocess.Popen(command, cwd=tasks.ROOT, env=tasks.environment(), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)

    def action_edit_model_scene(self):
        row = self._current_model()
        if row is not None:
            if not str(row.scene).endswith(".tscn"):
                if row.placeholder and row.kind == "equipment":
                    self.notify("%s is a primitive placeholder: press f to edit PART_FORMS" % row.name, severity="warning")
                elif row.script:
                    self.notify("%s is built in code (%s)" % (row.name, row.script.replace("res://", "")), severity="warning")
                else:
                    self.notify("%s has no scene yet: press i to import it first" % row.name, severity="warning")
                return
            self.open_in_editor(row.scene)

    def action_edit_world_scene(self):
        """The picked body's own scene, else the sector scene for its bodies, else the layout for markers."""
        picked = self.world.get("picked", ".") if self.world else None
        if picked is None:
            return
        node = self.world.get("nodes", {}).get(picked, {})
        if picked.startswith(SCENE):
            self.open_in_editor(node.get("scene") or self.world.get("scene"))
        else:
            self.open_in_editor(self.world.get("path"))

    def action_new_model(self):
        self._ask_task(tasks.TASKS_BY_KEY["new_model"])

    # --- Data ---

    def action_find_data(self):
        self.query_one("#data-filter", Input).focus()

    @on(Input.Changed, "#data-filter")
    def _data_filtered(self, _event):
        self._fill_data_tree()

    def _fill_data_tree(self):
        try:
            words = self.query_one("#data-filter", Input).value.lower().split()
        except NoMatches:
            words = []
        tree = self.query_one("#data-tree", Tree)
        tree.clear()
        for kind in data.KINDS:
            files = kind.files()
            if words:
                files = [path for path in files if all(word in (kind.title + " " + path).lower() for word in words)]
                if not files:
                    continue
            node = tree.root.add("%s (%d)" % (kind.title, len(files)), data={"kind": kind.key}, expand=bool(words))
            for path in files:
                node.add_leaf(os.path.basename(path)[:-len(".tres")], data={"kind": kind.key, "path": path})

    @on(Tree.NodeSelected, "#data-tree")
    def _file_picked(self, event):
        info = event.node.data or {}
        if "path" in info:
            self.load_file(info["path"])
        elif "kind" in info:
            kind = data.KINDS_BY_KEY[info["kind"]]
            self.query_one("#data-form", Form).title("[b]%s[/b]  %s\n%s" % (kind.title, kind.folder(), kind.about))

    @work(thread=True, exclusive=True, group="form")
    def load_file(self, path, result=None):
        self.call_from_thread(self._set_loading, "#data-form", True)
        try:
            schema = self.ask("schema", path=path)
            read = self.ask("read", path=path)
        except BridgeError as error:
            self.call_from_thread(self.notify, "%s: %s" % (path, error), severity="error")
            return
        finally:
            self.call_from_thread(self._set_loading, "#data-form", False)
        self.call_from_thread(self._show_file, path, schema, read, result)

    def _show_file(self, path, schema, read, result):
        self.open_file = path
        kind = data.kind_of(path)
        form = self.query_one("#data-form", Form)
        title = "[b]%s[/b] · %s  [dim](%s%s)[/dim]" % (os.path.basename(path), path, schema["class"], (", " + kind.title) if kind else "")
        form.show(title, schema["fields"], read["values"], schema.get("script", ""))
        form.result(result)
        self.named_in_worker(path, title, bool(kind and kind.by_name))

    @work(thread=True, exclusive=True, group="named-in")
    def named_in_worker(self, path, title, by_name=False):
        """Who names the open file (data.references, ~0.3 s), added to its form's title when found."""
        users = data.references(path, by_name=by_name)
        self.call_from_thread(self._show_named_in, path, title, users)

    def _show_named_in(self, path, title, users):
        if self.open_file != path:
            return  # Another file was opened meanwhile
        shown = ", ".join(os.path.basename(user) for user in users[:NAMED_IN_SHOWN]) + (" ..." if len(users) > NAMED_IN_SHOWN else "")
        self.query_one("#data-form", Form).title(title + ("\n[dim]Named in %s: %s[/dim]" % (plural(len(users), "file"), shown) if users else
                                                         "\n[dim]Named in no other file.[/dim]"))

    def action_save_file(self):
        if self.open_file is None:
            return
        try:
            values = self.query_one("#data-form", Form).changes()
        except ValueError as error:
            self.notify("Not saved: %s" % error, severity="error")
            return
        if not values:
            self.notify("Nothing changed")
            return
        self.save_worker(self.open_file, values)

    @work(thread=True, exclusive=True, group="form")
    def save_worker(self, path, values):
        before = read_text(path)
        undo_entries = [(path, before)]
        synced = []
        try:
            if path.startswith(LOCATIONS_DIR) and "connections" in values:
                this_id = os.path.basename(path)[:-len(".tres")]
                old_vals = self.ask("read", path=path).get("values", {})
                old_conns = set(old_vals.get("connections") or [])
                new_conns = set(values["connections"] or [])
                added = sorted(new_conns - old_conns)
                removed = sorted(old_conns - new_conns)
                for other_id in added + removed:
                    other_path = LOCATIONS_DIR + other_id + ".tres"
                    if not os.path.exists(file_path(other_path)):
                        continue
                    other_before = read_text(other_path)
                    other_conns = list(self.ask("read", path=other_path).get("values", {}).get("connections") or [])
                    changed_other = False
                    if other_id in added and this_id not in other_conns:
                        other_conns.append(this_id)
                        changed_other = True
                    elif other_id in removed and this_id in other_conns:
                        other_conns = [c for c in other_conns if c != this_id]
                        changed_other = True
                    if changed_other:
                        undo_entries.append((other_path, other_before))
                        self.ask("write", path=other_path, values={"connections": other_conns})
                        synced.append(other_id)
            elif path.startswith(FACTIONS_DIR) and ("enemies" in values or "rivals" in values):
                this_id = os.path.basename(path)[:-len(".tres")]
                old_vals = self.ask("read", path=path).get("values", {})
                # Keep the edited faction itself mutually exclusive between enemies and rivals
                if "enemies" in values:
                    added_enemies = set(values["enemies"] or []) - set(old_vals.get("enemies") or [])
                    if added_enemies:
                        cur_rivals = list(values.get("rivals", old_vals.get("rivals") or []))
                        cleaned = [f for f in cur_rivals if f not in added_enemies]
                        if cleaned != cur_rivals or "rivals" in values:
                            values["rivals"] = cleaned
                if "rivals" in values:
                    added_rivals = set(values["rivals"] or []) - set(old_vals.get("rivals") or [])
                    if added_rivals:
                        cur_enemies = list(values.get("enemies", old_vals.get("enemies") or []))
                        cleaned = [f for f in cur_enemies if f not in added_rivals]
                        if cleaned != cur_enemies or "enemies" in values:
                            values["enemies"] = cleaned
                other_updates = {}
                for field in ("enemies", "rivals"):
                    if field not in values:
                        continue
                    old_set = set(old_vals.get(field) or [])
                    new_set = set(values[field] or [])
                    for other_id in sorted(new_set - old_set):
                        other_updates.setdefault(other_id, []).append((field, True))
                    for other_id in sorted(old_set - new_set):
                        other_updates.setdefault(other_id, []).append((field, False))
                for other_id, ops in other_updates.items():
                    other_path = FACTIONS_DIR + other_id + ".tres"
                    if not os.path.exists(file_path(other_path)):
                        continue
                    other_before = read_text(other_path)
                    other_vals = self.ask("read", path=other_path).get("values", {})
                    write_other = {}
                    for field, is_add in ops:
                        cur = list(write_other.get(field, other_vals.get(field) or []))
                        if is_add and this_id not in cur:
                            cur.append(this_id)
                            write_other[field] = cur
                            opp = "rivals" if field == "enemies" else "enemies"
                            opp_cur = list(write_other.get(opp, other_vals.get(opp) or []))
                            if this_id in opp_cur:
                                write_other[opp] = [f for f in opp_cur if f != this_id]
                        elif not is_add and this_id in cur:
                            write_other[field] = [f for f in cur if f != this_id]
                    if write_other:
                        undo_entries.append((other_path, other_before))
                        self.ask("write", path=other_path, values=write_other)
                        synced.append(other_id)
            result = self.ask("write", path=path, values=values)
        except BridgeError as error:
            for u_path, u_text in undo_entries:
                if u_text is not None:
                    write_text(u_path, u_text)
            self.call_from_thread(self.notify, "Not saved: %s" % error, severity="error")
            return
        self._undo_point(undo_entries, lambda: self.load_file(path))
        if path.startswith("res://tools/data/ship_designs/"):
            self.call_from_thread(self.notify, "Saved %s — press f on Overview (refit_archetypes) to recompile" % os.path.basename(path), severity="warning", timeout=8)
        elif path.startswith("res://tools/data/part_designs/"):
            self.call_from_thread(self.notify, "Saved %s — press a on Overview (apply_laws) to recompile" % os.path.basename(path), severity="warning", timeout=8)
        elif synced:
            label = "synced mutual diplomacy" if path.startswith(FACTIONS_DIR) else "synced reciprocal connections"
            self.call_from_thread(self.notify, "Saved %s (%s: %s)" % (os.path.basename(path), label, ", ".join(synced)))
        else:
            self.call_from_thread(self.notify, "Saved %s (%s)" % (os.path.basename(path), ", ".join(sorted(values))))
        self.load_file(path, result)

    def action_reload_file(self):
        if self.open_file is not None:
            self.load_file(self.open_file)

    def action_new_file(self):
        node = self.query_one("#data-tree", Tree).cursor_node
        info = (node.data or {}) if node is not None else {}
        kind = data.KINDS_BY_KEY.get(info.get("kind", ""))
        if kind is None or not kind.can_create():
            self.notify("Pick a kind (or a file of it) that takes new files", severity="warning")
            return
        source = info.get("path") or (kind.files()[0] if kind.files() else None)
        if kind.copies and source is None:
            self.notify("Nothing of this kind to copy", severity="warning")
            return
        title = ("New %s: a copy of %s; its name" % (kind.title, os.path.basename(source))) if kind.copies \
            else "New %s: its file name (and template_id)" % kind.title

        def made(name):
            if name:
                self.create_worker(kind, name, source if kind.copies else None)
        self.push_screen(NameScreen(title, kind.prefix + "lower_case_name"), made)

    def action_delete_file(self):
        node = self.query_one("#data-tree", Tree).cursor_node
        info = (node.data or {}) if node is not None else {}
        kind, path = data.KINDS_BY_KEY.get(info.get("kind", "")), info.get("path")
        if kind is None or not path:
            self.notify("Pick a file to delete", severity="warning")
            return
        if not kind.can_create():
            self.notify("%s are not deleted here (%s)" % (kind.title, kind.about or "a fixed set"), severity="warning")
            return
        users = data.references(path, by_name=kind.by_name)
        if users:
            self.notify("Not deleted: %s is still named in %s%s" % (os.path.basename(path), ", ".join(user.replace("res://", "") for user in users[:4]),
                                                                    " and %d more" % (len(users) - 4) if len(users) > 4 else ""), severity="error")
            return

        saves = data.saves_naming(path)
        question = "Delete %s? Nothing names it." % path.replace("res://", "")
        if saves:
            question = ("Delete %s? Nothing in the project names it, but the local save%s %s do%s: %s load%s with it put right "
                        "(SaveRepair: a hull becomes the start's, parts and cargo are dropped, a home moves to the start's)." % (
                            path.replace("res://", ""), "s" if len(saves) > 1 else "", ", ".join(saves), "" if len(saves) > 1 else "es",
                            "they" if len(saves) > 1 else "it", "" if len(saves) > 1 else "s"))

        def answered(yes):
            if not yes:
                return
            before = read_text(path)
            os.remove(file_path(path))
            self._undo_point([(path, before)], self._fill_data_tree)
            self._fill_data_tree()
            self.query_one("#data-form", Form).clear("[b]Deleted[/b]  %s\n[dim]ctrl+u puts it back.[/dim]" % path)
            self.notify("Deleted %s; ctrl+u puts it back" % path)
        self.push_screen(ConfirmScreen(question), answered)

    @work(thread=True, group="form")
    def create_worker(self, kind, name, copy_from=None):
        path = kind.new_path(name)
        try:
            if copy_from:
                result = self.ask("create", path=path, copy_from=copy_from)
            else:
                result = self.ask("create", path=path, script=kind.script, values={"template_id": name})
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not made: %s" % error, severity="error")
            return
        self.call_from_thread(self._fill_data_tree)
        self.call_from_thread(self.notify, "Made %s" % path)
        self.load_file(path, result)

    # --- Archetypes and factions ---

    def action_refresh_views(self):
        self.refresh_views_worker()

    @work(thread=True, exclusive=True, group="views")
    def refresh_views_worker(self):
        self._refresh_views()

    def _refresh_views(self):
        try:
            archetypes = self.ask("archetypes")
            factions = self.ask("factions")
        except BridgeError as error:
            self.call_from_thread(self.notify, "Views: %s" % error, severity="error")
            return
        self.call_from_thread(self._show_views, archetypes, factions)

    def _show_views(self, archetypes, factions):
        archetypes["archetypes"].sort(key=lambda design: archetype_order(design["name"]))
        self.characters = {d["name"]: (d["character"].get("name", ""), d["character"].get("summary", ""))
                           for d in archetypes["archetypes"] if d.get("character")}
        self.archetype_view, self.faction_view = archetypes, factions
        self._show_archetypes()
        self._show_factions()

    def _show_archetypes(self):
        table = self.query_one("#archetypes", DataTable)
        row = table.cursor_row
        table.clear()
        for design in self.archetype_view["archetypes"]:
            if "error" in design:
                table.add_row(design["name"], "", "[red]%s[/red]" % design["error"], *[""] * 13, key=design["name"])
                continue
            slots = design["slots"]
            table.add_row(
                design["name"], self.characters.get(design["name"], ("",))[0], design["role"], design["temperament"], "%.1f" % design["length"], "%.1f" % (design["mass"] / 1000.0),
                "%d" % design["hull"],
                "%d" % design["top_speed"] + (" (%d)" % design["burst_speed"] if design["burst_speed"] > design["top_speed"] + 0.5 else ""),
                "%.0f" % design["accel"], "%.1f" % design["gun_dps"], "%d" % design["cargo"],
                "%d/%d/%d+%d" % tuple(slots), "%d" % design["value"], str(design["lives"]), "%+.2f" % design["fitness"],
                ", ".join(design["flown_by"]) or "[yellow]nobody[/yellow]", key=design["name"])
        if row is not None and row < table.row_count:
            table.move_cursor(row=row)
        self._show_archetype_detail()

    def _current_archetype(self):
        table = self.query_one("#archetypes", DataTable)
        designs = self.archetype_view["archetypes"]
        if not designs or table.cursor_row is None or table.cursor_row >= len(designs):
            return None
        return designs[table.cursor_row]

    @on(DataTable.RowHighlighted, "#archetypes")
    def _show_archetype_detail(self, _event=None):
        design = self._current_archetype()
        if design is None or "error" in design:
            return
        lines = ["[b]%s[/b]  %s, %s%s  ·  skill %.2f  ·  %s" % (
            design["name"], design["role"], design["temperament"], (" (" + ", ".join(design["traits"]) + ")") if design["traits"] else "",
            design["skill"], design["scene"].replace("res://", ""))]
        lines += character_lines(design.get("character") or {}, characters.prices().get(design["name"]))
        lines.append("Fit: " + ", ".join("%s [dim]%s[/dim]" % (part["name"], part["kind"]) for part in design["parts"]) if design["parts"] else "Fit: none")
        lines.append("Power %.0f, regen %.1f/s · signature %.0f m" % (design["power"], design["regen"], design["signature"]))
        lines.append("[dim]Genes (bar: evolution's range; | its starting value):[/dim]")
        ranges = self.archetype_view["ranges"]
        for gene in sorted(ranges):
            low, high, default = ranges[gene]
            value = design["behavior"].get(gene)
            if value is None:
                lines.append("  %-13s %s  [dim](not set: %s)[/dim]" % (gene, "." * GENE_BAR, default))
            else:
                lines.append("  %-13s %s  %.2f  [dim](%s .. %s)[/dim]" % (gene, gene_bar(value, low, high, default), value, low, high))
        self.query_one("#archetype-detail", Static).update("\n".join(lines))

    def action_archetype(self, what):
        design = self._current_archetype()
        if design is None:
            return
        if what == "sheet":
            self.run_task(tasks.TASKS_BY_KEY["model_sheet"], {"scene": design["scene"].replace("res://", "")})
        elif what == "duel":
            if self.duel_first is None:
                self.duel_first = design["name"]
                self.notify("%s picked: d on its opponent starts the duel (d on it again cancels)" % design["name"])
            elif self.duel_first == design["name"]:
                self.duel_first = None
                self.notify("Duel cancelled")
            else:
                first, self.duel_first = self.duel_first, None
                task = tasks.TASKS_BY_KEY["duel"]
                values = dict(task.defaults(tasks.load_last()), a=first, b=design["name"])
                self.run_task(task, values)
        elif what == "price":
            self.run_task(tasks.TASKS_BY_KEY["price_characters"], tasks.TASKS_BY_KEY["price_characters"].defaults(tasks.load_last()))
        elif what in ("design", "character"):
            if not design.get("character"):
                self.notify("%s has no ship design (tools/data/ship_designs/): pick_archetypes makes one" % design["name"], severity="warning")
                return
            self.open_in_data(design["character"]["path"])

    def open_in_data(self, path):
        self._activate_tab("data")
        self.load_file(path)
        try:
            tree = self.query_one("#data-tree", Tree)
            for group in tree.root.children:
                for leaf in group.children:
                    if (leaf.data or {}).get("path") == path:
                        group.expand()
                        self.call_after_refresh(tree.move_cursor, leaf)
                        return
        except NoMatches:
            pass

    def _faction(self, faction_id):
        return next((f for f in self.faction_view["factions"] if f["id"] == faction_id), None)

    def _show_factions(self):
        factions = self.faction_view["factions"]
        table = self.query_one("#factions", DataTable)
        table.clear()
        flag_defs = (("D", "distress"), ("E", "escorts"), ("W", "patrol_wages"), ("N", "no_standing"), ("S", "silent"),
                     ("O", "open_havens"), ("L", "outlaw"), ("G", "grey_market"), ("A", "loose_affiliation"),
                     ("H", "hive_growth"), ("C", "subcapitals"), ("U", "unrated_pilots"))
        for faction in factions:
            flags = "".join(letter for letter, key in flag_defs if faction.get(key))
            ships = sum(sum(int(n) for n in haven["ships"].values()) for haven in faction["havens"] if isinstance(haven["ships"], dict))
            table.add_row(swatch(faction.get("color")), faction["id"], faction.get("tag", "") or "-", faction.get("display_name", ""), swatch(faction.get("paint")),
                          "%+.2f" % faction.get("starting_standing", 0.0), flags or "-", str(len(faction.get("mix", {}))),
                          str(len(faction["havens"])), str(ships), str(traffic_count(faction)), key=faction["id"])
        wars = self.query_one("#wars", DataTable)
        wars.clear(columns=True)
        wars.add_column("", key="row")
        for faction in factions:
            wars.add_column(faction["id"], key=faction["id"])
        for faction in factions:
            cells = []
            for other in factions:
                if other["id"] == faction["id"]:
                    cells.append("[dim]—[/dim]")
                elif other["id"] in faction["at_war"]:
                    listed = other["id"] in faction.get("enemies", [])
                    cells.append("[red]WAR[/red]" + ("" if listed else " [dim](theirs)[/dim]"))
                elif other["id"] in faction.get("at_rival", []):
                    listed = other["id"] in faction.get("rivals", [])
                    cells.append("[yellow]RIVAL[/yellow]" + ("" if listed else " [dim](theirs)[/dim]"))
                else:
                    cells.append("[dim]·[/dim]")
            wars.add_row(faction["id"], *cells, key=faction["id"])
        ids = [f["id"] for f in factions]
        picked = self.faction_picked if self.faction_picked in ids else (ids[0] if ids else None)
        if picked:
            table.move_cursor(row=ids.index(picked))
        self._pick_faction(picked)

    @on(DataTable.RowHighlighted, "#factions")
    def _faction_highlighted(self, event):
        self._pick_faction(event.row_key.value)

    def _pick_faction(self, faction_id):
        faction = self._faction(faction_id) if faction_id else None
        self.faction_picked = faction_id
        havens = self.query_one("#havens", DataTable)
        havens.clear()
        self.query_one("#roster", Static).update("")
        if faction is None:
            return
        self.query_one("#roster", Static).update(roster_text(faction, self.characters))
        for index, haven in enumerate(faction["havens"]):
            ships = ", ".join("%s %s" % (n, kind) for kind, n in haven["ships"].items()) if isinstance(haven["ships"], dict) else ""
            havens.add_row(haven["sector"], haven["id"], haven["name"], ships, key=str(index))
        notes = []
        traffic = faction.get("traffic") or {}
        notes.append("Traffic: %s" % (", ".join("%d %s" % (n, kind or "any family") for kind, n in sorted(traffic.items()) if n)
                                      or "none") + " [dim](ships that travel and work the hotspot apart from the havens'; e: change it in Data)[/dim]")
        if faction.get("ship_scene"):
            notes.append("Flies its own hull: %s" % faction["ship_scene"].replace("res://", ""))
        if faction.get("territory"):
            notes.append("Territory %d m round its havens" % faction["territory"])
        if faction.get("salvage_as"):
            notes.append("Wrecks hold %s" % faction["salvage_as"])
        notes.append("[dim]Flags: D distress, E escorts, W patrol wages, N no standing (aliens), S silent, O open havens, L outlaw, G grey market, A loose affiliation, H hive growth, C subcapitals, U unrated pilots[/dim]")
        self.query_one("#faction-detail", Static).update("\n".join(notes))

    @on(DataTable.RowSelected, "#havens")
    def _haven_picked(self, event):
        self._open_haven(int(event.row_key.value))

    def _open_haven(self, index):
        faction = self._faction(self.faction_picked)
        if faction is None or index >= len(faction["havens"]):
            return
        haven = faction["havens"][index]

        def go():
            self._activate_tab("world")
            self.load_sector(haven["sector"], haven["layout"], haven["node"])
        self._guard_world_dirty(haven.get("name") or haven["sector"], go)

    def action_project_search(self):
        def picked(result):
            if not result:
                return
            res_path = result["res"]
            rel = result["path"]
            if rel.startswith("scenes/levels/sectors/") and rel.endswith(".tscn"):
                sector = os.path.basename(os.path.dirname(rel))
                layout = SECTORS_DIR + "%s/%s_layout.tscn" % (sector, sector)

                def go():
                    self._activate_tab("world")
                    self.load_sector(sector, layout, "." if rel.endswith("_layout.tscn") else SCENE)
                self._guard_world_dirty(sector, go)
            elif rel == "database/strings/strings.json":
                self._activate_tab("strings-tab")
            elif rel == "src/autoload/Constants.gd":
                self._activate_tab("constants")
            elif rel.endswith(".tres") and any(res_path in kind.files() for kind in data.KINDS):
                self.open_in_data(res_path)
            else:
                self.notify("%s:%d" % (rel, result["line"]))
        self.push_screen(SearchScreen(), picked)

    def action_edit_faction(self):
        faction = self._faction(self.faction_picked)
        if faction is not None:
            self.open_in_data(faction["path"])

    def action_new_faction(self):
        def created(answer):
            if not answer:
                return
            self.create_faction_worker(answer)
        self.push_screen(FactionCreateScreen(), created)

    @work(thread=True, exclusive=True, group="views")
    def create_faction_worker(self, answer):
        fid = answer["id"]
        path = FACTIONS_DIR + fid + ".tres"
        if os.path.exists(file_path(path)):
            self.call_from_thread(self.notify, "Faction %s already exists" % fid, severity="error")
            return
        _, preset_vals = FACTION_PRESETS_BY_KEY.get(answer["preset"], ("", {}))
        values = dict(preset_vals)
        values["template_id"] = fid
        values["display_name"] = answer["display_name"]
        values["tag"] = answer["tag"]
        try:
            self.ask("create", path=path, script="res://schema/faction_template.gd", values=values)
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not created: %s" % error, severity="error")
            return
        self._undo_point([(path, None)], self.refresh_views_worker)
        self.call_from_thread(self.notify, "Created faction %s (%s); ctrl+u undoes" % (fid, answer["preset"]))
        self.call_from_thread(self._fill_data_tree)
        self._refresh_views()
        self.call_from_thread(self.open_in_data, path)

    def action_toggle_war(self):
        wars = self.query_one("#wars", DataTable)
        factions = self.faction_view["factions"]
        row, column = wars.cursor_coordinate.row, wars.cursor_coordinate.column - 1
        if not (0 <= row < len(factions) and 0 <= column < len(factions)) or row == column:
            self.notify("Pick a cell of two factions", severity="warning")
            return
        a, b = factions[row], factions[column]
        writes = {}
        if b["id"] in a["at_war"]:
            for f, other in ((a, b), (b, a)):
                if other["id"] in f.get("enemies", []):
                    writes[f["path"]] = {"enemies": [e for e in f.get("enemies", []) if e != other["id"]]}
            done = "Peace between %s and %s" % (a["id"], b["id"])
        else:
            for f, other in ((a, b), (b, a)):
                patch = {}
                enemies = list(f.get("enemies", []))
                if other["id"] not in enemies:
                    enemies.append(other["id"])
                    patch["enemies"] = enemies
                rivals = list(f.get("rivals", []))
                if other["id"] in rivals:
                    patch["rivals"] = [r for r in rivals if r != other["id"]]
                if patch:
                    writes[f["path"]] = patch
            done = "%s and %s are at war" % (a["id"], b["id"])
        self.factions_worker(writes, done)

    def action_toggle_rival(self):
        wars = self.query_one("#wars", DataTable)
        factions = self.faction_view["factions"]
        row, column = wars.cursor_coordinate.row, wars.cursor_coordinate.column - 1
        if not (0 <= row < len(factions) and 0 <= column < len(factions)) or row == column:
            self.notify("Pick a cell of two factions", severity="warning")
            return
        a, b = factions[row], factions[column]
        writes = {}
        if b["id"] in a.get("at_rival", []):
            for f, other in ((a, b), (b, a)):
                if other["id"] in f.get("rivals", []):
                    writes[f["path"]] = {"rivals": [r for r in f.get("rivals", []) if r != other["id"]]}
            done = "Cleared rivalry between %s and %s" % (a["id"], b["id"])
        else:
            for f, other in ((a, b), (b, a)):
                patch = {}
                rivals = list(f.get("rivals", []))
                if other["id"] not in rivals:
                    rivals.append(other["id"])
                    patch["rivals"] = rivals
                enemies = list(f.get("enemies", []))
                if other["id"] in enemies:
                    patch["enemies"] = [e for e in enemies if e != other["id"]]
                if patch:
                    writes[f["path"]] = patch
            done = "%s and %s are now rivals" % (a["id"], b["id"])
        self.factions_worker(writes, done)

    @work(thread=True, exclusive=True, group="views")
    def factions_worker(self, writes, done):
        """`writes`: {path: values}; all are saved, then checked; one ctrl+u puts them all back."""
        befores = [(path, read_text(path)) for path in writes]
        problems = []
        try:
            for path, values in writes.items():
                problems += self.ask("write", path=path, values=values)["new"]
        except BridgeError as error:
            for path, text in befores:
                write_text(path, text)
            self.call_from_thread(self.notify, "Not saved: %s" % error, severity="error")
            return
        self._undo_point(befores, self.refresh_views_worker)
        if problems:
            self.call_from_thread(self.notify, "%s, but the rules find: %s (ctrl+u undoes)" % (done, "; ".join(p["problem"] for p in problems)),
                                  severity="warning", timeout=10)
        else:
            self.call_from_thread(self.notify, done)
        self._refresh_views()
        self._check_all()

    # --- Special editors ---

    def specials(self, script, values=None):
        """{field: Special} for the file or node with `script`: buy lists, the starting kit, and
        fields picked from a list (ships, havens, factions, the body a marker rides with)."""
        out = self._specials(script, values)
        if os.path.basename(script or "").endswith("_marker.gd") and self.world:
            out["attached_to"] = Special(choices=[("", "(none: its place is its own)")] + [
                (thing["node"], "%s (%s)" % (thing["name"], thing["kind"])) for thing in self.world.get("things", [])])
        return out

    def _specials(self, script, values=None):
        name = os.path.basename(script or "")
        parts = self.parts_view
        commodities = {row["id"]: row for row in parts.get("commodities", [])}
        stock = {row["id"]: row for kind in ("weapons", "modules") for row in parts.get(kind, [])}  # The catalogue: the only parts
        havens = sorted({haven["id"]: haven["name"] for faction in self.faction_view.get("factions", []) for haven in faction["havens"]}.items())
        havens += sorted((haven["id"], haven["name"]) for haven in self.faction_view.get("neutral_havens", []))
        factions = [(f["id"], f.get("display_name", f["id"])) for f in self.faction_view.get("factions", [])]
        if name == "haven_marker.gd":
            sell_share = constant_number("PRICE_CARGO_SELL_SHARE", 0.8)

            def sale(key, factor):
                if key == "*":
                    return "anything not listed: %g x %g%% of base price" % (factor, round(sell_share * 100.0))
                row = commodities.get(key)
                return "pays %d WP a unit (%d x %g x %g), before standing" % (round(row["value"] * factor * sell_share), row["value"], factor, sell_share) if row else ""

            def charge(key, factor):
                row = commodities.get(key)
                return "charges %d WP a unit (%d x %g), before markup and standing" % (round(row["value"] * factor), row["value"], factor) if row else ""

            def made(pairs):
                return "Sells %d: the trade routes (4 Ships & Parts > Parts & Economy, t) show where they fetch more." % len(pairs) if pairs else "Sells nothing."

            def summary(pairs):
                if not pairs:
                    return "[yellow]Buys nothing: ships cannot sell their cargo here.[/yellow]"
                if "*" in pairs:
                    return "Buys every commodity (%s listed apart)." % (len(pairs) - 1)
                return "Buys only these %d; nothing else." % len(pairs)
            return {
                "buys": Special(pairs=[(key, "%s (%d WP)" % (row["name"], row["value"])) for key, row in sorted(commodities.items())],
                                default=1.0, about=sale, total=summary, any_key=("*", "* anything else")),
                "sells": Special(pairs=[(key, "%s (%d WP)" % (row["name"], row["value"])) for key, row in sorted(commodities.items())],
                                 default=1.0, about=charge, total=made),
                "ships": Special(pairs=factions, integer=True, default=4,
                                 total=lambda pairs: "%d ships stationed here." % sum(pairs.values()) if pairs else "No ships stationed here."),
                "prefer_role": Special(choices=[
                    ("", "(none)"),
                    ("prospector", "prospector (mining/industrial)"),
                    ("trader", "trader (logistics)"),
                    ("scavenger", "scavenger (industrial)"),
                    ("fighter", "fighter (combat)"),
                    ("raider", "raider (combat)"),
                    ("combat", "combat (hull line)"),
                    ("industrial", "industrial (hull line)"),
                    ("logistics", "logistics (hull line)"),
                    ("xeno", "xeno (hull line)"),
                ]),
                "faction": Special(choices=[("", "(none: neutral)")] + factions),
                "model": Special(choices=[(row.scene, "%s  %s" % (os.path.basename(row.scene)[:-5], row.scene.replace("res://", "")))
                                          for row in getattr(self, "model_rows", []) if row.kind == "station"]),
            }
        if name == "game_start_template.gd":
            def part(key, count):
                row = stock.get(key)
                return "%d x %d WP, %d kg" % (count, row["value"], row["mass"] * count) if row else ""

            def kit(pairs):
                value = sum(stock[k]["value"] * n for k, n in pairs.items() if k in stock)
                mass = sum(stock[k]["mass"] * n for k, n in pairs.items() if k in stock)
                return "Kit: %d parts, worth %d WP (store price), %.1f t; it waits in home storage to refit from." % (sum(pairs.values()), value, mass / 1000.0)
            ships = [(design["ship"].rsplit("/", 1)[-1][:-5], "%s (%s, %d WP)" % (design["name"], design["role"], design["value"]))
                     for design in self.archetype_view.get("archetypes", []) if "ship" in design]
            return {
                "starting_storage": Special(pairs=[(key, "%s (%s, %d WP)" % (row["name"], row.get("type") or row.get("kind") or "module", row["value"]))
                                                   for key, row in sorted(stock.items())], integer=True, default=1, about=part, total=kit),
                "player_ship_template": Special(choices=ships),
                "player_starting_location": Special(choices=havens),
                "starting_standing": Special(pairs=[(f["id"], f.get("display_name") or f["id"]) for f in self.faction_view.get("factions", [])
                                                    if not f.get("no_standing")],
                                             default=0.0, about=lambda key, value: standing_words(value),
                                             total=lambda pairs: "The others start at their faction's own standing." if pairs else
                                             "Every faction at its own starting standing."),
            }
        if name == "faction_template.gd":
            current_id = os.path.basename(self.open_file)[:-len(".tres")] if self.open_file else ""
            traffic_keys = [
                ("combat", "combat"),
                ("industrial", "industrial"),
                ("logistics", "logistics"),
                ("xeno", "xeno"),
                ("fighter", "fighter (combat)"),
                ("raider", "raider (combat)"),
                ("prospector", "prospector (industrial)"),
                ("scavenger", "scavenger (industrial)"),
                ("trader", "trader (logistics)"),
            ]
            other_factions = [(fid, label) for fid, label in factions if fid != current_id]
            mat_choices = paint_material_choices()
            ship_choices = [("", "(none: use archetype hulls)")] + [
                (row.scene, "%s  %s" % (os.path.basename(row.scene)[:-5], row.scene.replace("res://", "")))
                for row in getattr(self, "model_rows", []) if row.kind == "ship"
            ]
            arch_choices = [(aname, "%s (%s)" % (aname, self.characters[aname][0]) if aname in self.characters else aname)
                            for aname in sorted(self.faction_view.get("archetypes", []), key=archetype_order)]
            part_choices = [(key, "%s (%s)" % (row["name"], row.get("type") or row.get("kind") or "module"))
                            for key, row in sorted(stock.items())]
            return {"enemies": Special(multi=other_factions),
                    "rivals": Special(multi=other_factions),
                    "subcapital_families": Special(multi=[("combat", "combat (orca)"), ("industrial", "industrial (dune)"), ("logistics", "logistics (epoch)")]),
                    "salvage_as": Special(choices=[("", "(none)")] + [(key, "%s (%d WP)" % (row["name"], row["value"])) for key, row in sorted(commodities.items())]),
                    "hull_material": Special(choices=mat_choices),
                    "station_material": Special(choices=mat_choices),
                    "ship_scene": Special(choices=ship_choices),
                    "roster": Special(roster={"archetypes": arch_choices, "parts": part_choices,
                                              "ranges": self.archetype_view.get("ranges", {})}),
                    "traffic": Special(pairs=traffic_keys, integer=True, default=1,
                                       any_key=("", "any family"),
                                       total=lambda pairs: "%d travellers; a family it flies no archetype of flies any." % sum(pairs.values())),
                    "pilot_shares": Special(pairs=[(level.lower(), "%s (hulls up to %s)" % (level, PILOT_MAX_WEIGHTS[min(i, len(PILOT_MAX_WEIGHTS) - 1)]))
                                                   for i, level in enumerate(PILOT_LEVELS)], default=0.25,
                                            total=lambda pairs: shares_line(pairs, "pilots", "Empty: the default shares (Constants PILOT_LEVEL_SHARES).")),
                    "archetype_shares": Special(pairs=[(name, "%s (%s)" % (name, self.characters[name][0]) if name in self.characters else name)
                                                       for name in sorted(self.faction_view.get("archetypes", []), key=archetype_order)],
                                                default=0.25, total=lambda pairs: shares_line(pairs, "ships", "Empty: its havens fly nothing.")
                                                + " A pilot flies only those its level allows (rookies light hulls).")}
        if name == "ship_design.gd":
            ranges = self.archetype_view.get("ranges", {})
            part_choices = [(key, "%s (%s)" % (row["name"], row.get("type") or row.get("kind") or "module"))
                            for key, row in sorted(stock.items())]
            raw_base = (values or {}).get("base_genome")
            base_genome = raw_base if isinstance(raw_base, dict) else {}

            def _installed_counts(genome, groups=("tools", "modules")):
                counts = {}
                for group in groups:
                    for part in genome.get(group) or []:
                        if isinstance(part, dict) and part.get("kind"):
                            pid = characters.part_id(part)
                            counts[pid] = counts.get(pid, 0) + 1
                return counts

            def _part_label(pid, count=1):
                if pid in stock:
                    row = stock[pid]
                    base_label = "%s (%s)" % (row["name"], row.get("type") or row.get("kind") or "module")
                else:
                    base_label = pid
                return "%s ×%d" % (base_label, count) if count > 1 else base_label

            base_counts = _installed_counts(base_genome)
            if values is None:
                remove_choices = part_choices
            else:
                remove_choices = [(pid, _part_label(pid, count)) for pid, count in base_counts.items()]

            base_behavior = base_genome.get("behavior") if isinstance(base_genome.get("behavior"), dict) else {}
            base_shares = (base_genome.get("ship") or {}).get("shares") if isinstance(base_genome.get("ship"), dict) else {}
            if not isinstance(base_shares, dict):
                base_shares = {}

            def _gene_about(key, _value):
                rng = "%s .. %s" % tuple(ranges[key][:2]) if key in ranges else ""
                if key in base_behavior and isinstance(base_behavior[key], (int, float)):
                    base_txt = "base %.2f" % float(base_behavior[key])
                    return "%s  (%s)" % (base_txt, rng) if rng else base_txt
                return rng

            def _share_about(key, _value):
                if key in base_shares and isinstance(base_shares[key], (int, float)):
                    return "base %.2f" % float(base_shares[key])
                return ""

            def _format_base_genome(genome):
                if not isinstance(genome, dict) or not genome:
                    return "(none — run pick_archetypes)"
                lines = []
                ship = genome.get("ship") if isinstance(genome.get("ship"), dict) else {}
                size = ship.get("size")
                weight = genome.get("weight_class") or ""
                hull_bits = []
                if isinstance(size, (int, float)):
                    hull_bits.append("size %.2f" % float(size))
                if weight:
                    hull_bits.append(str(weight))
                shares = ship.get("shares") if isinstance(ship.get("shares"), dict) else {}
                if shares:
                    share_order = [k for k in ("structure", "engine", "reactor", "capacitor", "hold") if k in shares]
                    share_order += [k for k in sorted(shares) if k not in share_order]
                    hull_bits.append("shares: " + ", ".join("%s %.2f" % (k, float(shares[k])) for k in share_order))
                lines.append("Hull: " + ("  |  ".join(hull_bits) if hull_bits else "(none)"))
                for label, grp in (("Tools", "tools"), ("Modules", "modules")):
                    grp_counts = _installed_counts(genome, (grp,))
                    items = [_part_label(pid, cnt) for pid, cnt in grp_counts.items()]
                    lines.append("%s: %s" % (label, ", ".join(items) if items else "(none)"))
                beh = genome.get("behavior") if isinstance(genome.get("behavior"), dict) else {}
                if beh:
                    pairs = ", ".join("%s=%.2f" % (k, float(beh[k])) for k in sorted(beh) if isinstance(beh[k], (int, float)))
                    lines.append("Genes: " + (pairs if pairs else "%d entries" % len(beh)))
                return "\n".join(lines)

            return {"ship_scene": Special(choices=[(row.scene, "%s  %s" % (os.path.basename(row.scene)[:-5], row.scene.replace("res://", "")))
                                                   for row in getattr(self, "model_rows", []) if row.kind == "ship"]),
                    "hull_line": Special(choices=[("combat", "combat"), ("industrial", "industrial"), ("logistics", "logistics"), ("xeno", "xeno")]),
                    "weight_class": Special(choices=[(w, w) for w in WEIGHTS]),
                    "default_role": Special(choices=[("", "(none)"), ("patrol", "patrol"), ("escort", "escort"), ("mine", "mine"),
                                                     ("scavenge", "scavenge"), ("trade", "trade"), ("hunt", "hunt")]),
                    "add_parts": Special(multi=part_choices, allow_duplicates=True),
                    "remove_parts": Special(multi=remove_choices, allow_duplicates=True),
                    "genes": Special(pairs=[(gene, gene) for gene in sorted(ranges)], default=0.5,
                                     about=_gene_about,
                                     total=lambda pairs: "Each instead of its base's value (the Archetypes tab shows both)."),
                    "shares": Special(pairs=[(share, share) for share in ("structure", "engine", "reactor", "capacitor", "hold")], default=0.2,
                                      about=_share_about,
                                      total=lambda pairs: "Each instead of its base's; relative: the laws take each against their sum."),
                    "base_origin": Special(read_only=True, display=lambda v: str(v) if v else "(none)"),
                    "base_lives": Special(read_only=True, display=lambda v: str(int(v or 0))),
                    "base_fitness": Special(read_only=True, display=lambda v: "%+.3f" % float(v) if isinstance(v, (int, float)) else str(v)),
                    "base_genome": Special(read_only=True, display=_format_base_genome)}
        if name == "beacon_marker.gd":
            return {"owner_faction": Special(choices=[("", "(none)")] + factions)}
        if name == "location_template.gd":
            current_id = os.path.basename(self.open_file)[:-len(".tres")] if self.open_file else ""
            loc_ids = [os.path.basename(p)[:-len(".tres")] for p in data.KINDS_BY_KEY["locations"].files()]
            return {"connections": Special(multi=[(lid, lid) for lid in loc_ids if lid != current_id])}
        return {}

    # --- Parts ---

    def action_refresh_parts(self):
        self.refresh_parts_worker()

    @work(thread=True, exclusive=True, group="parts")
    def refresh_parts_worker(self):
        self._refresh_parts()

    def _refresh_parts(self):
        try:
            view = self.ask("parts")
        except BridgeError as error:
            self.call_from_thread(self.notify, "Parts: %s" % error, severity="error")
            return
        self.call_from_thread(self._show_parts, view)

    @on(Button.Pressed, "#parts-buttons Button")
    def _parts_button(self, event):
        name = event.button.id.replace("parts-", "")
        if name == "economy":
            self.action_parts_economy()
        else:
            self.action_parts(name)

    def _show_parts(self, view=None):
        if view is not None:
            self.parts_view = view
        kind = self.parts_kind
        for mode_kind, _title, _key in PART_MODES:
            try:
                self.query_one("#parts-" + mode_kind, Button).variant = "primary" if mode_kind == kind else "default"
            except NoMatches:
                pass
        rows = self.parts_view.get(kind, [])
        if kind == "trade":
            rows = sorted(rows, key=lambda row: (not row["factions"], -(row["sale"] - row["buy"]), row["km"]))
        else:
            rows = sorted(rows, key=lambda row: (row.get("type", row.get("kind", "")), row.get("value") or 0))
        self.parts_rows = rows
        table = self.query_one("#parts", DataTable)
        table.clear(columns=True)
        table.add_columns(*PART_COLUMNS[kind])
        for index, row in enumerate(rows):
            table.add_row(*self._part_cells(kind, row), key=str(index))
        shown = "" if kind in ("starts", "commodities", "trade") else "  ·  the catalogue: three of each kind, light, medium, heavy"
        opens = "enter opens the seller in World" if kind == "trade" else "enter opens one in Data"
        self.query_one("#parts-title", Static).update("[b]%s[/b] (%d)%s  ·  %s" % (PART_TITLES[kind], len(rows), shown, opens))
        self._show_part_detail()

    @staticmethod
    def _part_cells(kind, row):
        used = ", ".join(row.get("used_by", [])) or "[yellow]nothing[/yellow]"
        if kind == "weapons":
            return (row["name"], row["type"], row["mount"], _sits(row), "%.0f" % row["mass"], "%.1f" % row["damage"], "%.2f" % row["cycle"],
                    "%.1f" % row["dps"], "%.0f" % row["range"], str(row["ammo"]) if row["ammo"] else "-", "%.1f" % row["power"],
                    str(row["value"]), row["origin"], used)
        if kind == "modules":
            effects = ", ".join("%s %+g" % (key, value) for key, value in (row["effects"] or {}).items()) if isinstance(row["effects"], dict) else ""
            return (row["name"], row["kind"] or "-", _sits(row), "%.0f" % row["mass"], (effects + (" lance" if row["lance"] else "")).strip() or "-",
                    str(row["value"]), row["origin"], used)
        if kind == "commodities":
            per_tonne = row["value"] / row["mass"] * 1000.0 if row["mass"] else 0.0
            return (row["name"], str(row["value"]), "%g" % row["mass"], "%.0f" % per_tonne, used)
        if kind == "trade":
            return trade_cells(row)
        storage = ", ".join("%s x%d" % (key, value) for key, value in row["storage"].items()) if isinstance(row["storage"], dict) else ""
        return (row["id"], row["ship"], row["location"], str(row["bank"]), storage)

    @on(DataTable.RowHighlighted, "#parts")
    def _show_part_detail(self, _event=None):
        table = self.query_one("#parts", DataTable)
        if not self.parts_rows or table.cursor_row is None or table.cursor_row >= len(self.parts_rows):
            self.query_one("#part-detail", Static).update("")
            return
        row = self.parts_rows[table.cursor_row]
        if self.parts_kind == "trade":
            self.query_one("#part-detail", Static).update(trade_detail(row, self.parts_view.get("trade", [])))
            return
        lines = ["[b]%s[/b]  %s" % (row.get("name", row["id"]), row["path"])]
        if row.get("used_by"):
            lines.append("Used by: " + ", ".join(row["used_by"]))
        self.query_one("#part-detail", Static).update("\n".join(lines))

    @on(DataTable.RowSelected, "#parts")
    def _part_picked(self, event):
        row = self.parts_rows[int(event.row_key.value)]
        if self.parts_kind == "trade":
            self._activate_tab("world")
            self.load_sector(row["sector"], row["layout"], row["node"])
            return
        self.open_in_data(row["path"])

    def action_play_start(self):
        table = self.query_one("#parts", DataTable)
        if self.parts_kind != "starts" or not self.parts_rows or table.cursor_row is None:
            self.notify("Pick a game start first (k)", severity="warning")
            return
        task = tasks.TASKS_BY_KEY["test_start"]
        self.run_task(task, dict(task.defaults(tasks.load_last()), start=self.parts_rows[table.cursor_row]["id"]), wait=False)

    def action_parts(self, kind):
        self.parts_kind = kind
        self._show_parts()

    # --- Look ---

    def action_refresh_look(self):
        self.refresh_look_worker()

    @work(thread=True, exclusive=True, group="look")
    def refresh_look_worker(self):
        self._refresh_look()

    def _refresh_look(self):
        try:
            view = self.ask("look")
        except BridgeError as error:
            self.call_from_thread(self.notify, "Look: %s" % error, severity="error")
            return
        view["stale_shaders"] = self._stale_shaders()
        self.call_from_thread(self._show_look, view)

    @staticmethod
    def _stale_shaders():
        try:
            out = subprocess.run(["python3", "tools/sync_shader_blocks.py", "--check"], cwd=tasks.ROOT, capture_output=True, text=True, timeout=30).stdout
        except (OSError, subprocess.TimeoutExpired):
            return []
        return [os.path.basename(line.split("out of date:", 1)[1].strip()) for line in out.splitlines() if "out of date:" in line]

    def _show_look(self, view):
        self.look_view = view
        tree = self.query_one("#look-tree", Tree)
        picked = (tree.cursor_node.data or {}) if tree.cursor_node is not None else {}
        tree.clear()
        stale = view.get("stale_shaders", [])
        shaders = tree.root.add("Shaders (%d%s)" % (len(view["shaders"]), ", %d out of date" % len(stale) if stale else ""), data={"look": "shaders"}, expand=True)
        for shader in view["shaders"]:
            name = os.path.basename(shader["path"])
            shaders.add_leaf(("[red]%s[/red]" % name) if name in stale else name, data={"look": "shader", "path": shader["path"]})
        paints = tree.root.add("Faction paints", data={"look": "paints"}, expand=True)
        for paint in view["paints"]:
            paints.add_leaf("%s %s %s" % (swatch(paint["albedo"]), paint["faction"], paint["kind"]), data={"look": "paint", "path": paint["material"]})
        unused = [p for p in view["patterns"] if not p["used_by"]]
        tree.root.add_leaf("Paint patterns (%d, %d in use)" % (len(view["patterns"]), len(view["patterns"]) - len(unused)), data={"look": "patterns"})
        tree.root.add_leaf("Music", data={"look": "music"})
        self._show_look_item(picked or {"look": "shaders"})

    @on(Tree.NodeHighlighted, "#look-tree")
    def _look_highlighted(self, event):
        if event.node.data:
            self._show_look_item(event.node.data)

    @on(Tree.NodeSelected, "#look-tree")
    def _look_selected(self, event):
        info = event.node.data or {}
        if info.get("look") == "paint" and info.get("path"):
            self.open_in_data(info["path"])

    def _show_look_item(self, info):
        view = self.look_view
        if not view:
            return
        detail = self.query_one("#look-detail", Static)
        form = self.query_one("#music-form", Form)
        form.display = info.get("look") == "music"
        what = info.get("look")
        lines = []
        if what in ("shaders", "shader"):
            stale = view.get("stale_shaders", [])
            if stale:
                lines.append("[b]Shaders[/b] (assets/art/shaders/) — [red]%s out of date with shader_common.glsl (press y to sync).[/red]" % plural(len(stale), "shader"))
            else:
                lines.append("[b]Shaders[/b] (assets/art/shaders/) — [green]all shared blocks are up to date with shader_common.glsl.[/green]")
            for shader in view["shaders"]:
                if what == "shader" and shader["path"] != info.get("path"):
                    continue
                name = os.path.basename(shader["path"])
                lines.append("")
                lines.append("[b]%s[/b]%s: %s, %s" % (name, " [red](out of date)[/red]" if name in stale else "",
                                                    plural(len(shader["materials"]), "material"), plural(len(shader["scenes"]), "scene")))
                if what == "shader":
                    lines += ["  " + path.replace("res://", "") for path in shader["materials"] + shader["scenes"]]
        elif what in ("paints", "paint"):
            lines.append("[b]Faction paints[/b]: each faction's hull and station material (enter opens one in Data).")
            for paint in view["paints"]:
                if what == "paint" and paint["material"] != info.get("path"):
                    continue
                pattern = os.path.basename(paint["pattern"]) if paint["pattern"] else "no pattern"
                lines.append("%s %-10s %-8s %s  [dim]%s, strength %+.3f[/dim]" % (
                    swatch(paint["albedo"]), paint["faction"], paint["kind"], os.path.basename(paint["material"]), pattern, paint["strength"] or 0.0))
        elif what == "patterns":
            lines.append("[b]Paint patterns[/b] (assets/art/textures/paint_patterns/): g remakes the library, v opens its contact sheet.")
            for pattern in view["patterns"]:
                users = ", ".join(os.path.basename(u)[:-5] for u in pattern["used_by"])
                lines.append("  %-34s %s" % (os.path.basename(pattern["path"]), users or "[dim]unused[/dim]"))
        elif what == "music":
            music = view.get("music", {})
            lines.append("[b]Music[/b]: the ambient track (%s in %s). It fades in when the first sector loads and loops."
                         % (music.get("node"), music.get("scene", "").replace("res://", "")))
            lines.append("Volume and fade: Constants, SOUND (MUSIC_*). ctrl+s saves a new track; it must loop (its import settings).")
            if music.get("fields"):
                form.show("", music["fields"], music["values"])
        detail.update("\n".join(lines))

    def action_save_music(self):
        music = self.look_view.get("music", {})
        form = self.query_one("#music-form", Form)
        if not form.display or not music:
            self.notify("Pick Music on the left first", severity="warning")
            return
        try:
            values = form.changes()
        except ValueError as error:
            self.notify("Not saved: %s" % error, severity="error")
            return
        if not values:
            self.notify("Nothing changed")
            return
        self.music_worker(music["scene"], music["node"], values)

    @work(thread=True, exclusive=True, group="look")
    def music_worker(self, scene, node, values):
        before = read_text(scene)
        try:
            result = self.ask("scene_write", path=scene, node=node, values=values)
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not saved: %s" % error, severity="error")
            return
        self._undo_point([(scene, before)], self.refresh_look_worker)
        self.call_from_thread(self.notify, "Saved the music")
        self._refresh_look()
        self.call_from_thread(self.query_one("#music-form", Form).result, result)

    def action_look_task(self, key):
        self.run_task(tasks.TASKS_BY_KEY[key], {})
        self.refresh_look_worker()

    def action_view_pattern_sheet(self):
        sheet = os.path.join(tasks.ROOT, "tools", "renders", "paint_patterns_sheet.png")
        if not os.path.exists(sheet):
            self.notify("No contact sheet yet: g makes it", severity="warning")
            return
        open_file(sheet)

    # --- World ---

    def _fill_world_tree(self):
        tree = self.query_one("#world-tree", Tree)
        tree.clear()
        for scene in sector_scenes():
            sector = os.path.basename(os.path.dirname(scene))
            path = "res://" + os.path.relpath(scene, tasks.ROOT)[:-len(".tscn")] + "_layout.tscn"
            label = sector if os.path.exists(file_path(path)) else "%s  [dim]no layout[/dim]" % sector
            tree.root.add(label, data={"sector": sector, "path": path, "node": "."}, expand=False, allow_expand=True)
        scened = {os.path.basename(os.path.dirname(scene)) for scene in sector_scenes()}
        for location in sorted(glob.glob(os.path.join(tasks.ROOT, "database/locations/*.tres"))):
            sector = os.path.basename(location)[:-len(".tres")]
            if sector not in scened:  # A sector in the graph with no scene yet: its Location file only
                tree.root.add_leaf("%s  [dim]no scene: a Location only (enter: Data)[/dim]" % sector,
                                   data={"location": "res://" + os.path.relpath(location, tasks.ROOT)})

    def _open_first_sector(self):
        tree = self.query_one("#world-tree", Tree)
        laid_out = [child for child in tree.root.children if "path" in child.data and os.path.exists(file_path(child.data["path"]))]
        home = [child for child in laid_out if child.data["sector"] == home_sector()]
        scened = [child for child in tree.root.children if "path" in child.data]
        if scened:
            info = (home or laid_out or scened)[0].data  # The game's home, else a sector with a layout
            self.load_sector(info["sector"], info["path"], info["node"])

    def _guard_world_dirty(self, target_desc, action):
        form = self.query_one("#world-form", Form)
        if not self.world or not form.is_dirty():
            action()
            return
        picked_name = self.world.get("nodes", {}).get(self.world.get("picked", "."), {}).get("name", self.world.get("picked", "."))

        def answered(yes):
            if yes:
                action()
        self.push_screen(ConfirmScreen("Discard unsaved changes on %s and switch to %s?" % (picked_name, target_desc)), answered)

    @on(Tree.NodeExpanded, "#world-tree")
    def _world_expanded(self, event):
        info = event.node.data or {}
        if info and "sector" in info:
            same = self.world.get("sector") == info["sector"]
            if not same or (info.get("node") == "." and not event.node.children):
                picked = self.world.get("picked", ".") if same else "."
                self._guard_world_dirty(info["sector"], lambda: self.load_sector(info["sector"], info["path"], picked))

    @on(Tree.NodeSelected, "#world-tree")
    def _world_picked(self, event):
        info = event.node.data or {}
        if not info:
            return
        if "location" in info:
            self._guard_world_dirty(os.path.basename(info["location"]), lambda: self.open_in_data(info["location"]))
            return
        if self.world.get("sector") != info["sector"] or (info.get("node") == "." and not event.node.children):
            self._guard_world_dirty(info["sector"], lambda: self.load_sector(info["sector"], info["path"], info["node"]))
        elif self.world.get("picked") != info["node"]:
            node_name = self.world.get("nodes", {}).get(info["node"], {}).get("name", info["node"])
            self._guard_world_dirty(node_name, lambda: self._show_node(info["node"]))

    @work(thread=True, exclusive=True, group="world")
    def load_sector(self, sector, path, picked=".", result=None, find_needle=""):
        self.call_from_thread(self._set_loading, "#world-form", True)
        try:
            nodes = self.ask("scene_nodes", path=path) if os.path.exists(file_path(path)) else [
                {"node": ".", "name": sector, "parent": "", "script": "", "type": "Spatial", "fields": [], "values": {}, "missing": True}]
            items = self.ask("sector_map", sector=sector)
            things = self.ask("world_scene", path=self._sector_scene(path))
        except BridgeError as error:
            self.call_from_thread(self.notify, "%s: %s" % (sector, error), severity="error")
            return
        finally:
            self.call_from_thread(self._set_loading, "#world-form", False)
        self.call_from_thread(self._show_sector, sector, path, nodes, items, picked, result, things, find_needle)

    @staticmethod
    def _sector_scene(layout_path):
        return layout_path.replace("_layout.tscn", ".tscn")

    def _populate_sector_tree(self, sector, path, nodes, things=()):
        tree = self.query_one("#world-tree", Tree)
        sector_node = next((child for child in tree.root.children if (child.data or {}).get("sector") == sector), None)
        if sector_node is None:  # Made after the tree was filled
            sector_node = tree.root.add(sector, data={"sector": sector, "path": path, "node": "."}, expand=False, allow_expand=True)
        sector_node.remove_children()
        scene_node = sector_node.add("Scene  [dim]what the sector scene places[/dim]", data={"sector": sector, "path": path, "node": SCENE},
                                     expand=True)
        for thing in things:
            key = SCENE + thing["node"]
            scene_node.add_leaf("%s  [dim]%s[/dim]" % (thing["name"], thing["kind"]), data={"sector": sector, "path": path, "node": key})
        parents = {node["parent"] for node in nodes}
        tree_nodes = {".": sector_node, SCENE: scene_node}
        for child in scene_node.children:
            key = (child.data or {}).get("node", "")
            if key.startswith(SCENE + "SceneAssets"):
                tree_nodes[key] = child
        for node in nodes:
            if node["node"] == ".":
                continue
            vals = node.get("values", {})
            script_name = os.path.basename(node["script"]) if node["script"] else ""
            if script_name == "haven_marker.gd":
                fac = vals.get("faction") or ""
                kind = "haven (%s)" % fac if fac else "haven"
            elif script_name == "beacon_marker.gd":
                bkind = vals.get("kind") or "landmark"
                owner = vals.get("owner_faction") or ""
                kind = "%s (%s)" % (bkind, owner) if (bkind == "patrol" and owner) else bkind
            else:
                kind = script_name.replace("_marker.gd", "") if script_name else node["type"]
            label = "%s  [dim]%s[/dim]" % (node["name"], kind)
            parent = tree_nodes.get(node["parent"], sector_node)
            info = {"sector": sector, "path": path, "node": node["node"]}
            tree_nodes[node["node"]] = parent.add(label, data=info, expand=True) if node["node"] in parents else parent.add_leaf(label, data=info)
        sector_node.expand()
        return tree_nodes

    def _rebuild_open_sector_tree(self):
        if not self.world:
            return
        nodes = [node for key, node in self.world.get("nodes", {}).items() if not key.startswith(SCENE)]
        tree_nodes = self._populate_sector_tree(self.world["sector"], self.world["path"], nodes, self.world.get("things", ()))
        target = tree_nodes.get(self.world.get("picked", "."))
        if target is not None:
            self.query_one("#world-tree", Tree).move_cursor(target)

    def _show_sector(self, sector, path, nodes, items, picked, result, things=(), find_needle=""):
        if self.world.get("sector") != sector:
            self.map_pan = (0, 0)
        self.world = {"sector": sector, "path": path, "nodes": {node["node"]: node for node in nodes}, "map": items, "picked": ".",
                      "scene": self._sector_scene(path), "things": list(things)}
        group = {"node": SCENE, "name": "Scene", "parent": ".", "script": "", "type": "scene", "fields": [], "values": {}}
        self.world["nodes"][SCENE] = group
        for thing in things:
            key = SCENE + thing["node"]
            self.world["nodes"][key] = dict(thing, node=key, parent=SCENE, script="", type=thing["kind"])
        tree_nodes = self._populate_sector_tree(sector, path, nodes, things)
        if find_needle and picked == ".":
            for node_key, node_info in self.world["nodes"].items():
                vals = node_info.get("values", {})
                if find_needle in (node_info.get("name"), vals.get("haven_id"), vals.get("display_name"), vals.get("beacon_name")):
                    picked = node_key
                    break
        self._show_node(picked if picked in self.world["nodes"] else ".", result)
        target = tree_nodes.get(self.world["picked"])
        if target is not None:
            self.query_one("#world-tree", Tree).move_cursor(target)

    def _show_node(self, node_path, result=None):
        node = self.world.get("nodes", {}).get(node_path)
        if node is None:
            return
        self.world["picked"] = node_path
        form = self.query_one("#world-form", Form)
        where = self.world["path"] if node_path == "." else "%s · %s" % (node_path, self.world["path"])
        if node.get("missing"):
            form.clear("[b]%s[/b]  no layout yet\n[dim]Havens, beacons and hazards go in the sector's layout scene (%s). "
                       "ctrl+n (New) makes it, with an entry beacon where ships arrive, and places it in the sector scene.[/dim]"
                       % (self.world["sector"], self.world["path"]))
        elif node_path == SCENE:
            form.clear("[b]Scene[/b]  %s\n[dim]What the sector scene places: stars, planets, moons, belts. Move or turn one here; ctrl+n makes "
                       "a new body (a copy of one you pick, named by the rules: planet_<sector>_<letter>, moon_<sector>_<letter><n> ...) or "
                       "places a shared prefab, ctrl+d copies the picked body as a new one, delete removes it with its folder. What each is "
                       "made of is its own scene's: the Godot editor's.[/dim]" % self.world["scene"])
        elif node_path.startswith(SCENE):
            form.show("[b]%s[/b]  %s · %s\n[dim]%s, %s; made in %s (the Godot editor)%s[/dim]" % (
                node["name"], node_path[1:], self.world["scene"], node["kind"], "%.0f m across" % (2 * node["radius"]) if node["radius"] else "no size",
                node["scene"].replace("res://", "") or "this scene", self._riders(node_path)), node["fields"], node["values"], "")
        elif node["fields"] and (node["script"] or node_path == "."):
            form.show("[b]%s[/b]  %s" % (node["name"], where), node["fields"], node["values"], node["script"])
        else:
            form.clear("[b]%s[/b]  %s\n[dim]A group; ctrl+n adds a marker to it.[/dim]" % (node["name"], where))
        form.result(result)
        self.query_one("#world-map", Static).update(self._map_text(node_path))

    def _riders(self, key):
        riders = [item["name"] for item in self.world.get("map", []) if item.get("attached_to") and SCENE + item["attached_to"] == key]
        return "; carries %s with it" % ", ".join(riders) if riders else ""

    @on(Button.Pressed, "#sector-new")
    def _sector_new_pressed(self, _event):
        self.action_new_sector()

    @on(Button.Pressed, "#sector-clone")
    def _sector_clone_pressed(self, _event):
        self.action_clone_sector()

    def action_map_side_toggle(self):
        self.map_side = not getattr(self, "map_side", False)
        self.map_pan = (0, 0)
        self.query_one("#map-side", Button).label = "Top view" if self.map_side else "Side view"
        self._redraw_map()

    @on(Button.Pressed, "#map-side")
    def _map_side(self, _event):
        self.action_map_side_toggle()

    def action_map_pan(self, dx, dy):
        step = 4
        px, py = getattr(self, "map_pan", (0, 0))
        self.map_pan = (px + dx * step, py + dy * step)
        self._redraw_map()

    @on(Button.Pressed, "#map-left, #map-right, #map-up, #map-down")
    def _map_pan_pressed(self, event):
        deltas = {"map-left": (-1, 0), "map-right": (1, 0), "map-up": (0, -1), "map-down": (0, 1)}
        self.action_map_pan(*deltas[event.button.id])

    @on(FilterChip.Toggled)
    def _map_filter(self, event):
        hidden = self.__dict__.setdefault("map_hidden", set())
        hidden.symmetric_difference_update({event.key})
        event.chip.set_class(event.key in hidden, "off")
        self._redraw_map()

    def _redraw_map(self):
        if self.world:
            self.query_one("#world-map", Static).update(self._map_text(self.world.get("picked", "")))

    def action_map_visibility_toggle(self):
        shown = not self.query_one("#world-map").display
        self.query_one("#world-map").display = shown
        self.query_one("#map-filters").display = shown
        for button_id in ("#map-in", "#map-out", "#map-fit", "#map-side", "#map-left", "#map-right", "#map-up", "#map-down"):
            self.query_one(button_id).display = shown
        self.query_one("#map-toggle", Button).label = "Hide map" if shown else "Show map"

    @on(Button.Pressed, "#map-toggle")
    def _map_toggle(self, _event):
        self.action_map_visibility_toggle()

    def action_map_zoom_key(self, mode):
        zoom = getattr(self, "map_zoom", 1)
        self.map_zoom = {"map-in": min(zoom * 2, 64), "map-out": max(zoom // 2, 1), "map-fit": 1}[mode]
        if mode == "map-fit":
            self.map_pan = (0, 0)
        self._redraw_map()

    @on(Button.Pressed, "#map-in, #map-out, #map-fit")
    def _map_zoom(self, event):
        self.action_map_zoom_key(event.button.id)

    def _map_text(self, node_path):
        colors = {}
        for faction in self.faction_view.get("factions", []):
            color = faction.get("color")
            if isinstance(color, dict) and "v" in color:
                colors[faction["id"]] = "rgb(%d,%d,%d)" % tuple(max(60, min(255, int(c * 255))) for c in color["v"][:3])
        width = self.query_one("#world-side").size.width or 96
        columns = max(16, min(60, (width - worldmap.LABEL_WIDTH - 3) // 2))
        return worldmap.render(self.world["map"], node_path, columns=columns, rows=None, max_rows=28, colors=colors,
                               zoom=getattr(self, "map_zoom", 1), side=getattr(self, "map_side", False),
                               hidden=getattr(self, "map_hidden", set()), legend=False,
                               pan=getattr(self, "map_pan", (0, 0)))

    def action_reload_sector(self):
        if self.world:
            self.load_sector(self.world["sector"], self.world["path"], self.world["picked"])

    def action_save_node(self):
        if not self.world:
            return
        try:
            values = self.query_one("#world-form", Form).changes()
        except ValueError as error:
            self.notify("Not saved: %s" % error, severity="error")
            return
        if not values:
            self.notify("Nothing changed")
            return
        picked = self.world["picked"]
        if picked == SCENE:
            return
        if picked.startswith(SCENE):
            self.world_worker("scene_write", "Moved %s" % self.world["nodes"][picked]["name"], file=self.world["scene"],
                              node=picked[1:], values=values)
            return
        self.world_worker("scene_write", "Saved %s (%s)" % (picked, ", ".join(sorted(values))), node=picked, values=values)

    def _marker_script(self, node_path):
        """The marker script for a new marker beside or in `node_path`, and its parent."""
        node = self.world["nodes"][node_path]
        if node["script"].startswith(MARKERS) and node_path != ".":
            return node["script"], node["parent"]
        name = node["name"]
        if name in GROUP_MARKERS:
            return MARKERS + GROUP_MARKERS[name], node_path
        return None, None

    def _existing_haven_ids(self):
        ids = set()
        for faction in self.faction_view.get("factions", []):
            for haven in faction.get("havens", []):
                if haven.get("id"):
                    ids.add(haven["id"])
        for haven in self.faction_view.get("neutral_havens", []):
            if haven.get("id"):
                ids.add(haven["id"])
        for node in self.world.get("nodes", {}).values():
            hid = node.get("values", {}).get("haven_id")
            if hid:
                ids.add(hid)
        return ids

    @staticmethod
    def _unique_id(base, existing):
        if base not in existing:
            return base
        root = re.sub(r"_\d+$", "", base)
        n = 2
        while "%s_%d" % (root, n) in existing:
            n += 1
        return "%s_%d" % (root, n)

    def action_new_marker(self):
        if not self.world:
            self.notify("Open a sector first", severity="warning")
            return
        picked = self.world["picked"]
        if picked.startswith(SCENE):
            here = self.world["nodes"].get(picked, {})
            at = [here.get("x", 0.0) + COPY_OFFSET * 5, here.get("y", 0.0), here.get("z", 0.0)] if picked != SCENE else [0.0, 0.0, 0.0]

            def made(answer):
                if not answer:
                    return
                where = {"translation": {"$": "Vector3", "v": at}}
                if answer["kind"] == "prefab":
                    self.world_worker("scene_instance", "Placed %s" % answer["name"], file=self.world["scene"], scene=answer["from"],
                                      name=answer["name"], values=where)
                else:
                    self.body_worker("body_new", "Made a new %s" % answer["kind"], [], kind=answer["kind"], values=where,
                                     **{key: answer[key] for key in ("from", "of", "word")})
            self.push_screen(BodyScreen("A new body in %s (it goes %s)" % (
                self.world["sector"], "beside %s; move it after" % here.get("name") if picked != SCENE else "at the middle; move it after"),
                self._planet_letters(), body_scenes(), prefab_scenes()), made)
            return
        if self.world["nodes"].get(".", {}).get("missing"):
            self.push_screen(ConfirmScreen("Make a layout for %s? %s, with an entry beacon, placed in %s." % (
                self.world["sector"], os.path.basename(self.world["path"]), os.path.basename(self.world["scene"]))), self._make_layout)
            return
        script, parent = self._marker_script(self.world["picked"])
        if script is None:
            self.notify("Pick a group (%s) or a marker" % ", ".join(GROUP_MARKERS), severity="warning")
            return
        factions = [(f["id"], f.get("display_name", f["id"])) for f in self.faction_view.get("factions", [])]
        script_name = os.path.basename(script)
        if script_name == "haven_marker.gd":
            def haven_picked(answer):
                if not answer:
                    return
                name = answer["name"]
                preset_key = answer["preset"]
                faction = answer["faction"]
                _, preset_vals = HAVEN_PRESETS_BY_KEY.get(preset_key, ("", {}))
                values = copy.deepcopy(preset_vals)
                if preset_key != "blank":
                    values["haven_id"] = self._unique_id(snake_id(name), self._existing_haven_ids())
                    values["display_name"] = humanize_node_name(name)
                if faction:
                    values["faction"] = faction
                eff_faction = values.get("faction", "")
                if preset_key != "blank" and eff_faction and not values.get("ships"):
                    count = 5 if preset_key in ("hub", "hive") else 4
                    values["ships"] = {eff_faction: {"$": "int", "v": count}}
                if values:
                    self.world_worker("scene_add", "Added %s" % name, parent=parent, name=name, script=script, values=values)
                else:
                    self.world_worker("scene_add", "Added %s" % name, parent=parent, name=name, script=script)
            self.push_screen(MarkerCreateScreen("New haven under %s" % parent, "Station preset", HAVEN_PRESETS, "blank", factions), haven_picked)
            return
        if script_name == "beacon_marker.gd":
            def beacon_picked(answer):
                if not answer:
                    return
                name = answer["name"]
                kind_key = answer["preset"]
                faction = answer["faction"]
                _, preset_vals = BEACON_PRESETS_BY_KEY.get(kind_key, ("", {}))
                values = copy.deepcopy(preset_vals)
                values["beacon_name"] = humanize_node_name(name)
                if kind_key == "patrol" and faction:
                    values["owner_faction"] = faction
                self.world_worker("scene_add", "Added %s" % name, parent=parent, name=name, script=script, values=values)
            self.push_screen(MarkerCreateScreen("New beacon under %s" % parent, "Beacon kind", BEACON_PRESETS, "patrol", factions,
                                                hide_faction_for=("field", "landmark", "entry")), beacon_picked)
            return

        def named(name):
            if name:
                self.world_worker("scene_add", "Added %s" % name, parent=parent, name=name, script=script)
        self.push_screen(NameScreen("New %s under %s: its node name" % (script_name[:-3], parent), "CamelCaseName"), named)

    def action_copy_marker(self):
        picked = self.world.get("picked", ".")
        node = self.world.get("nodes", {}).get(picked)
        if picked.startswith(SCENE) and picked != SCENE and node:
            if not node["scene"]:
                self.notify("%s is not an instance of a scene: copy it in the Godot editor" % node["name"], severity="warning")
                return
            body = own_body(node["scene"], self.world["sector"])
            if body is not None:  # A copy of a body is a body of its own, named by the rules
                kind, suffix = body
                where = dict(node["values"], translation={"$": "Vector3", "v": [node["x"] + COPY_OFFSET * 5, node["y"], node["z"]]})

                def copied(word=""):
                    if kind == "belt" and not word:
                        return
                    self.body_worker("body_new", "Copied %s as a new %s" % (node["name"], kind), [], kind=kind, values=where,
                                     **{"from": node["scene"], "of": suffix[:1] if kind == "moon" else "", "word": word})
                if kind == "belt":
                    self.push_screen(NameScreen("A copy of %s: the new belt's word (belt_%s_<word>)" % (node["name"], self.world["sector"][7:]), "word"), copied)
                else:
                    copied()
                return
            self.world_worker("scene_instance", "Copied %s (%d km along x)" % (node["name"], COPY_OFFSET * 5 / 1000), file=self.world["scene"],
                              scene=node["scene"], name=node["name"],
                              values=dict(node["values"], translation={"$": "Vector3", "v": [node["x"] + COPY_OFFSET * 5, node["y"], node["z"]]}))
            return
        if node is None or not node["script"].startswith(MARKERS) or picked == ".":
            self.notify("Pick a marker to copy", severity="warning")
            return
        values = copy.deepcopy(node["values"])
        place = values.get("translation", {}).get("v", [0.0, 0.0, 0.0])
        values["translation"] = {"$": "Vector3", "v": [place[0] + COPY_OFFSET, place[1], place[2]]}
        if os.path.basename(node["script"]) == "haven_marker.gd":
            existing = self._existing_haven_ids()
            base_id = values.get("haven_id") or snake_id(node["name"])
            new_id = self._unique_id(base_id, existing)
            values["haven_id"] = new_id
            old_disp = str(values.get("display_name") or "").strip()
            if old_disp:
                suffix = new_id.rsplit("_", 1)[-1] if "_" in new_id and new_id.rsplit("_", 1)[-1].isdigit() else "2"
                values["display_name"] = "%s %s" % (re.sub(r"\s+\d+$", "", old_disp), suffix)
        self.world_worker("scene_add", "Copied %s (%d m along x)" % (node["name"], COPY_OFFSET),
                          parent=node["parent"], name=node["name"], script=node["script"], values=values)

    def action_remove_marker(self):
        picked = self.world.get("picked", ".")
        if picked == "." or picked not in self.world.get("nodes", {}):
            self.notify("Pick a marker to remove", severity="warning")
            return

        if picked == SCENE:
            self.notify("Pick something the scene places to remove", severity="warning")
            return
        riders = [item["name"] for item in self.world.get("map", []) if item.get("attached_to") and SCENE + item["attached_to"] == picked]

        body = own_body(self.world["nodes"][picked].get("scene", ""), self.world["sector"]) if picked.startswith(SCENE) else None

        def answered(yes):
            if yes and body is not None:
                self.body_worker("body_remove", "Removed %s and its folder" % picked[1:], folder_texts(self.world["nodes"][picked]["scene"]),
                                 node=picked[1:])
            elif yes and picked.startswith(SCENE):
                self.world_worker("scene_remove", "Removed %s" % picked[1:], file=self.world["scene"], node=picked[1:])
            elif yes:
                self.world_worker("scene_remove", "Removed %s" % picked, node=picked)
        self.push_screen(ConfirmScreen("Remove %s from %s?%s%s" % (picked.lstrip(SCENE), self.world["sector"],
                                                                 " Its folder (%s) goes too." % os.path.dirname(self.world["nodes"][picked]["scene"]).replace("res://", "") if body else "",
                                                                 " Markers attached to it (%s) then fail the rules until moved or let go." % ", ".join(riders) if riders else "")), answered)

    def action_move_world_node(self, direction):
        if not self.world:
            return
        picked = self.world.get("picked", ".")
        if picked in (".", SCENE) or picked not in self.world.get("nodes", {}):
            self.notify("Pick a scene item or layout node to move", severity="warning")
            return

        def do_move():
            label = "up" if direction < 0 else "down"
            name = self.world["nodes"][picked]["name"]
            if picked.startswith(SCENE):
                self.world_worker("scene_move", "Moved %s %s" % (name, label), file=self.world["scene"],
                                  node=picked[1:], direction=direction, placed_only=True)
            else:
                self.world_worker("scene_move", "Moved %s %s" % (name, label), node=picked,
                                  direction=direction, placed_only=False)
        self._guard_world_dirty("reordering", do_move)

    def _planet_letters(self):
        letters = []
        for thing in self.world.get("things", []):
            body = own_body(thing.get("scene", ""), self.world["sector"])
            if body is not None and body[0] == "planet":
                letters.append(body[1])
        return sorted(letters)

    @work(thread=True, exclusive=True, group="world")
    def body_worker(self, command, done, before_files, **args):
        """A body made or removed (SectorMaker): ctrl+u puts the sector scene and every file back."""
        sector, path, scene = self.world["sector"], self.world["path"], self.world["scene"]
        before = [(scene, read_text(scene))] + list(before_files)
        try:
            result = self.ask(command, sector=sector, **args)
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not done: %s" % error, severity="error")
            return
        made = [(file, None) for file in result.get("files", [])]
        self._undo_point(before + made, lambda: self.load_sector(sector, path, self.world.get("picked", ".")))
        self.call_from_thread(self.notify, "%s%s" % (done, " (%s)" % result["node"].split("/")[-1] if result.get("node") else ""))
        self.load_sector(sector, path, SCENE + result["node"] if result.get("node") else SCENE, result)

    def action_new_sector(self):
        def named(name):
            if not name:
                return
            sector = name if name.startswith("sector_") else "sector_" + name
            location = LOCATIONS_DIR + sector + ".tres"
            before = [(location, read_text(location) if os.path.exists(file_path(location)) else None)]
            self.sector_worker("sector_new", "Made %s" % sector, sector, before, sector=sector)
        self.push_screen(NameScreen("A new sector: its id (sector_<word>, lower_snake_case; its location is made too, or pointed at it)",
                                    "sector_word"), named)

    def action_clone_sector(self):
        if not self.world:
            self.notify("Open the sector to copy first", severity="warning")
            return
        source = self.world["sector"]

        def named(name):
            if not name:
                return
            sector = name if name.startswith("sector_") else "sector_" + name
            self.sector_worker("sector_clone", "Copied %s as %s" % (source, sector), sector, [], sector=source, to=sector)
        self.push_screen(NameScreen("A copy of %s, apart (no connections; its havens' ids its own): its id (sector_<word>)" % source,
                                    "sector_word"), named)

    @work(thread=True, exclusive=True, group="world")
    def sector_worker(self, command, done, opened, before, **args):
        sector = opened  # The sector made, opened after
        try:
            result = self.ask(command, **args)
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not made: %s" % error, severity="error")
            return
        made = [(file, None) for file in result.get("files", []) if file not in dict(before)]
        layout = SECTORS_DIR + "%s/%s_layout.tscn" % (sector, sector)
        self._undo_point(made + before, lambda: (self._fill_world_tree(), self._open_first_sector()))
        self.call_from_thread(self.notify, "%s; ctrl+u takes it back" % done)
        self.call_from_thread(self._fill_world_tree)
        self.load_sector(sector, layout, ".", result)

    @work(thread=True, exclusive=True, group="world")
    def _make_layout(self, yes):
        if not yes:
            return
        sector, path, scene = self.world["sector"], self.world["path"], self.world["scene"]
        before = read_text(scene)
        try:
            result = self.ask("layout_new", sector=sector)
        except BridgeError as error:
            self.call_from_thread(self.notify, "No layout made: %s" % error, severity="error")
            return
        self._undo_point([(scene, before), (path, None)], lambda: (self._fill_world_tree(), self.load_sector(sector, path, ".")))
        self.call_from_thread(self.notify, "Made %s; ctrl+u takes it back" % os.path.basename(path))
        self.call_from_thread(self._fill_world_tree)
        self.load_sector(sector, path, "Beacons/Entry", result)

    @work(thread=True, exclusive=True, group="world")
    def world_worker(self, command, done, file=None, **args):
        sector, path = self.world["sector"], self.world["path"]
        target = file or path
        before = read_text(target)
        try:
            result = self.ask(command, path=target, **args)
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not saved: %s" % error, severity="error")
            return
        if command == "scene_move" and not result.get("moved", True):
            self.call_from_thread(self.notify, "Already at top" if args.get("direction", 0) < 0 else "Already at bottom")
            return
        self._undo_point([(target, before)], lambda: self.load_sector(sector, path, self.world.get("picked", ".")))
        self.call_from_thread(self.notify, done)
        picked = result.get("node", args.get("node", "."))
        if target != path:
            picked = SCENE + picked
        if command == "scene_remove":
            picked = SCENE if target != path else self.world["nodes"].get(picked, {}).get("parent", ".")
        self.load_sector(sector, path, picked, result)

    # --- Constants ---

    # --- Strings ---

    def _load_strings(self, keep=None):
        try:
            self.strings_table = strings.load()
        except (OSError, ValueError) as error:
            self.strings_table = {}
            self.query_one("#string-status", Static).update("[red]%s[/red]" % escape(str(error)))
        self.strings_used = strings.used_keys()
        self._fill_strings(keep)

    def _fill_strings(self, keep=None):
        table = self.query_one("#strings", DataTable)
        table.clear()
        words = self.query_one("#strings-filter", Input).value.lower().split()
        problems = {}
        for key, problem in strings.problems(self.strings_table, self.strings_used):
            problems.setdefault(key, []).append(problem)
        self.strings_rows = []
        for key in sorted(set(self.strings_table) | set(problems)):
            entry = self.strings_table.get(key, {})
            haystack = " ".join([key] + [str(entry.get(language, "")) for language in strings.LANGUAGES]).lower()
            if words and not all(word in haystack for word in words):
                continue
            if self.strings_problems_only and key not in problems:
                continue
            self.strings_rows.append(key)
            cells = [key] + [str(entry.get(language, "")).replace("\n", " / ")[:STRING_CELL] for language in strings.LANGUAGES]
            table.add_row(*[escape(cell) for cell in cells], "[red]%s[/red]" % escape("; ".join(problems.get(key, []))))
        shown = len(self.strings_rows)
        self.query_one("#string-status", Static).update("%d keys%s, %d with problems%s" % (
            len(self.strings_table), (", %d shown" % shown) if shown != len(self.strings_table) else "", len(problems),
            "  (problems only: ctrl+e)" if self.strings_problems_only else ""))
        if keep in self.strings_rows:
            table.move_cursor(row=self.strings_rows.index(keep))

    @on(Input.Changed, "#strings-filter")
    def _strings_filter(self, _event):
        self._fill_strings(self.string_picked)

    @on(DataTable.RowHighlighted, "#strings")
    def _string_highlighted(self, event):
        if event.cursor_row < 0 or event.cursor_row >= len(self.strings_rows):
            return
        key = self.strings_rows[event.cursor_row]
        if key == self.string_picked:
            return
        self.string_picked = key
        entry = self.strings_table.get(key, {})
        for language in strings.LANGUAGES:
            self.query_one("#string-" + language, TextArea).load_text(str(entry.get(language, "")))
        problems = strings.entry_problems(entry) if entry else ["missing: not in the file yet (ctrl+s adds it)"]
        self.query_one("#string-detail", Static).update("[b]%s[/b]%s" % (escape(key), "".join(
            "\n[red]%s[/red]" % escape(problem) for problem in problems)))

    @on(DataTable.RowSelected, "#strings")
    def _string_selected(self, _event):
        self.query_one("#string-" + strings.LANGUAGES[0], TextArea).focus()

    def _write_strings(self, table, keep):
        before = strings.dumps(self.strings_table) if os.path.exists(strings.full_path()) else None
        strings.save(table)
        self.strings_table = table
        self._undo_point([(strings.full_path(), before)], lambda: self._load_strings(keep))
        self.string_picked = None
        self._fill_strings(keep)

    def action_save_string(self):
        key = self.string_picked
        if key is None:
            self.notify("Pick a key first")
            return
        entry = {language: self.query_one("#string-" + language, TextArea).text for language in strings.LANGUAGES}
        table = dict(self.strings_table)
        table[key] = entry
        self._write_strings(table, key)
        problems = strings.entry_problems(entry)
        self.notify("Saved %s%s" % (key, (": " + "; ".join(problems)) if problems else ""), severity="warning" if problems else "information")

    def action_new_string(self):
        def made(key):
            if not key:
                return
            if not strings.valid_key(key):
                self.notify("A key is lower_case words joined by dots: hud.button.dock", severity="error")
                return
            if key in self.strings_table:
                self.notify("%s is there already" % key, severity="warning")
            else:
                table = dict(self.strings_table)
                table[key] = {language: "" for language in strings.LANGUAGES}
                self._write_strings(table, key)
            self.query_one("#strings-filter", Input).value = ""
            self._fill_strings(key)
            self.string_picked = key
            entry = self.strings_table.get(key, {})
            for language in strings.LANGUAGES:
                self.query_one("#string-" + language, TextArea).load_text(str(entry.get(language, "")))
            problems = strings.entry_problems(entry) if entry else ["missing: not in the file yet (ctrl+s adds it)"]
            self.query_one("#string-detail", Static).update("[b]%s[/b]%s" % (escape(key), "".join(
                "\n[red]%s[/red]" % escape(problem) for problem in problems)))
            self.query_one("#string-" + strings.LANGUAGES[0], TextArea).focus()
        self.push_screen(NameScreen("New string: its key (code reads it as Strings.t(\"key\"))", "section.what"), made)

    def action_delete_string(self):
        key = self.string_picked
        if key not in self.strings_table:
            self.notify("Pick a key that is in the file")
            return
        where = self.strings_used.get(key)

        def answered(yes):
            if yes:
                table = dict(self.strings_table)
                del table[key]
                self._write_strings(table, None)
                self.notify("Deleted %s (ctrl+u puts it back)" % key)
        self.push_screen(ConfirmScreen("Delete %s?%s" % (key, ("  It is used in " + where) if where else "")), answered)

    def action_strings_problems_only(self):
        self.strings_problems_only = not self.strings_problems_only
        self._fill_strings(self.string_picked)

    def action_find_string(self):
        self.query_one("#strings-filter", Input).focus()

    def action_reload_strings(self):
        self.string_picked = None
        self._load_strings()
        self.notify("Strings read again")

    def _load_constants(self):
        self.constant_entries = constants.parse(read_text(self.constants_path))
        self._fill_constants_tree()
        if self.constant_picked is None:
            self.query_one("#const-value", Input).display = False
            self.query_one("#const-text", TextArea).display = False

    def action_reload_constants(self):
        self._load_constants()
        if self.constant_picked:
            self._show_constant(self.constant_picked)
        self.notify("Read Constants.gd again")

    def _fill_constants_tree(self):
        words = self.query_one("#const-filter", Input).value.lower().split()
        tree = self.query_one("#const-tree", Tree)
        tree.clear()
        groups = {}
        for entry in self.constant_entries:
            text = (entry.name + " " + entry.comment + " " + " ".join(entry.doc)).lower()
            if not all(word in text for word in words):
                continue
            group = entry.family if self.constants_by_kind else entry.section
            groups.setdefault(group, []).append(entry)
        order = [family for family in constants.FAMILIES if family in groups] if self.constants_by_kind else list(groups)
        for group in order:
            node = tree.root.add("%s (%d)" % (group, len(groups[group])), expand=bool(words))
            for entry in groups[group]:
                node.add_leaf(entry.name, data=entry.name)

    @on(Input.Changed, "#const-filter")
    def _constants_filtered(self, _event):
        self._fill_constants_tree()

    def action_group_constants(self):
        self.constants_by_kind = not self.constants_by_kind
        self._fill_constants_tree()
        self.notify("Constants by " + ("kind of value" if self.constants_by_kind else "section"))

    def action_find_constant(self):
        self.query_one("#const-filter", Input).focus()

    def _entry(self, name):
        return next((entry for entry in self.constant_entries if entry.name == name), None)

    @on(Tree.NodeHighlighted, "#const-tree")
    def _constant_picked(self, event):
        if event.node.data:
            self._show_constant(event.node.data)

    def _show_constant(self, name, status=""):
        entry = self._entry(name)
        if entry is None:
            return
        self.constant_picked = name
        lines = ["[b]%s[/b]  [dim]%s%s · %s · line %d[/dim]" % (
            name, entry.family, (" (declared %s)" % entry.annotation) if entry.annotation else "", entry.section, entry.first + 1)]
        if entry.comment:
            lines.append(entry.comment)
        if entry.doc:
            lines.append("[dim]%s[/dim]" % "\n".join(entry.doc))
        self.query_one("#const-detail", Static).update("\n".join(lines))
        value_input = self.query_one("#const-value", Input)
        text_area = self.query_one("#const-text", TextArea)
        value_input.display = not entry.multiline()
        text_area.display = entry.multiline()
        if entry.multiline():
            text_area.load_text(entry.value)
        else:
            value_input.value = entry.value
        self.query_one("#const-status", Static).update(status)

    def action_save_constant(self):
        entry = self._entry(self.constant_picked or "")
        if entry is None:
            return
        new_value = self.query_one("#const-text", TextArea).text if entry.multiline() else self.query_one("#const-value", Input).value
        if new_value == entry.value:
            self.notify("Nothing changed")
            return
        problem = constants.check_value(entry, new_value)
        if problem:
            self.notify("Not saved: %s" % problem, severity="error")
            return
        self.constant_worker(entry.name, new_value)

    @work(thread=True, exclusive=True, group="constants")
    def constant_worker(self, name, new_value):
        before = read_text(self.constants_path)
        entry = next((e for e in constants.parse(before) if e.name == name), None)
        if entry is None:
            self.call_from_thread(self.notify, "%s is no longer in the file" % name, severity="error")
            return
        new_text = constants.set_value(before, entry, new_value)
        try:
            parses = self.ask("check_script", source=new_text)["ok"]
        except BridgeError as error:
            self.call_from_thread(self.notify, "Not saved: %s" % error, severity="error")
            return
        if not parses:
            log = [line for line in getattr(self.bridge, "log", [])[-6:] if "rror" in line]
            self.call_from_thread(self._show_constant, name, "[red]Not saved: Godot cannot parse it.[/red]\n" + "\n".join(log))
            return
        write_text(self.constants_path, new_text)
        self._undo_point([(self.constants_path, before)], self._constants_undone)
        self.call_from_thread(self._constant_saved, name)

    def _constant_saved(self, name):
        self._load_constants()
        self._show_constant(name, "[green]Saved.[/green] Godot restarts to read it; the checks run again.")
        self.restart_bridge()

    def _constants_undone(self):
        self._load_constants()
        if self.constant_picked:
            self._show_constant(self.constant_picked, "Put back as it was.")
        self.restart_bridge()

    # --- Tools: status ---

    def _evolution_dir(self):
        return os.path.join(self.user_dir, "evolution") if self.user_dir else None

    def _show_status(self):
        self.query_one("#tools-status", Static).update(tools_status(self._evolution_dir(), self.maintainer))

    def action_toggle_maintainer(self):
        self.maintainer = not self.maintainer
        self._fill_tasks()
        self._show_status()
        self.refresh_bindings()
        self.notify("Maintainer tasks shown (docs/MAINTAINING.md)" if self.maintainer else "Maintainer tasks hidden")

    def action_refresh_status(self):
        self._show_status()

    def action_stop_evolution(self):
        folder = self._evolution_dir()
        if folder is None or not (evolution.status(folder) or {}).get("running"):
            self.notify("Evolution is not running", severity="warning")
            return
        with open(os.path.join(folder, "stop"), "w"):
            pass
        self.notify("Asked evolution to save and stop (it does at its next check)")
        self._show_status()

    def action_new_era(self):
        folder = self._evolution_dir()
        if folder and (evolution.status(folder) or {}).get("running"):
            self.notify("Evolution is running: x stops it, then n again once it says stopped", severity="warning")
            return
        self._ask_task(tasks.TASKS_BY_KEY["new_era"])

    def action_open_output(self):
        newest = newest_files(tasks.OUT_DIR, 1)
        if not newest:
            self.notify("Nothing in .dev/out/ yet", severity="warning")
            return
        open_file(newest[0])

    # --- Tasks ---

    def action_cycle_task_sort(self):
        modes = ("group", "title", "key")
        self.task_sort = modes[(modes.index(self.task_sort) + 1) % len(modes)]
        self._fill_tasks()
        labels = {"group": "group", "title": "task (A-Z)", "key": "command (A-Z)"}
        self.notify("Tools sorted by %s" % labels[self.task_sort])

    def action_find_tasks(self):
        self.query_one("#tasks-filter", Input).focus()

    @on(Input.Changed, "#tasks-filter")
    def _tasks_filtered(self, _event):
        self._fill_tasks()

    def _fill_tasks(self):
        try:
            words = self.query_one("#tasks-filter", Input).value.lower().split()
        except NoMatches:
            words = []
        shown = []
        for task in tasks.TASKS:
            if not (self.maintainer or not task.maintainer):
                continue
            haystack = " ".join((task.group, task.title, task.key, task.about)).lower()
            if words and not all(word in haystack for word in words):
                continue
            shown.append(task)
        if self.task_sort == "title":
            shown.sort(key=lambda t: (t.title.lower(), t.key.lower()))
        elif self.task_sort == "key":
            shown.sort(key=lambda t: t.key.lower())
        table = self.query_one("#tasks", DataTable)
        table.clear()
        for task in shown:
            table.add_row(task.group, task.title, task.key, key=task.key)

    @on(DataTable.RowHighlighted, "#tasks")
    def _show_task(self, event):
        task = tasks.TASKS_BY_KEY[event.row_key.value]
        values = task.defaults(tasks.load_last())
        preview = ""
        if task.key != "new_model" and not tasks.missing(task, values):
            try:
                preview = "$ " + " ".join(str(part) for part in task.build(values))
            except Exception:  # A preview only
                preview = ""
        self.query_one("#task-detail", Static).update("[b]%s[/b]  %s\n%s" % (escape(task.title), escape(task.about), escape(preview)))

    @on(DataTable.RowSelected, "#tasks")
    def _task_picked(self, event):
        self._ask_task(tasks.TASKS_BY_KEY[event.row_key.value])


    def _ask_task(self, task):
        last = tasks.load_last()
        values = task.defaults(last)
        if not task.asks:
            self.run_task(task, values)
            return

        def answered(answers):
            if answers is None:
                return
            last[task.key] = answers
            tasks.save_last(last)
            self.run_task(task, answers)
        self.push_screen(AskScreen(task, values), answered)

    @on(Button.Pressed, "#sector-economy")
    def _sector_economy(self):
        self.show_economy(self.world.get("sector"))

    @on(Button.Pressed, "#sector-location")
    def _sector_location(self):
        self.action_open_world_location()

    @on(Button.Pressed, "#sector-galaxy")
    def _sector_galaxy(self):
        self.galaxy_worker()

    @work(thread=True, exclusive=True, group="galaxy")
    def galaxy_worker(self):
        try:
            view = self.ask("galaxy")
        except BridgeError as error:
            self.call_from_thread(self.notify, "Galaxy: %s" % error, severity="error")
            return
        self.call_from_thread(self.push_screen, GalaxyScreen(view), self._galaxy_done)

    def _galaxy_done(self, picked):
        if not picked:
            return
        row = picked["sector"]
        if picked["action"] == "location":
            self.open_in_data(row["path"])
        elif picked["action"] == "world":
            layout = row.get("layout") or (SECTORS_DIR + "%s/%s_layout.tscn" % (row["id"], row["id"]))

            def go():
                self._activate_tab("world")
                self.load_sector(row["id"], layout, ".")
            self._guard_world_dirty(row["id"], go)

    def action_open_world_location(self):
        """Opens the open (or highlighted) sector's LocationTemplate (music, connections, position) in Data."""
        tree = self.query_one("#world-tree", Tree)
        data = (tree.cursor_node.data or {}) if tree.cursor_node is not None else {}
        path = data.get("location")
        if not path:
            sector = data.get("sector") or (self.world.get("sector") if self.world else None)
            if not sector:
                self.notify("Open a sector first", severity="warning")
                return
            path = LOCATIONS_DIR + "%s.tres" % sector
        if not os.path.exists(file_path(path)):
            self.notify("No location file at %s" % path, severity="warning")
            return
        self.open_in_data(path)

    def action_parts_economy(self):
        """The economy of the highlighted trade route's sector (else the open one, else Elace)."""
        table = self.query_one("#parts", DataTable)
        sector = self.world.get("sector") or economy.DEFAULT_SECTOR
        if self.parts_kind == "trade" and self.parts_rows and table.cursor_row is not None and table.cursor_row < len(self.parts_rows):
            sector = self.parts_rows[table.cursor_row]["sector"]
        self.show_economy(sector)

    def show_economy(self, sector):
        if not sector:
            self.notify("Open a sector first", severity="warning")
            return
        self.economy_worker(sector)

    @work(thread=True, exclusive=True, group="economy")
    def economy_worker(self, sector):
        self.call_from_thread(self._set_loading, "#world-map", True)
        self.call_from_thread(self._set_loading, "#parts", True)
        try:
            view = self.ask("economy", sector=sector)
        except BridgeError as error:
            self.call_from_thread(self.notify, "Economy: %s" % error, severity="error")
            return
        finally:
            self.call_from_thread(self._set_loading, "#world-map", False)
            self.call_from_thread(self._set_loading, "#parts", False)
        self.call_from_thread(self.push_screen, EconomyScreen(view, self.economy_ship), lambda picked: self._economy_done(view, picked))

    def _economy_done(self, view, picked):
        self.economy_ship = picked["ship"] or self.economy_ship
        if picked["node"]:
            def go():
                self._activate_tab("world")
                self.load_sector(view["sector"], view["layout"], picked["node"])
            self._guard_world_dirty(view["sector"], go)

    def action_review_changes(self):
        def done(line):
            if line:
                self.notify("Committed: " + line)
                self._show_status()
        self.push_screen(ChangesScreen(self.changes_source), done)

    def run_task(self, task, values, wait=True):
        """Runs `task` in the terminal (the menu steps aside), then comes back and refreshes."""
        lacking = tasks.missing(task, values)
        if lacking:
            self.notify("Missing: " + ", ".join(lacking), severity="error")
            return
        with self.suspend():
            started = time.time()
            code = tasks.run(task, values)
            if code == 0 and task.key == "refit_archetypes":
                code = tasks.run(tasks.TASKS_BY_KEY["classify_presets"], {"check": "no"})
            if wait:
                print("\n[%s] exit %d after %s. Enter: back to the menu" % (task.key, code, tasks.elapsed(time.time() - started)), end="", flush=True)
                try:
                    input()
                except EOFError:
                    pass
        self._show_status()
        # Any task may change content (new_era, export_presets, pick_archetypes, release...): the
        # full check takes under 2 s, so every view is read again after every task.
        self._fill_data_tree()
        self._fill_world_tree()
        if self.world:
            exists = any((child.data or {}).get("sector") == self.world["sector"]
                         for child in self.query_one("#world-tree", Tree).root.children)
            if not exists:
                self.world = {}
            elif self.query_one("#world-form", Form).is_dirty():
                self._rebuild_open_sector_tree()
            else:
                self.load_sector(self.world["sector"], self.world["path"], self.world.get("picked", "."))
        self._load_constants()
        self._load_strings()
        self.refresh_models_worker()
        self.refresh_views_worker()
        self.refresh_parts_worker()
        self.refresh_look_worker()
        self.check_all_worker()


def main():
    DevApp().run()
