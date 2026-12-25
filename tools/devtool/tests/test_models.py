import os
import tempfile
import unittest
from unittest import mock

from devtool import models, tasks


class ModelsInventoryTests(unittest.TestCase):
    def test_resolve_blender_accepts_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            exe = os.path.join(tmp, "blender")
            with open(exe, "w") as handle:
                handle.write("#!/bin/sh\n")
            self.assertEqual(tasks._resolve_blender(tmp), exe)
            self.assertEqual(tasks._resolve_blender(exe), exe)

    def test_unimported_blend_appears_and_sorts_by_name_and_date(self):
        with tempfile.TemporaryDirectory() as tmp:
            for idx, name in enumerate(("alpha", "beta")):
                folder = os.path.join(tmp, "assets", "models", "ships", name)
                os.makedirs(folder)
                blend = os.path.join(folder, f"{name}.blend")
                with open(blend, "w") as handle:
                    handle.write("blend")
                os.utime(blend, (1000 + idx * 100, 1000 + idx * 100))
            with mock.patch.object(models, "ROOT", tmp):
                report = {"ships": {}, "stations": {}, "rocks": {}}
                all_rows = models.rows(report, sort_by="name")
                names = [r.name for r in all_rows]
                self.assertEqual(names, ["alpha", "beta"])
                self.assertEqual(all_rows[0].status, "not imported")
                self.assertEqual(all_rows[0].source, ".blend")
                self.assertEqual(all_rows[0].import_target(), "assets/models/ships/alpha/alpha.blend")

                by_date = models.rows(report, sort_by="date")
                mtimes = [r.mtime for r in by_date]
                self.assertEqual(mtimes, sorted(mtimes, reverse=True))

    def test_equipment_ordnance_effects_and_prefabs_rows(self):
        report = {
            "ships": {},
            "stations": {},
            "equipment": {
                "part_form:missile": {
                    "name": "missile",
                    "placeholder": True,
                    "script": "res://src/autoload/Constants.gd",
                    "users": ["preset_missile_light"],
                    "problems": [],
                },
                "part_form:harpoon": {
                    "name": "harpoon",
                    "placeholder": True,
                    "script": "res://src/autoload/Constants.gd",
                    "users": ["preset_harpoon"],
                    "problems": [],
                },
            },
            "ordnance": {
                "ordnance:missile": {
                    "name": "missile",
                    "script": "res://src/core/agents/components/missile.gd",
                    "users": ["missile.gd (in-flight body)"],
                    "problems": [],
                },
                "ordnance:lance": {
                    "name": "lance",
                    "script": "res://src/core/agents/components/lance_controller.gd",
                    "users": ["lance_controller.gd (seated & loose lance)"],
                    "problems": [],
                },
            },
            "effects": {
                "res://scenes/prefabs/effects/harpoon_hook.tscn": {
                    "users": ["res://src/core/agents/components/tether.gd"],
                    "problems": [],
                },
            },
            "prefabs": {
                "res://scenes/prefabs/navigation/jump_point.tscn": {
                    "users": ["res://scenes/levels/game_world/main_game_scene.tscn"],
                    "problems": [],
                },
            },
            "rocks": {},
        }
        with mock.patch.object(models, "ROOT", "/nonexistent_root"):
            all_rows = models.rows(report, sort_by="kind")
        kinds = [r.kind for r in all_rows]
        self.assertEqual(kinds, ["equipment", "equipment", "ordnance", "ordnance", "effect", "prefab"])
        keys = [r.row_key for r in all_rows]
        self.assertEqual(len(keys), len(set(keys)), "equipment/missile and ordnance/missile must have distinct keys")
        by_key = {r.row_key: r for r in all_rows}
        self.assertEqual(by_key["equipment:missile"].source, "primitives")
        self.assertEqual(by_key["equipment:missile"].status, "OK")
        self.assertEqual(by_key["ordnance:missile"].source, "code")
        self.assertEqual(by_key["ordnance:missile"].status, "OK")
        self.assertEqual(by_key["ordnance:lance"].status, "OK")
        hook = by_key["res://scenes/prefabs/effects/harpoon_hook.tscn"]
        self.assertEqual(hook.status, "OK")
        self.assertEqual(hook.kind, "effect")
        jp = by_key["res://scenes/prefabs/navigation/jump_point.tscn"]
        self.assertEqual(jp.status, "OK")
        self.assertEqual(jp.kind, "prefab")
