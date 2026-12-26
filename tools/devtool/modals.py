"""Modal screens and dialogs for the GDTLancer DevTool."""

import os
import re

from rich.markup import escape
from textual import on, work
from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.coordinate import Coordinate
from textual.screen import ModalScreen
from textual.suggester import SuggestFromList
from textual.widgets import Button, DataTable, Input, Label, Select, Static

from . import changes, economy, search, tasks


def title_of(scene):
    """A node name for a new instance of `scene`: "planet_elace_d.tscn" -> "Planet Elace D"."""
    return " ".join(word.capitalize() if len(word) > 1 else word.upper() for word in os.path.basename(scene)[:-5].split("_"))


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
                        typed = Input(placeholder="or type a path (from the project folder)", id="typed-" + ask.key,
                                      suggester=SuggestFromList(options, case_sensitive=False) if options else None)
                        self.typed[ask.key] = typed
                        yield typed
            yield Static("", id="ask-preview")
            with Horizontal(id="ask-buttons"):
                yield Button("Run", variant="primary", id="run")
                yield Button("Cancel", id="cancel")

    def on_mount(self):
        self._update_preview()

    @on(Input.Changed)
    @on(Select.Changed)
    def _field_changed(self, _event):
        self._update_preview()

    def _collect_answers(self):
        answers = {}
        for key, widget in self.widgets.items():
            value = widget.value
            answers[key] = "" if value is Select.NULL or value is Select.BLANK or value is None else str(value)
            if key in self.typed and self.typed[key].value.strip():
                answers[key] = self.typed[key].value.strip()
        return answers

    def _update_preview(self):
        try:
            answers = self._collect_answers()
            parts = ["tools/dev.py", self.task_.key]
            for ask in self.task_.asks:
                val = answers.get(ask.key, "")
                if val != "":
                    parts.append("%s=%s" % (ask.key, val))
            self.query_one("#ask-preview", Static).update("[dim]$ %s[/dim]" % escape(" ".join(parts)))
        except Exception:
            pass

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
        self.reverted_paths = []  # Paths put back during this session
        self._seeded_unticked = False

    def compose(self) -> ComposeResult:
        with Vertical():
            yield Label("[b]Changes since the last commit[/b] (space ticks/unticks; [yellow]![/yellow] marks files outside usual folders and starts unticked; nothing is pushed)", id="change-title")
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
        if not self._seeded_unticked:
            self._seeded_unticked = True
            self.unticked |= {path for _, path in self.files if changes.unusual(path)}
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
            if ok and path not in self.reverted_paths:
                self.reverted_paths.append(path)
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
    EconomyScreen #economy-ship-select { width: 24; }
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
        ships = self.economy.get("ships", [])
        with Vertical():
            yield Label("", id="economy-title")
            with Horizontal(id="economy-buttons"):
                for view, title, key in ECONOMY_VIEWS:
                    yield Button("%s (%s)" % (title, key), id="economy-" + view)
                if ships:
                    yield Select([(s["id"], s["id"]) for s in ships],
                                 value=self.ship["id"] if self.ship else ships[0]["id"],
                                 allow_blank=False, id="economy-ship-select")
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
            try:
                sel = self.query_one("#economy-ship-select", Select)
                if sel.value != self.ship["id"]:
                    sel.value = self.ship["id"]
            except Exception:
                pass
            self._show()

    @on(Select.Changed, "#economy-ship-select")
    def _ship_selected(self, event):
        if event.value is Select.NULL or event.value is Select.BLANK:
            return
        picked = economy.ship(self.economy, str(event.value))
        if picked is not None and (self.ship is None or picked["id"] != self.ship["id"]):
            self.ship = picked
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
    BINDINGS = [
        Binding("escape", "cancel", "Close"),
        Binding("slash,ctrl+f", "focus_query", "Search", show=False),
        Binding("alt+1", "scope('all')", "All", show=False),
        Binding("alt+2", "scope('scripts')", "Scripts", show=False),
        Binding("alt+3", "scope('docs')", "Docs", show=False),
        Binding("alt+4", "scope('scenes')", "Scenes", show=False),
        Binding("alt+5", "scope('data')", "Data", show=False),
    ]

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

    def action_focus_query(self):
        self.query_one("#search-query", Input).focus()

    def action_scope(self, key):
        self.scope = key
        for skey, _ in search.SCOPES:
            self.query_one("#search-scope-" + skey, Button).variant = "primary" if skey == key else "default"
        if self.query_one("#search-query", Input).value.strip():
            self._run_search()

    @on(Button.Pressed, "#search-scopes Button")
    def _scope_pressed(self, event):
        self.action_scope(event.button.id.replace("search-scope-", ""))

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
        row = self.results[idx]
        rel = row["path"]
        is_editable = (
            rel.startswith("scenes/levels/sectors/") and rel.endswith(".tscn")
            or rel == "database/strings/strings.json"
            or rel == "src/autoload/Constants.gd"
            or rel.endswith(".tres")
            or rel.endswith(".gdshader")
            or (rel.startswith("scenes/prefabs/") and rel.endswith(".tscn"))
        )
        if not is_editable:
            self._show_preview(idx)
            self.query_one("#search-status", Static).update(
                "[cyan]Read-only preview:[/cyan] %s:%d [dim](no native DevTool form; Esc closes)[/dim]" % (escape(rel), row["line"]))
            return
        self.dismiss(row)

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


