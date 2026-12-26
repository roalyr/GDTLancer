"""Form widgets and structured resource/roster editors for the GDTLancer DevTool."""

import copy
import fnmatch
import json
import os

from rich.markup import escape
from textual import on
from textual.app import ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.screen import ModalScreen
from textual.suggester import SuggestFromList
from textual.widgets import Button, DataTable, Input, Label, Select, Static, Switch, TextArea

from . import data, tasks
from .bridge import file_path

RESOURCE_FILES = {  # Resource type -> the files a field of it can point at
    "PackedScene": ("*.tscn",), "AudioStream": ("*.wav", "*.ogg", "*.mp3"), "Material": ("*.tres",),
    "ShaderMaterial": ("*.tres",), "Texture": ("*.png",), "Resource": ("*.tres",), "Shader": ("*.gdshader",),
    "Font": ("font_*.tres",), "StyleBox": ("style_*.tres",), "DynamicFontData": ("*.ttf", "*.otf"),
}
SKIPPED_DIRS = (".git", ".import", ".dev", "addons")
ROSTER_JOBS = [("", "(any / default)"), ("mine", "mine"), ("scavenge", "scavenge"), ("hunt", "hunt"), ("patrol", "patrol"), ("trade", "trade")]

_project_files_cache = {}


def clear_project_files_cache():
    """Clears the memoized project_files() cache."""
    _project_files_cache.clear()


def project_files(patterns):
    """res:// paths of project files matching any of `patterns` (e.g. "*.tres"). Cached."""
    key = tuple(patterns)
    cached = _project_files_cache.get(key)
    if cached is not None:
        return cached
    out = []
    for folder, dirs, names in os.walk(tasks.ROOT):
        dirs[:] = [d for d in dirs if d not in SKIPPED_DIRS]
        for name in names:
            if any(fnmatch.fnmatch(name, pattern) for pattern in patterns):
                out.append("res://" + os.path.relpath(os.path.join(folder, name), tasks.ROOT))
    out.sort()
    _project_files_cache[key] = out
    return out


def same(a, b):
    return json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)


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
        arch_info_map = self.meta.get("archetype_info") or {}
        arch_val = str(self.entry.get("archetype") or (archetypes[0][0] if archetypes else ""))
        arch_opts = list(archetypes)
        if arch_val and arch_val not in [k for k, _ in arch_opts]:
            arch_opts.insert(0, (arch_val, arch_val))
        job_val = str(self.entry.get("job") or "")
        info = arch_info_map.get(arch_val, {})
        base_parts = info.get("parts") or []
        base_behavior = info.get("behavior") or {}
        if base_parts:
            rem_opts = list(base_parts)
            for p in self.entry.get("remove_parts") or []:
                if p not in [k for k, _ in rem_opts]:
                    rem_opts.append((p, "%s [yellow](not on base)[/yellow]" % p))
        else:
            rem_opts = parts
        add_sp = Special(multi=parts, allow_duplicates=True)
        rem_sp = Special(multi=rem_opts, allow_duplicates=True)
        def _gene_about(k, _v):
            rng = "%s .. %s" % tuple(ranges[k][:2]) if k in ranges else ""
            if k in base_behavior and isinstance(base_behavior[k], (int, float)):
                return ("base %.2f  (%s)" % (float(base_behavior[k]), rng)) if rng else ("base %.2f" % float(base_behavior[k]))
            return rng
        beh_sp = Special(pairs=[(g, g) for g in sorted(ranges)], default=0.5, about=_gene_about)
        with Vertical():
            yield Static("[b]Roster Entry[/b]  [dim](empty variant/job/parts/behavior are omitted; then Ctrl+S on the faction form writes to disk)[/dim]")
            yield Static("", id="re-summary")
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
                yield Label("Remove parts (base hull parts; duplicates allowed)")
                yield ListEditor(rem_sp, list(self.entry.get("remove_parts") or []))
                yield Label("Behavior gene overrides")
                yield PairsEditor(beh_sp, dict(self.entry.get("behavior") or {}))
            with Horizontal(id="re-buttons"):
                yield Button("Apply to Form", variant="primary", id="re-ok")
                yield Button("Cancel", id="re-cancel")

    def on_mount(self):
        self._refresh_summary()

    @on(Select.Changed, "#re-archetype")
    def _arch_changed(self, _event):
        self._refresh_summary()

    def _refresh_summary(self):
        try:
            arch_val = self.query_one("#re-archetype", Select).value
            info = (self.meta.get("archetype_info") or {}).get(arch_val, {})
            summary = self.query_one("#re-summary", Static)
        except Exception:
            return
        if not info:
            summary.update("")
            return
        slots = info.get("slots") or [0, 0, 0, 0]
        tools_max = sum(slots[:3])
        mods_max = slots[3] if len(slots) > 3 else 0
        wsize = "large" if slots[2] > 0 else ("medium" if slots[1] > 0 else "small")
        summary.update("[dim]Base %s: %d tool slot(s), %d module slot(s) (%s max) · %d base part(s)[/dim]" % (
            arch_val, tools_max, mods_max, wsize, len(info.get("parts") or [])))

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
        elif special is not None and special.choices and kind in ("String", "int"):
            choices = list(special.choices)
            if value not in [c for c, _ in choices]:
                choices.insert(0, (value, "%s [red](unknown)[/red]" % value if value != "" else "(none)"))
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


