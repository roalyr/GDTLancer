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


from .forms import (  # noqa: E402,F401
    ROSTER_JOBS, FieldEditor, Form, ListEditor, ListRow, PairRow, PairsEditor,
    RosterEditor, RosterEntryScreen, Special, applies, clear_project_files_cache,
    project_files, same,
)
from .modals import (  # noqa: E402,F401
    ECONOMY_VIEWS, FACTION_PRESETS, FACTION_PRESETS_BY_KEY, HELP, AskScreen,
    BodyScreen, ChangesScreen, ConfirmScreen, EconomyScreen, FactionCreateScreen,
    GalaxyScreen, HelpScreen, MarkerCreateScreen, NameScreen, SearchScreen,
    humanize_node_name, snake_id, title_of,
)
from .panes import (  # noqa: E402,F401
    PART_COLUMNS, PART_MODES, PART_TITLES, ArchetypesPane, ConstantsPane, DataPane,
    FactionsPane, FilterChip, LookPane, ModelsPane, OpenTable, OverviewPane,
    PartsPane, RunTable, StringsPane, TasksPane, WorldPane, _sits, trade_cells, trade_detail,
)
from .specials import (  # noqa: E402,F401
    BEACON_PRESETS, BEACON_PRESETS_BY_KEY, CANONICAL_ORDER, FAMILIES,
    HAVEN_PRESETS, HAVEN_PRESETS_BY_KEY, PILOT_LEVELS, PILOT_MAX_WEIGHTS, WEIGHTS,
    archetype_order, build_specials, constant_number, paint_material_choices,
    shares_line, standing_words,
)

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

GENE_BAR = 30  # Characters of a gene's bar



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



def rock_list_text(paths):
    """FIELD_ROCK_MODELS's value as GDScript: two paths a line."""
    lines = ["\t" + ", ".join('"%s"' % path for path in paths[i:i + 2]) + "," for i in range(0, len(paths), 2)]
    return "[\n" + "\n".join(lines) + "\n]"



def traffic_count(faction):
    """How many of a faction's ships travel (FactionTemplate.traffic)."""
    traffic = faction.get("traffic") or {}
    return sum(int(n) for n in traffic.values()) if isinstance(traffic, dict) else 0


# --- Form fields ----------------------------------------------------------------------------------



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
        self._suppress_const_highlight = False
        self.strings_table = {}  # strings.json as loaded or last saved
        self.strings_used = {}  # Keys the code names (strings.used_keys)
        self.strings_rows = []  # The keys the table shows, in order
        self.string_picked = None
        self.strings_problems_only = False
        self._suppress_string_highlight = False
        self._const_base_detail = ""
        self._string_base_detail = ""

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
            "tab", "quit", "help", "undo_save", "review_changes", "toggle_maintainer", "stop_evolution", "new_era", "open_output",
            "model", "toggle_field_rock", "edit_model_scene", "cycle_model_sort", "cycle_task_sort", "fix_loops", "fix", "look_task",
            "view_pattern_sheet", "edit_world_scene", "open_world_location", "rename_world_node", "world_economy", "world_galaxy",
            "move_world_node", "map_zoom_key", "map_side_toggle", "map_visibility_toggle", "map_pan",
            "parts", "parts_economy", "play_start", "archetype", "toggle_war", "toggle_rival", "edit_faction",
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

    FILTER_TARGETS = {
        "models-filter": "#models",
        "data-filter": "#data-tree",
        "const-filter": "#const-tree",
        "strings-filter": "#strings",
        "tasks-filter": "#tasks",
        "parts-filter": "#parts",
    }

    @on(Input.Submitted)
    def _filter_submitted(self, event):
        target = self.FILTER_TARGETS.get(event.input.id or "")
        if target:
            try:
                self.query_one(target).focus()
            except NoMatches:
                pass

    def on_key(self, event):
        focused = self.focused
        if not isinstance(focused, Input):
            return
        target = self.FILTER_TARGETS.get(focused.id or "")
        if not target:
            return
        if event.key == "down":
            try:
                self.query_one(target).focus()
                event.prevent_default()
            except NoMatches:
                pass
        elif event.key == "escape":
            if focused.value:
                focused.value = ""
            else:
                try:
                    self.query_one(target).focus()
                except NoMatches:
                    pass
            event.prevent_default()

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

    def _on_ui(self, fn, *args, **kwargs):
        try:
            self.call_from_thread(fn, *args, **kwargs)
        except RuntimeError:
            fn(*args, **kwargs)

    def invalidate_for_paths(self, paths):
        """Refreshes sibling views/caches affected by edits, undos, or reverts to `paths`."""
        rels = [p[len("res://"):] if str(p).startswith("res://") else str(p) for p in paths if p]
        if not rels:
            return
        clear_project_files_cache()
        need_views = False
        need_parts = False
        need_look = False
        need_data_tree = False
        need_world_tree = False
        need_world_reload = False
        need_strings = False
        need_constants = False
        for rel in rels:
            if rel.startswith("database/factions/"):
                need_views = True
                need_data_tree = True
            elif rel.startswith("scenes/levels/sectors/"):
                need_views = True
                need_parts = True
                need_world_tree = True
                if self.world and rel.startswith("scenes/levels/sectors/" + self.world.get("sector", "") + "/"):
                    need_world_reload = True
            elif rel.startswith("database/locations/"):
                need_world_tree = True
                need_data_tree = True
            elif rel.startswith(("database/commodities/", "database/game_starts/", "tools/data/part_designs/", "database/compiled/parts/")):
                need_parts = True
                need_data_tree = True
            elif rel.startswith(("tools/data/ship_designs/", "database/compiled/archetypes/")):
                need_views = True
                need_data_tree = True
            elif rel.startswith(("assets/art/materials_generic/", "assets/art/shaders/")):
                need_look = True
                need_views = True
                need_data_tree = True
            elif rel == "database/strings/strings.json":
                need_strings = True
            elif rel == "src/autoload/Constants.gd":
                need_constants = True
        if need_constants:
            self._on_ui(self._load_constants)
            self._on_ui(self.restart_bridge)
            return
        if need_data_tree:
            self._on_ui(self._fill_data_tree)
        if need_world_tree:
            self._on_ui(self._fill_world_tree)
        if need_world_reload and self.world:
            self._on_ui(self.load_sector, self.world["sector"], self.world["path"], self.world.get("picked", "."))
        if need_views:
            self._on_ui(self.refresh_views_worker)
        if need_parts:
            self._on_ui(self.refresh_parts_worker)
        if need_look:
            self._on_ui(self.refresh_look_worker)
        if need_strings:
            self._on_ui(self._load_strings, self.string_picked)
        self._recheck()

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
        self.invalidate_for_paths([path for path, _ in files])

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
        if self.strings_table:
            for key, prob in strings.problems(self.strings_table, self.strings_used):
                problems.append(("strings", key, prob))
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
            out = subprocess.run(["git", "status", "--porcelain"],
                                 cwd=tasks.ROOT, capture_output=True, text=True, timeout=20).stdout
        except (OSError, subprocess.TimeoutExpired):
            return []
        return [line[3:] for line in out.splitlines() if line.strip()]

    @staticmethod
    def _is_content_path(path):
        return path.startswith(("schema/", "database/", "tools/data/ship_designs/", "tools/data/part_designs/",
                                "assets/", "scenes/", "src/autoload/Constants.gd"))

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
        stale_models = [row for row in self.model_rows if row.stale]
        rows = list(problems)
        for row in stale_models:
            rows.append(("stale-model", row.scene or row.name, "Changed in Blender since last import (Enter: Models, i imports)"))
        if self.catalog:
            rows.append(("stale-catalog", "tools/data/CATALOG.md", "Out of date (Enter/f: recompile archetypes & catalog)"))
        for sname in self.stale_shaders:
            rows.append(("stale-shader", "res://assets/art/shaders/" + sname, "Out of date with shader_common.glsl (Enter/y: sync)"))
        self.problems = rows
        table = self.query_one("#problems", DataTable)
        table.clear()
        for row in rows:
            table.add_row(*[escape(str(cell)) for cell in row])
        lines = ["[green]Every content rule holds.[/green]" if not problems else "[red]%s[/red] (below)." % plural(len(problems), "problem")]
        if stale_models:
            lines.append("[yellow]Changed in Blender since the last import:[/yellow] %s (5 Art & Audio > Models: i)" % ", ".join(r.name for r in stale_models))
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
        content_changed = [p for p in changed if self._is_content_path(p)]
        other_count = len(changed) - len(content_changed)
        extra = " (+%s other)" % plural(other_count, "file") if other_count else ""
        lines.append("Content changed since the last commit: %s%s%s" % (
            plural(len(content_changed), "file"), extra,
            (": " + ", ".join(content_changed[:6]) + (" ..." if len(content_changed) > 6 else "")) if content_changed else ""))
        self._set_summary("\n".join(lines))

    def action_open_problem(self):
        """The picked problem's file, where it is edited: World for a sector/layout, Models for a model, Strings for a key, else Data."""
        table = self.query_one("#problems", DataTable)
        if not self.problems or table.cursor_row is None or table.cursor_row >= len(self.problems):
            return
        section, path, problem_text = self.problems[table.cursor_row]
        if section == "strings":
            self._activate_tab("strings-tab")
            self.query_one("#strings-filter", Input).value = path
            self._fill_strings(path)
            if path in self.strings_rows:
                self._show_string(path)
            return
        if section == "stale-catalog":
            self.action_fix("refit_archetypes")
            return
        if section == "stale-shader":
            self.action_look_task("shaders_sync")
            return
        if section == "stale-model":
            self._activate_tab("models-tab")
            for index, row in enumerate(self._shown_model_rows):
                if row.scene == path or row.name == path:
                    self.query_one("#models", DataTable).move_cursor(row=index)
                    break
            return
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
            for index, row in enumerate(self._shown_model_rows):
                if row.scene == path:
                    self.query_one("#models", DataTable).move_cursor(row=index)
                    break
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

    @work(thread=True, exclusive=True, group="fixer")
    def _run_fixer_worker(self, keys):
        """Runs fast derived-data tasks in the background without suspending the TUI on success."""
        for key in keys:
            task = tasks.TASKS_BY_KEY[key]
            values = task.defaults(tasks.load_last())
            if key == "classify_presets":
                values = {"check": "no"}
            cmd = task.build(values)
            problem = tasks.program_problem(cmd)
            if problem:
                self.call_from_thread(self.notify, "%s: %s" % (task.title, problem), severity="error")
                return
            self.call_from_thread(self.notify, "Running %s..." % task.title)
            try:
                proc = subprocess.run([str(p) for p in cmd], cwd=tasks.ROOT, env=tasks.environment(),
                                      capture_output=True, text=True, timeout=180)
            except (OSError, subprocess.TimeoutExpired) as error:
                self.call_from_thread(self.notify, "%s failed: %s" % (task.title, error), severity="error")
                return
            if proc.returncode != 0:
                tail = (proc.stderr or proc.stdout or "").strip().splitlines()[-3:]
                self.call_from_thread(self.notify, "%s failed (exit %d): %s" % (task.title, proc.returncode, " | ".join(tail)),
                                      severity="error", timeout=10)
                return
        self.call_from_thread(self.notify, "Done: %s" % ", ".join(tasks.TASKS_BY_KEY[k].title for k in keys))
        self.call_from_thread(clear_project_files_cache)
        self._refresh_views()
        self._refresh_parts()
        self._refresh_look()
        self._check_all()

    def action_fix_loops(self):
        self._run_fixer_worker(["fix_loops"])

    def action_fix(self, key):
        """Runs derived-data compile tasks in the background without suspending the TUI."""
        if key == "refit_archetypes":
            self._run_fixer_worker(["refit_archetypes", "classify_presets"])
        elif key in ("apply_laws", "shaders_sync", "fix_loops", "classify_presets"):
            self._run_fixer_worker([key])
        else:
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
            lines.append("Primitive placeholder in Constants.PART_FORMS (press c to edit shape)")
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
            if row.kind not in ("ship", "station"):
                self.notify("Review sheets are for ships and stations (got %s)" % row.kind, severity="warning")
                return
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
                    self.notify("%s is a primitive placeholder: press c to edit PART_FORMS" % row.name, severity="warning")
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
            self._guard_data_dirty(os.path.basename(info["path"]), lambda: self.load_file(info["path"]))
        elif "kind" in info:
            kind = data.KINDS_BY_KEY[info["kind"]]
            self.query_one("#data-form", Form).title("[b]%s[/b]  %s\n%s" % (kind.title, kind.folder(), kind.about))

    @work(thread=True, exclusive=True, group="form")
    def load_file(self, path, result=None):
        self.call_from_thread(self._set_loading, "#data-form", True)
        preview = None
        try:
            schema = self.ask("schema", path=path)
            read = self.ask("read", path=path)
            if path.startswith("res://tools/data/part_designs/"):
                try:
                    preview = self.ask("part_preview", path=path)
                except BridgeError:
                    preview = None
        except BridgeError as error:
            self.call_from_thread(self.notify, "%s: %s" % (path, error), severity="error")
            return
        finally:
            self.call_from_thread(self._set_loading, "#data-form", False)
        self.call_from_thread(self._show_file, path, schema, read, result, preview)

    @staticmethod
    def _part_preview_line(preview):
        if not isinstance(preview, dict) or not preview.get("id"):
            return ""
        bits = [str(preview["id"]), "%.0f kg" % float(preview.get("mass", 0.0)), "%d WP" % int(preview.get("base_value", 0))]
        if preview.get("mount_size"):
            bits.append(str(preview["mount_size"]))
        if float(preview.get("damage", 0.0)) > 0.0:
            bits.append("dmg %.1f / %.2fs (%.1f dps)" % (float(preview["damage"]), float(preview.get("cycle_time", 0.0)), float(preview.get("dps", 0.0))))
        if float(preview.get("optimal_range", 0.0)) > 0.0:
            bits.append("range %.0fm" % float(preview["optimal_range"]))
        mods = preview.get("stat_modifiers")
        if isinstance(mods, dict) and mods:
            bits.append(", ".join("%s %+g" % (k, v) for k, v in sorted(mods.items())))
        return "Compiled preview: " + " · ".join(bits)

    def _show_file(self, path, schema, read, result, preview=None):
        self.open_file = path
        kind = data.kind_of(path)
        form = self.query_one("#data-form", Form)
        title = "[b]%s[/b] · %s  [dim](%s%s)[/dim]" % (os.path.basename(path), path, schema["class"], (", " + kind.title) if kind else "")
        pline = self._part_preview_line(preview)
        if pline:
            title += "\n[cyan]%s[/cyan]" % escape(pline)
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
        self.invalidate_for_paths([p for p, _ in undo_entries])
        if path.startswith("res://tools/data/ship_designs/"):
            self.call_from_thread(self.notify, "Saved %s — press f (refit_archetypes) to recompile" % os.path.basename(path), severity="warning", timeout=8)
        elif path.startswith("res://tools/data/part_designs/"):
            self.call_from_thread(self.notify, "Saved %s — press a (apply_laws) to recompile" % os.path.basename(path), severity="warning", timeout=8)
        elif synced:
            label = "synced mutual diplomacy" if path.startswith(FACTIONS_DIR) else "synced reciprocal connections"
            self.call_from_thread(self.notify, "Saved %s (%s: %s)" % (os.path.basename(path), label, ", ".join(synced)))
        else:
            self.call_from_thread(self.notify, "Saved %s (%s)" % (os.path.basename(path), ", ".join(sorted(values))))
        self.load_file(path, result)

    def action_reload_file(self):
        if self.open_file is not None:
            self._guard_data_dirty("reloading " + os.path.basename(self.open_file), lambda: self.load_file(self.open_file))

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
            self.invalidate_for_paths([path])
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
        self.invalidate_for_paths([path])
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
            banner = self.query_one("#duel-banner", Static)
            if self.duel_first is None:
                self.duel_first = design["name"]
                banner.update("[yellow]Duel armed: %s selected — pick opponent and press d (d on %s cancels)[/yellow]" % (design["name"], design["name"]))
                self.notify("%s picked: d on its opponent starts the duel (d on it again cancels)" % design["name"])
            elif self.duel_first == design["name"]:
                self.duel_first = None
                banner.update("")
                self.notify("Duel cancelled")
            else:
                first, self.duel_first = self.duel_first, None
                banner.update("")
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

    @on(DataTable.RowSelected, "#archetypes")
    def _archetype_selected(self, _event):
        self.action_archetype("design")

    def open_in_data(self, path):
        def go():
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
        if self.open_file == path:
            self._activate_tab("data")
            return
        self._guard_data_dirty(os.path.basename(path), go)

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
            wars.add_column(faction.get("tag") or faction["id"], key=faction["id"])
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

    @on(DataTable.CellHighlighted, "#wars")
    def _wars_cell_highlighted(self, event):
        factions = self.faction_view.get("factions", [])
        row, col = event.coordinate.row, event.coordinate.column - 1
        if not (0 <= row < len(factions) and 0 <= col < len(factions)):
            return
        a, b = factions[row], factions[col]
        if row == col:
            text = "[b]%s[/b]: own faction" % a.get("display_name", a["id"])
        elif b["id"] in a.get("at_war", []):
            text = "[red]%s vs %s: WAR[/red] — ships attack on sight, docks closed (w toggles peace)" % (
                a.get("display_name", a["id"]), b.get("display_name", b["id"]))
        elif b["id"] in a.get("at_rival", []):
            text = "[yellow]%s vs %s: RIVAL[/yellow] — docks closed, no open war (r clears, w declares war)" % (
                a.get("display_name", a["id"]), b.get("display_name", b["id"]))
        else:
            text = "%s vs %s: peace (w toggles war, r toggles rival)" % (
                a.get("display_name", a["id"]), b.get("display_name", b["id"]))
        self.query_one("#faction-detail", Static).update(text)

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
            section = str(result.get("section") or "")
            if rel.startswith("scenes/levels/sectors/") and rel.endswith(".tscn"):
                sector = os.path.basename(os.path.dirname(rel))
                layout = SECTORS_DIR + "%s/%s_layout.tscn" % (sector, sector)
                needle = section[len("node "):].strip() if section.startswith("node ") else ""

                def go():
                    self._activate_tab("world")
                    self.load_sector(sector, layout, "." if rel.endswith("_layout.tscn") else SCENE, find_needle=needle)
                self._guard_world_dirty(sector, go)
            elif rel == "database/strings/strings.json":
                self._activate_tab("strings-tab")
                key_found = self._string_key_at_line(rel, int(result.get("line", 1)))
                if key_found:
                    self.query_one("#strings-filter", Input).value = key_found
                    self._fill_strings(key_found)
                    self._show_string(key_found)
            elif rel == "src/autoload/Constants.gd":
                self._activate_tab("constants")
                line_idx = int(result.get("line", 1)) - 1
                entry = next((e for e in self.constant_entries if e.first <= line_idx < e.end), None)
                if entry is not None:
                    self._show_constant(entry.name)
            elif rel.endswith(".gdshader"):
                self._activate_tab("look-tab")
            elif rel.startswith("scenes/prefabs/") and rel.endswith(".tscn"):
                self._activate_tab("models-tab")
                for idx, row in enumerate(self._shown_model_rows):
                    if row.scene == res_path:
                        self.query_one("#models", DataTable).move_cursor(row=idx)
                        break
            elif rel.endswith(".tres") and any(res_path in kind.files() for kind in data.KINDS):
                self.open_in_data(res_path)
            else:
                self.notify("%s:%d" % (rel, result["line"]))
        self.push_screen(SearchScreen(), picked)

    @staticmethod
    def _string_key_at_line(rel, line_no):
        try:
            with open(os.path.join(tasks.ROOT, rel), encoding="utf-8", errors="ignore") as handle:
                lines = handle.read().splitlines()
        except OSError:
            return ""
        for idx in range(min(line_no - 1, len(lines) - 1), -1, -1):
            m = re.match(r'^ "([a-z0-9_.]+)":\s*\{', lines[idx])
            if m:
                return m.group(1)
        return ""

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
        """{field: Special} for the file or node with `script` (delegates to specials.build_specials)."""
        return build_specials(self, script, values)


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

    def action_find_parts(self):
        self.query_one("#parts-filter", Input).focus()

    @on(Input.Changed, "#parts-filter")
    def _parts_filtered(self, _event):
        self._show_parts()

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
        try:
            words = self.query_one("#parts-filter", Input).value.lower().split()
        except NoMatches:
            words = []
        if words:
            rows = [r for r in rows if all(w in json.dumps(r).lower() for w in words)]
        if kind == "trade":
            rows = sorted(rows, key=lambda row: (row.get("sector") == "sector_arena", not row["factions"], -(row["sale"] - row["buy"]), row["km"]))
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
            def go():
                self._activate_tab("world")
                self.load_sector(row["sector"], row["layout"], row["node"])
            self._guard_world_dirty(row["sector"], go)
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
        try:
            view["sound_slots"] = self.ask("sound_slots")
        except (BridgeError, AssertionError):
            view["sound_slots"] = []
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
        slots = view.get("sound_slots") or []
        filled = sum(1 for s in slots if s.get("path"))
        tree.root.add_leaf("Sound bank (%d/%d filled)" % (filled, len(slots)) if slots else "Sound bank", data={"look": "sounds"})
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
        elif info.get("look") == "sounds":
            self.open_in_data("res://database/sounds/sound_bank.tres")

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
        elif what == "sounds":
            slots = view.get("sound_slots") or []
            lines.append("[b]Sound bank[/b] (database/sounds/sound_bank.tres; Enter opens it in Data):")
            for slot in slots:
                want_loop = slot.get("kind") in ("loop", "ambient")
                path = slot.get("path") or ""
                if not path:
                    state = "[dim]empty[/dim]"
                elif bool(slot.get("loops")) != want_loop:
                    state = "[red]wrong loop[/red]"
                else:
                    state = "[green]OK[/green]"
                lines.append("  %-24s %-8s %s  %s" % (slot.get("slot", ""), slot.get("kind", ""), state, os.path.basename(path) if path else ""))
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
        term_h = self.size.height or 50
        max_rows = max(10, min(26, term_h // 3))
        return worldmap.render(self.world["map"], node_path, columns=columns, rows=None, max_rows=max_rows, colors=colors,
                               zoom=getattr(self, "map_zoom", 1), side=getattr(self, "map_side", False),
                               hidden=getattr(self, "map_hidden", set()), legend=False,
                               pan=getattr(self, "map_pan", (0, 0)))

    def action_reload_sector(self):
        if self.world:
            self._guard_world_dirty("reloading " + self.world["sector"],
                                    lambda: self.load_sector(self.world["sector"], self.world["path"], self.world["picked"]))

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

    def action_rename_world_node(self):
        if not self.world:
            return
        picked = self.world.get("picked", ".")
        if picked in (".", SCENE) or picked.startswith(SCENE) or picked not in self.world.get("nodes", {}):
            self.notify("Pick a layout marker node to rename", severity="warning")
            return
        current_name = self.world["nodes"][picked]["name"]

        def renamed(new_name):
            if not new_name or new_name == current_name:
                return
            self.world_worker("scene_rename", "Renamed %s to %s" % (current_name, new_name), node=picked, name=new_name)
        self.push_screen(NameScreen("Rename %s to:" % current_name, current_name), renamed)

    def action_world_economy(self):
        self.show_economy(self.world.get("sector"))

    def action_world_galaxy(self):
        self.galaxy_worker()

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
        self.invalidate_for_paths([target])
        self.call_from_thread(self.notify, done)
        picked = result.get("node", args.get("node", "."))
        if target != path:
            picked = SCENE + picked
        if command == "scene_remove":
            picked = SCENE if target != path else self.world["nodes"].get(picked, {}).get("parent", ".")
        self.load_sector(sector, path, picked, result)

    # --- Constants ---

    # --- Strings ---

    def _string_is_dirty(self):
        if self.string_picked is None:
            return False
        entry = self.strings_table.get(self.string_picked, {})
        try:
            return any(self.query_one("#string-" + lang, TextArea).text != str(entry.get(lang, "")) for lang in strings.LANGUAGES)
        except NoMatches:
            return False

    def _const_is_dirty(self):
        if not self.constant_picked:
            return False
        entry = self._entry(self.constant_picked)
        if entry is None:
            return False
        try:
            current = self.query_one("#const-text", TextArea).text if entry.multiline() else self.query_one("#const-value", Input).value
            return current != entry.value
        except NoMatches:
            return False

    def _refresh_string_detail_dirty(self):
        if self.string_picked is None:
            return
        suffix = "  [yellow](unsaved)[/yellow]" if self._string_is_dirty() else ""
        try:
            self.query_one("#string-detail", Static).update(self._string_base_detail + suffix)
        except NoMatches:
            pass

    def _refresh_const_detail_dirty(self):
        if not self.constant_picked:
            return
        suffix = "  [yellow](unsaved)[/yellow]" if self._const_is_dirty() else ""
        try:
            self.query_one("#const-detail", Static).update(self._const_base_detail + suffix)
        except NoMatches:
            pass

    def _guard_data_dirty(self, target_desc, action):
        try:
            form = self.query_one("#data-form", Form)
        except NoMatches:
            action()
            return
        if not self.open_file or not form.is_dirty():
            action()
            return
        name = os.path.basename(self.open_file)
        self.push_screen(ConfirmScreen("Discard unsaved changes on %s and switch to %s?" % (name, target_desc)),
                         lambda yes: action() if yes else None)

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
        self._suppress_string_highlight = True
        try:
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
        finally:
            self.call_after_refresh(self._clear_string_suppress)

    def _clear_string_suppress(self):
        self._suppress_string_highlight = False

    def _show_string(self, key):
        self.string_picked = key
        entry = self.strings_table.get(key, {})
        self._suppress_string_highlight = True
        try:
            for language in strings.LANGUAGES:
                self.query_one("#string-" + language, TextArea).load_text(str(entry.get(language, "")))
        finally:
            self.call_after_refresh(self._clear_string_suppress)
        problems = strings.entry_problems(entry) if entry else ["missing: not in the file yet (ctrl+s adds it)"]
        self._string_base_detail = "[b]%s[/b]%s" % (escape(key), "".join(
            "\n[red]%s[/red]" % escape(problem) for problem in problems))
        self.query_one("#string-detail", Static).update(self._string_base_detail)

    @on(Input.Changed, "#strings-filter")
    def _strings_filter(self, _event):
        self._fill_strings(self.string_picked)

    @on(TextArea.Changed, ".string-text")
    def _string_text_changed(self, _event):
        if not self._suppress_string_highlight:
            self._refresh_string_detail_dirty()

    @on(DataTable.RowHighlighted, "#strings")
    def _string_highlighted(self, event):
        if event.cursor_row < 0 or event.cursor_row >= len(self.strings_rows):
            return
        key = self.strings_rows[event.cursor_row]
        if key == self.string_picked:
            return
        if self._suppress_string_highlight and self._string_is_dirty():
            return
        if self._string_is_dirty():
            prev = self.string_picked
            def answered(yes):
                if yes:
                    self._show_string(key)
                elif prev in self.strings_rows:
                    self._suppress_string_highlight = True
                    try:
                        self.query_one("#strings", DataTable).move_cursor(row=self.strings_rows.index(prev))
                    finally:
                        self.call_after_refresh(self._clear_string_suppress)
            self.push_screen(ConfirmScreen("Discard unsaved changes on %s and switch to %s?" % (prev, key)), answered)
            return
        self._show_string(key)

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
        self._suppress_const_highlight = True
        try:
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
        finally:
            self.call_after_refresh(self._clear_const_suppress)

    def _clear_const_suppress(self):
        self._suppress_const_highlight = False

    @on(Input.Changed, "#const-filter")
    def _constants_filtered(self, _event):
        self._fill_constants_tree()

    @on(Input.Changed, "#const-value")
    @on(TextArea.Changed, "#const-text")
    def _const_edit_changed(self, _event):
        if not self._suppress_const_highlight:
            self._refresh_const_detail_dirty()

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
        if not event.node.data:
            return
        if self._suppress_const_highlight and self._const_is_dirty():
            return
        name = event.node.data
        if name == self.constant_picked:
            return
        if self._const_is_dirty():
            prev = self.constant_picked
            self.push_screen(ConfirmScreen("Discard unsaved changes on %s and switch to %s?" % (prev, name)),
                             lambda yes: self._show_constant(name) if yes else None)
            return
        self._show_constant(name)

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
        self._const_base_detail = "\n".join(lines)
        self.query_one("#const-detail", Static).update(self._const_base_detail)
        value_input = self.query_one("#const-value", Input)
        text_area = self.query_one("#const-text", TextArea)
        value_input.display = not entry.multiline()
        text_area.display = entry.multiline()
        self._suppress_const_highlight = True
        try:
            if entry.multiline():
                text_area.load_text(entry.value)
            else:
                value_input.value = entry.value
        finally:
            self.call_after_refresh(self._clear_const_suppress)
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
        screen = ChangesScreen(self.changes_source)

        def done(line):
            if screen.reverted_paths:
                self.invalidate_for_paths(screen.reverted_paths)
            if line:
                self.notify("Committed: " + line)
                self._show_status()
                self._recheck()
        self.push_screen(screen, done)

    def run_task(self, task, values, wait=True):
        """Runs `task` in the terminal (the menu steps aside), then comes back and refreshes."""
        lacking = tasks.missing(task, values)
        if lacking:
            self.notify("Missing: " + ", ".join(lacking), severity="error")
            return
        if getattr(task, "detached", False) and wait and task.key != "new_model":
            problem = tasks.program_problem(task.build(values))
            if problem:
                self.notify(problem, severity="error")
                return
            self.editor_starter(task.build(values))
            self.notify("Started %s in the background" % task.title)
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
        clear_project_files_cache()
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
        if not self._const_is_dirty():
            self._load_constants()
        if not self._string_is_dirty():
            self._load_strings(self.string_picked)
        self.refresh_models_worker()
        self.refresh_views_worker()
        self.refresh_parts_worker()
        self.refresh_look_worker()
        self.check_all_worker()


def main():
    DevApp().run()
