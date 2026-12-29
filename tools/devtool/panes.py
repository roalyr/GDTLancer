"""Tab panes and reusable table/chip widgets for the GDTLancer DevTool."""

from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.message import Message
from textual.widgets import Button, DataTable, Input, Label, Static, TextArea, Tree

from . import strings, worldmap
from .forms import Form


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
        Binding("shift+o", "app.open_output", "Newest output", show=False),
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
        Binding("a", "app.fix('apply_laws')", "Compile parts"),
        Binding("f", "app.fix('refit_archetypes')", "Compile archetypes"),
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
        Binding("o", "app.open_output", "Newest output"),
        Binding("ctrl+r", "app.refresh_views", "Refresh"),
    ]
    DEFAULT_CSS = """
    ArchetypesPane #archetypes { height: auto; max-height: 60%; }
    ArchetypesPane #archetype-detail { height: auto; padding: 0 1; }
    ArchetypesPane .caption { height: auto; padding: 0 1; }
    ArchetypesPane #duel-banner { height: auto; padding: 0 1; color: $warning; }
    """

    def compose(self) -> ComposeResult:
        yield Static("", id="duel-banner")
        table = OpenTable(id="archetypes", cursor_type="row", zebra_stripes=True)
        table.add_columns("Archetype", "Design", "Role", "Temper", "Len m", "Mass t", "Hull", "Speed", "Acc", "DPS",
                          "Cargo", "Slots", "WP", "Lives", "Fit", "Flown by")
        yield table
        yield Static("[dim]Enter opens ShipDesign in Data · Speed m/s (with afterburner) · Acc m/s² · DPS: guns · Slots: small/medium/large"
                     " + modules · WP: hull price · Fit: fitness when exported[/dim]", classes="caption")
        yield Static("Starting Godot...", id="archetype-detail")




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
        Binding("ctrl+f", "app.find_parts", "Find"),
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
        yield Input(placeholder="Find: a part, commodity, sector or faction", id="parts-filter")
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
        Binding("r", "app.rename_world_node", "Rename"),
        Binding("[", "app.move_world_node(-1)", "Move up"), Binding("]", "app.move_world_node(1)", "Move down"),
        Binding("alt+up", "app.move_world_node(-1)", "Move up", show=False),
        Binding("alt+down", "app.move_world_node(1)", "Move down", show=False),
        Binding("e", "app.edit_world_scene", "Scene in Godot"), Binding("l", "app.open_world_location", "Location in Data"),
        Binding("c", "app.world_economy", "Economy"), Binding("G", "app.world_galaxy", "Galaxy"),
        Binding("plus,equal", "app.map_zoom_key('map-in')", "Zoom in", show=False),
        Binding("minus", "app.map_zoom_key('map-out')", "Zoom out", show=False),
        Binding("0", "app.map_zoom_key('map-fit')", "Whole sector", show=False),
        Binding("v", "app.map_side_toggle", "Side / top", show=False),
        Binding("m", "app.map_visibility_toggle", "Map"),
        Binding("shift+left", "app.map_pan(-1, 0)", "Pan left", show=False),
        Binding("shift+right", "app.map_pan(1, 0)", "Pan right", show=False),
        Binding("shift+up", "app.map_pan(0, -1)", "Pan up", show=False),
        Binding("shift+down", "app.map_pan(0, 1)", "Pan down", show=False),
    ]
    DEFAULT_CSS = """
    WorldPane #world-left { width: 42; }
    WorldPane #sector-buttons { height: auto; layout: grid; grid-size: 3; grid-gutter: 0 1; }
    WorldPane #sector-buttons Button { width: 1fr; min-width: 0; margin-right: 0; padding: 0 1; }
    WorldPane #world-side { width: 1fr; }
    WorldPane #world-map { height: auto; }
    WorldPane #map-buttons { height: auto; }
    WorldPane #map-buttons Button { min-width: 0; margin-right: 1; padding: 0 1; }
    WorldPane #map-filters { height: auto; layout: grid; grid-size: 6 2; grid-gutter: 0 1; }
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
                    ("View: Top (X/Z)", "map-side", "Current projection: Top (X/Z) or Side (X/Y). Click or press v to switch."),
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


