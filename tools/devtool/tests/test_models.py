import os
import tempfile
import unittest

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
        report = {"ships": {}, "stations": {}, "rocks": {}}
        all_rows = models.rows(report, sort_by="name")
        names = [r.name for r in all_rows]
        self.assertIn("basalt", names)
        basalt = next(r for r in all_rows if r.name == "basalt")
        self.assertEqual(basalt.status, "not imported")
        self.assertEqual(basalt.source, ".blend")
        self.assertEqual(basalt.import_target(), "assets/models/ships/basalt/basalt.blend")
        self.assertEqual(names, sorted(names, key=str.lower))

        by_date = models.rows(report, sort_by="date")
        mtimes = [r.mtime for r in by_date]
        self.assertEqual(mtimes, sorted(mtimes, reverse=True))
