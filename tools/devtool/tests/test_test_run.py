"""test_run: every test script is compiled before GUT starts, and one that does not parse is named
(a stand-in bridge plays Godot's compiler here; test_bridge_live has the real check_script)."""

import os
import tempfile
import unittest

from devtool import test_run


class StandInCompiler:
    def call(self, command, **args):
        assert command == "check_script"
        return {"ok": "BROKEN" not in args["source"]}


class TestRunTest(unittest.TestCase):
    def test_scripts_that_do_not_parse_are_named(self):
        with tempfile.TemporaryDirectory() as root:
            folder = os.path.join(root, "src", "tests", "core")
            os.makedirs(folder)
            for name, text in [("test_a.gd", "extends GutTest\n"), ("test_b.gd", "extends GutTest\nBROKEN(\n"),
                               ("notes.txt", "BROKEN")]:
                with open(os.path.join(folder, name), "w") as handle:
                    handle.write(text)
            self.assertEqual(test_run.scripts(root=root), ["res://src/tests/core/test_a.gd", "res://src/tests/core/test_b.gd"])
            self.assertEqual(test_run.unparsable(bridge=StandInCompiler(), root=root), ["res://src/tests/core/test_b.gd"])

    def test_gut_runs_under_a_timeout(self):
        command = test_run.gut_command("res://src/tests/core")
        self.assertEqual(command[:2], ["timeout", str(test_run.TIMEOUT)])
        self.assertIn("addons/gut/gut_cmdln.gd", command)
        self.assertIn("-gdir=res://src/tests/core", command)

        cfg_cmd = test_run.gut_command(config="res://.dev/out/gut_pack.json")
        self.assertIn("-gconfig=res://.dev/out/gut_pack.json", cfg_cmd)
        self.assertFalse(any(arg.startswith("-gdir=") for arg in cfg_cmd))

    def test_classify_and_scripts_for_pack(self):
        self.assertEqual(test_run.classify("res://src/tests/core/systems/test_fitting.gd"), "unit")
        self.assertEqual(test_run.classify("res://src/tests/core/ui/test_map_window.gd"), "scenes")
        self.assertEqual(test_run.classify("res://src/tests/scenes/game_world/test_ship_model.gd"), "scenes")
        self.assertEqual(test_run.classify("res://src/tests/database/test_content.gd"), "content")
        self.assertEqual(test_run.classify("res://src/tests/autoload/test_strings.gd"), "content")
        self.assertEqual(test_run.classify("res://src/tests/core/agents/components/test_steady_course.gd"), "sim")
        self.assertEqual(test_run.classify("res://src/tests/core/systems/test_custom_sim.gd"), "sim")

        fast = test_run.scripts_for_pack("fast")
        self.assertIn("res://src/tests/core/systems/test_fitting.gd", fast)
        self.assertIn("res://src/tests/core/ui/test_map_window.gd", fast)
        self.assertNotIn("res://src/tests/core/agents/components/test_steady_course.gd", fast)
        self.assertNotIn("res://src/tests/database/test_content.gd", fast)

    def test_plan_for_changes(self):
        self.assertEqual(
            test_run.plan_for_changes(["database/factions/verdant.tres"]),
            {"gut_packs": ["content"], "gut_files": [], "validate": True, "py_tests": "none"},
        )
        self.assertEqual(
            test_run.plan_for_changes(["src/core/agents/agent.gd"]),
            {"gut_packs": ["unit", "sim"], "gut_files": [], "validate": False, "py_tests": "none"},
        )
        self.assertEqual(
            test_run.plan_for_changes(["src/core/ui/main_hud/main_hud.gd"]),
            {"gut_packs": ["scenes"], "gut_files": [], "validate": False, "py_tests": "none"},
        )
        self.assertEqual(
            test_run.plan_for_changes(["src/core/systems/market.gd"]),
            {"gut_packs": ["unit"], "gut_files": [], "validate": False, "py_tests": "none"},
        )
        self.assertEqual(
            test_run.plan_for_changes(["tools/devtool/app.py"]),
            {"gut_packs": [], "gut_files": [], "validate": False, "py_tests": "full"},
        )
        self.assertEqual(
            test_run.plan_for_changes(["src/tests/core/systems/test_fitting.gd"]),
            {"gut_packs": [], "gut_files": ["res://src/tests/core/systems/test_fitting.gd"], "validate": False, "py_tests": "none"},
        )

    def test_the_projects_test_scripts_are_found(self):
        self.assertGreater(len(test_run.scripts()), 50, "The project's tests are found")


if __name__ == "__main__":
    unittest.main()
