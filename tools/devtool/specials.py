"""Starter presets and special field editor builders for the GDTLancer DevTool."""

import os

from . import characters, constants, data, tasks
from .forms import ROSTER_JOBS, Special
from .modals import FACTION_PRESETS, FACTION_PRESETS_BY_KEY, humanize_node_name, snake_id

FAMILIES = ["fighter", "raider", "prospector", "scavenger", "trader"]
WEIGHTS = ["light", "medium", "heavy", "superheavy", "subcapital"]
CANONICAL_ORDER = [
    "hornet", "boar", "tiger", "condor", "orca",
    "basalt", "quartz", "cobalt", "crag", "dune",
    "pulse", "courier", "transit", "frontier", "epoch",
    "xeno_drone", "xeno_stalker", "xeno_ravager", "xeno_harvester",
]
PILOT_LEVELS = ["ROOKIE", "REGULAR", "VETERAN", "ACE"]  # As Constants PILOT_LEVELS
PILOT_MAX_WEIGHTS = ("light", "medium", "heavy", "superheavy")


def archetype_order(name):
    if name in CANONICAL_ORDER:
        return (0, CANONICAL_ORDER.index(name), name)
    family, _, weight = name.rpartition("_")
    return (1, FAMILIES.index(family) if family in FAMILIES else len(FAMILIES),
            WEIGHTS.index(weight) if weight in WEIGHTS else len(WEIGHTS), family)


def shares_line(pairs, what, empty):
    """A share table's line under its rows: each key's share in %, or what an empty one means."""
    total = sum(v for v in pairs.values() if v > 0)
    if total <= 0:
        return empty
    return "Of its %s: %s." % (what, ", ".join("%s %d%%" % (key, round(100.0 * v / total)) for key, v in pairs.items() if v > 0))


def constant_number(name, fallback):
    """A number constant's value from Constants.gd, or `fallback`."""
    try:
        with open(os.path.join(tasks.ROOT, constants.PATH)) as handle:
            entry = next((e for e in constants.parse(handle.read()) if e.name == name), None)
        return float(entry.value) if entry else fallback
    except (OSError, ValueError):
        return fallback


def standing_words(value):
    """What a standing means in play (Standing: at Constants STANDING_HOSTILE or below, hostile)."""
    if value <= constant_number("STANDING_HOSTILE", -0.6):
        return "hostile: its ships attack, its stations refuse docking"
    return "trusted" if value >= 0.5 else ("liked" if value > 0.1 else ("disliked" if value < -0.1 else "neutral"))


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




def build_specials(app, script, values=None):
    """{field: Special} for the file or node with `script`: buy lists, the starting kit, and
    fields picked from a list (ships, havens, factions, the body a marker rides with)."""
    out = _build_specials(app, script, values)
    if os.path.basename(script or "").endswith("_marker.gd") and app.world:
        out["attached_to"] = Special(choices=[("", "(none: its place is its own)")] + [
            (thing["node"], "%s (%s)" % (thing["name"], thing["kind"])) for thing in app.world.get("things", [])])
    return out

def _build_specials(app, script, values=None):
    name = os.path.basename(script or "")
    parts = app.parts_view
    commodities = {row["id"]: row for row in parts.get("commodities", [])}
    stock = {row["id"]: row for kind in ("weapons", "modules") for row in parts.get(kind, [])}  # The catalogue: the only parts
    havens = sorted({haven["id"]: haven["name"] for faction in app.faction_view.get("factions", []) for haven in faction["havens"]}.items())
    havens += sorted((haven["id"], haven["name"]) for haven in app.faction_view.get("neutral_havens", []))
    factions = [(f["id"], f.get("display_name", f["id"])) for f in app.faction_view.get("factions", [])]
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
                                      for row in getattr(app, "model_rows", []) if row.kind == "station"]),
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
                 for design in app.archetype_view.get("archetypes", []) if "ship" in design]
        return {
            "starting_storage": Special(pairs=[(key, "%s (%s, %d WP)" % (row["name"], row.get("type") or row.get("kind") or "module", row["value"]))
                                               for key, row in sorted(stock.items())], integer=True, default=1, about=part, total=kit),
            "player_ship_template": Special(choices=ships),
            "player_starting_location": Special(choices=havens),
            "starting_standing": Special(pairs=[(f["id"], f.get("display_name") or f["id"]) for f in app.faction_view.get("factions", [])
                                                if not f.get("no_standing")],
                                         default=0.0, about=lambda key, value: standing_words(value),
                                         total=lambda pairs: "The others start at their faction's own standing." if pairs else
                                         "Every faction at its own starting standing."),
        }
    if name == "faction_template.gd":
        current_id = os.path.basename(app.open_file)[:-len(".tres")] if app.open_file else ""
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
            for row in getattr(app, "model_rows", []) if row.kind == "ship"
        ]
        arch_choices = [(aname, "%s (%s)" % (aname, app.characters[aname][0]) if aname in app.characters else aname)
                        for aname in sorted(app.faction_view.get("archetypes", []), key=archetype_order)]
        part_choices = [(key, "%s (%s)" % (row["name"], row.get("type") or row.get("kind") or "module"))
                        for key, row in sorted(stock.items())]
        arch_info = {}
        for design in app.archetype_view.get("archetypes", []):
            dname = design.get("name")
            if not dname:
                continue
            counts = {}
            for p in design.get("parts") or []:
                pid = p.get("id")
                if pid:
                    counts[pid] = counts.get(pid, 0) + 1
            p_opts = [(pid, "%s%s" % (stock[pid]["name"] if pid in stock else pid, " ×%d" % cnt if cnt > 1 else ""))
                      for pid, cnt in counts.items()]
            arch_info[dname] = {
                "slots": design.get("slots") or [0, 0, 0, 0],
                "parts": p_opts,
                "behavior": design.get("behavior") or {},
            }
        return {"enemies": Special(multi=other_factions),
                "rivals": Special(multi=other_factions),
                "subcapital_families": Special(multi=[("combat", "combat (orca)"), ("industrial", "industrial (dune)"), ("logistics", "logistics (epoch)")]),
                "salvage_as": Special(choices=[("", "(none)")] + [(key, "%s (%d WP)" % (row["name"], row["value"])) for key, row in sorted(commodities.items())]),
                "hull_material": Special(choices=mat_choices),
                "station_material": Special(choices=mat_choices),
                "ship_scene": Special(choices=ship_choices),
                "roster": Special(roster={"archetypes": arch_choices, "parts": part_choices,
                                          "ranges": app.archetype_view.get("ranges", {}),
                                          "archetype_info": arch_info}),
                "traffic": Special(pairs=traffic_keys, integer=True, default=1,
                                   any_key=("", "any family"),
                                   total=lambda pairs: "%d travellers; a family it flies no archetype of flies any." % sum(pairs.values())),
                "pilot_shares": Special(pairs=[(level.lower(), "%s (hulls up to %s)" % (level, PILOT_MAX_WEIGHTS[min(i, len(PILOT_MAX_WEIGHTS) - 1)]))
                                               for i, level in enumerate(PILOT_LEVELS)], default=0.25,
                                        total=lambda pairs: shares_line(pairs, "pilots", "Empty: the default shares (Constants PILOT_LEVEL_SHARES).")),
                "archetype_shares": Special(pairs=[(name, "%s (%s)" % (name, app.characters[name][0]) if name in app.characters else name)
                                                   for name in sorted(app.faction_view.get("archetypes", []), key=archetype_order)],
                                            default=0.25, total=lambda pairs: shares_line(pairs, "ships", "Empty: its havens fly nothing.")
                                            + " A pilot flies only those its level allows (rookies light hulls).")}
    if name == "ship_design.gd":
        ranges = app.archetype_view.get("ranges", {})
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
                                               for row in getattr(app, "model_rows", []) if row.kind == "ship"]),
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
    if name == "part_design.gd":
        kind_val = str((values or {}).get("kind") or "")
        part_kinds = [
            ("laser", "laser (weapon)"), ("cannon", "cannon (weapon)"), ("missile", "missile (weapon)"),
            ("harpoon", "harpoon (special tool)"), ("scanner", "scanner (special tool)"),
            ("plating", "plating (module)"), ("thruster", "thruster (module)"), ("power_cell", "power_cell (module)"),
            ("sensor", "sensor (module)"), ("thermal_shroud", "thermal_shroud (module)"), ("decoy", "decoy (module)"),
            ("afterburner", "afterburner (module)"), ("cargo_pod", "cargo_pod (module)"), ("rcs", "rcs (module)"),
            ("fire_control", "fire_control (module)"), ("repairer", "repairer (module)"), ("winch", "winch (module)"),
            ("lance_accel", "lance_accel (module)"), ("pd_turret", "pd_turret (module)"), ("lance", "lance (module)"),
        ]
        if kind_val == "laser":
            gene_keys = [("mass", "mass (kg)"), ("energy", "energy (per shot)")]
        elif kind_val in ("cannon", "missile"):
            gene_keys = [("mass", "mass (kg)"), ("round_mass", "round_mass (kg)"), ("count", "count (rounds)")]
        elif kind_val == "lance":
            gene_keys = [("nail_mass", "nail_mass (kg)"), ("count", "count (lances)")]
        elif kind_val in ("harpoon", "scanner"):
            gene_keys = []
        else:
            gene_keys = [("mass", "mass (kg)")]
        out = {
            "kind": Special(choices=part_kinds),
            "variant_type": Special(choices=[(0, "0 (special / unweighed)"), (1, "1 (light / small)"), (2, "2 (medium)"), (3, "3 (heavy / large)")]),
        }
        if gene_keys:
            out["law_genes"] = Special(
                pairs=gene_keys, default=100.0,
                total=lambda pairs: "After Ctrl+S, press a (apply_laws) to compile into database/compiled/parts/.")
        return out
    if name == "beacon_marker.gd":
        return {"owner_faction": Special(choices=[("", "(none)")] + factions)}
    if name == "location_template.gd":
        current_id = os.path.basename(app.open_file)[:-len(".tres")] if app.open_file else ""
        loc_ids = [os.path.basename(p)[:-len(".tres")] for p in data.KINDS_BY_KEY["locations"].files()]
        return {"connections": Special(multi=[(lid, lid) for lid in loc_ids if lid != current_id])}
    return {}

