"""
The model inventory: every ship and station model scene, and every rock model, with its files on disk (source .blend or
.glb, levels of detail, hit surface) and, from the bridge, who uses it and its model check. The
Models tab shows these rows.
"""

import glob
import os
import re

from .bridge import file_path
from .tasks import ROOT

GLB_IN_SCENE = re.compile(r'\[ext_resource path="(res://[^"]+\.glb)"')


NOZZLE_DIRECTIONS = ("rear", "front", "top", "bottom", "left", "right")  # ShipModel.NOZZLE_DIRECTIONS, in this order
KIND_ORDER = {"ship": 0, "station": 1, "equipment": 2, "ordnance": 3, "effect": 4, "prefab": 5, "rock": 6}
SORT_MODES = ("kind", "name", "date")


class ModelRow:
    def __init__(self, scene, kind, users, problems, carries=None, blend=None, glb=None, name=None, placeholder=None, script=None):
        self.scene, self.kind, self.users, self.problems = scene, kind, users, problems
        self.carries = carries or {}  # A ship's {"nozzles": {direction: n}, "tools": n, "modules": n, "lances": n} (ModelCheck.ship_summary)
        self.script = script
        if scene:
            self.name = name or os.path.splitext(os.path.basename(scene))[0]
            self.placeholder = bool(placeholder) if placeholder is not None else ("/placeholders/" in scene)
            self.glb = glb or (scene if scene.endswith(".glb") else _glb_of(scene))  # A rock is its .glb
            base = os.path.splitext(file_path(self.glb))[0] if self.glb else None
            self.blend = blend or (base + ".blend" if base and os.path.exists(base + ".blend") else None)
            folder = os.path.dirname(file_path(self.glb)) if self.glb else None
            glb_name = os.path.splitext(os.path.basename(self.glb))[0] if self.glb else self.name
            self.lods = len(glob.glob(os.path.join(folder, "lod", glb_name + "_LOD*.glb"))) if folder else 0
            self.hit = bool(folder) and os.path.exists(os.path.join(folder, "hit", glb_name + "_hit.res"))
        else:
            self.name = name or os.path.splitext(os.path.basename(blend or glb or ""))[0]
            self.placeholder = bool(placeholder) if placeholder is not None else False
            self.glb = glb
            self.blend = blend
            self.lods = 0
            self.hit = False

    @property
    def row_key(self):
        return self.scene or self.blend or self.glb or ("%s:%s" % (self.kind, self.name))

    @property
    def mtime(self):
        times = []
        for path in (self.blend, file_path(self.glb) if self.glb else None, file_path(self.scene) if self.scene else None,
                     file_path(self.script) if self.script else None):
            if path and os.path.exists(path):
                times.append(os.path.getmtime(path))
        return max(times) if times else 0.0

    @property
    def source(self):
        if self.placeholder:
            return "primitives"
        if self.blend:
            return ".blend"
        return ".glb" if self.glb else "code"

    @property
    def stale(self):
        """The .blend changed since the last import (re-run the import)."""
        return bool(self.blend and self.glb) and os.path.getmtime(self.blend) > os.path.getmtime(file_path(self.glb))

    @property
    def status(self):
        if not self.scene:
            if self.problems:
                return "%d problem%s" % (len(self.problems), "" if len(self.problems) == 1 else "s")
            return "OK" if (self.placeholder or self.script) else "not imported"
        if self.problems:
            return "%d problem%s" % (len(self.problems), "" if len(self.problems) == 1 else "s")
        return "re-import" if self.stale else "OK"

    def carries_line(self):
        """A ship's nozzles by direction and its hardpoints, for the detail; "" for others."""
        if not self.carries:
            return ""
        nozzles = self.carries.get("nozzles", {})
        ways = ", ".join("%s %d" % (way, nozzles[way]) for way in NOZZLE_DIRECTIONS if nozzles.get(way))
        return "Nozzles: %s  ·  Hardpoints: %d tool, %d module, %d lance" % (ways or "none", self.carries.get("tools", 0), self.carries.get("modules", 0), self.carries.get("lances", 0))

    def import_target(self):
        """What to give tools/import_model.sh: the .blend if there is one, else the .glb."""
        source = self.blend or (file_path(self.glb) if self.glb else None)
        return os.path.relpath(source, ROOT) if source else None


def _glb_of(scene):
    try:
        with open(file_path(scene)) as handle:
            found = GLB_IN_SCENE.search(handle.read())
    except OSError:
        return None
    return found.group(1) if found else None


def sort_rows(model_rows, sort_by="kind"):
    if sort_by == "name":
        return sorted(model_rows, key=lambda r: (r.name.lower(), KIND_ORDER.get(r.kind, 9)))
    if sort_by == "date":
        return sorted(model_rows, key=lambda r: (-r.mtime, r.name.lower()))
    return sorted(model_rows, key=lambda r: (KIND_ORDER.get(r.kind, 9), r.name.lower()))


def _unimported_rows(known_sources):
    grouped = {}
    for kind, folder_name in (("ship", "ships"), ("station", "stations"), ("equipment", "equipment")):
        base_dir = os.path.join(ROOT, "assets", "models", folder_name)
        for ext in (".blend", ".glb"):
            for path in glob.glob(os.path.join(base_dir, "*", "*" + ext)):
                abs_path = os.path.abspath(path)
                if abs_path in known_sources:
                    continue
                folder = os.path.dirname(abs_path)
                stem = os.path.splitext(os.path.basename(abs_path))[0]
                key = (kind, folder, stem)
                entry = grouped.setdefault(key, {"blend": None, "glb": None, "name": stem})
                if ext == ".blend":
                    entry["blend"] = abs_path
                else:
                    entry["glb"] = "res://" + os.path.relpath(abs_path, ROOT).replace(os.sep, "/")
    out = []
    for (kind, _folder, _stem), entry in grouped.items():
        blend_abs = os.path.abspath(entry["blend"]) if entry["blend"] else None
        glb_abs = os.path.abspath(file_path(entry["glb"])) if entry["glb"] else None
        if (blend_abs and blend_abs in known_sources) or (glb_abs and glb_abs in known_sources):
            continue
        out.append(ModelRow("", kind, [], [], blend=entry["blend"], glb=entry["glb"], name=entry["name"]))
    return out


def rows(report, sort_by="kind"):
    """ModelRows from the bridge's `models` report plus unimported .blend/.glb sources."""
    out = []
    known_sources = set()
    for kind, key in (("ship", "ships"), ("station", "stations"), ("equipment", "equipment"), ("ordnance", "ordnance"),
                      ("effect", "effects"), ("prefab", "prefabs"), ("rock", "rocks")):
        for scene in sorted(report.get(key, {}), key=lambda path: os.path.basename(path)):
            entry = report[key][scene]
            if scene.startswith("part_form:") or scene.startswith("ordnance:"):
                row = ModelRow("", kind, entry.get("users", []), entry.get("problems", []), entry.get("carries"),
                               name=entry.get("name") or scene.split(":", 1)[1],
                               placeholder=entry.get("placeholder", False), script=entry.get("script"))
            else:
                row = ModelRow(scene, kind, entry.get("users", []), entry.get("problems", []), entry.get("carries"))
            out.append(row)
            if row.blend:
                known_sources.add(os.path.abspath(row.blend))
            if row.glb:
                known_sources.add(os.path.abspath(file_path(row.glb)))
    out.extend(_unimported_rows(known_sources))
    return sort_rows(out, sort_by)
