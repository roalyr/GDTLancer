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
