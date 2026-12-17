"""The new-era flow (evolution.NewEra) on a scratch evolution folder, with stand-in commands: the
order of its steps, its backup, and where it stops."""

import json
import os
import tempfile
import unittest

from devtool import evolution


class Runs:
    """Stand-in for the commands: records them; export_presets writes a draft into its --out folder."""

    def __init__(self, presets_dir, fail=None, changed=True):
        self.presets_dir, self.fail, self.changed = presets_dir, fail, changed
        self.commands, self.started = [], []

    def run(self, command):
        self.commands.append(command)
        text = " ".join(command)
        if self.fail and self.fail in text:
            return 1
        if "export_presets.gd" in text:
            out = next(arg for arg in command if arg.startswith("--out=")).split("res://tools/data/drafts/", 1)[1]
            os.makedirs(os.path.join(self.presets_dir, out, "archetypes"), exist_ok=True)
            open(os.path.join(self.presets_dir, out, "archetypes", "preset_x.tres"), "w").close()
        if command[:3] == ["git", "diff", "--cached"]:
            return 1 if self.changed else 0
        return 0

    def start(self, command, log):
        self.started.append((command, log))
        return 4242


class NewEraTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.folder = os.path.join(self.scratch.name, "evolution")
        self.presets = os.path.join(self.scratch.name, "drafts")  # tools/data/drafts/
        os.makedirs(os.path.join(self.folder, "backups"))
        os.makedirs(os.path.join(self.presets, "era50_min10"))
        with open(os.path.join(self.folder, "save_0.sav"), "wb") as handle:
            handle.write(b"evolution" * 100)
        open(os.path.join(self.folder, "backups", "era51_freeze_h20_20261104.sav"), "w").close()
        open(os.path.join(self.folder, "backups", "auto_t228.00h.sav"), "w").close()

    def tearDown(self):
        self.scratch.cleanup()

    def flow(self, runs, **options):
        settings = dict(label="freeze", next_label="fuel", drafts_dir=self.presets, run=runs.run, start_process=runs.start, say=lambda text: None)
        settings.update(options)
        return evolution.NewEra(self.folder, **settings)

    def status(self, **info):
        with open(os.path.join(self.folder, "status.json"), "w") as handle:
            json.dump(info, handle)

    def test_the_era_is_guessed_from_names_then_read_from_era_json(self):
        self.assertEqual(evolution.era(self.folder, self.presets), (51, "freeze", True))
        with open(os.path.join(self.folder, "era.json"), "w") as handle:
            json.dump({"era": 52, "label": "fuel"}, handle)
        self.assertEqual(evolution.era(self.folder, self.presets), (52, "fuel", False))

    def test_a_run_is_running_only_while_its_process_lives(self):
        self.status(state="running", pid=os.getpid())
        self.assertTrue(evolution.status(self.folder)["running"])
        self.status(state="done", pid=os.getpid())
        self.assertFalse(evolution.status(self.folder)["running"], "Left behind by a finished run")
        self.status(state="running", pid=2 ** 22 + 12345)
        self.assertFalse(evolution.status(self.folder)["running"], "Its process died (a blackout)")

    def test_the_whole_flow_in_order(self):
        self.status(state="done", pid=1, game_time=72000.0)
        runs = Runs(self.presets)
        self.assertEqual(self.flow(runs).go(), 0)
        backup = os.path.join(self.folder, "backups", evolution.backup_name(51, "freeze", 72000.0))
        self.assertTrue(os.path.exists(backup), "era51_freeze_t20.0h_<today>.sav")
        with open(backup, "rb") as handle:
            self.assertEqual(handle.read(), b"evolution" * 100)
        texts = [" ".join(command) for command in runs.commands]
        exports = [text for text in texts if "export_presets.gd" in text]
        self.assertEqual(len(exports), 2)
        self.assertIn("--save=" + backup, exports[0], "Drafts come from the checked copy, not the live save")
        self.assertIn("--out=res://tools/data/drafts/era51_min10/", exports[0])
        self.assertIn("--min-lives=5", exports[1])
        self.assertLess(texts.index(exports[1]), [i for i, t in enumerate(texts) if "classify_presets" in t][0])
        commit = next(command for command in runs.commands if command[:2] == ["git", "commit"])
        self.assertEqual(commit[-3:], ["--", "tools/data/drafts", "tools/data/CATALOG.md"], "Commits only the drafts and the catalog")
        self.assertIn("Era 51 preset drafts (freeze)", " ".join(commit))
        era = json.load(open(os.path.join(self.folder, "era.json")))
        self.assertEqual((era["era"], era["label"], era["game_time"]), (52, "fuel", 72000.0))
        command, log = runs.started[0]
        self.assertIn("--new-era", command)
        self.assertEqual(os.path.basename(log), "era52_fuel.log")

    def test_it_refuses_while_evolution_runs(self):
        self.status(state="running", pid=os.getpid())
        runs = Runs(self.presets)
        self.assertEqual(self.flow(runs).go(), 1)
        self.assertEqual(runs.commands, [])
        self.assertEqual(len(os.listdir(os.path.join(self.folder, "backups"))), 2, "No backup made")
        self.assertFalse(os.path.exists(os.path.join(self.folder, "era.json")))

    def test_a_failed_export_stops_before_the_new_era(self):
        runs = Runs(self.presets, fail="--min-lives=5")
        self.assertEqual(self.flow(runs).go(), 1)
        self.assertEqual(runs.started, [])
        self.assertFalse(os.path.exists(os.path.join(self.folder, "era.json")), "The era is not moved on")
        self.assertEqual(len(os.listdir(os.path.join(self.folder, "backups"))), 3, "but the backup stays")

    def test_backups_are_never_overwritten(self):
        runs = Runs(self.presets)
        self.flow(runs, start=False).go()
        os.remove(os.path.join(self.folder, "era.json"))
        self.flow(runs, start=False).go()
        names = sorted(os.listdir(os.path.join(self.folder, "backups")))
        self.assertEqual(len([n for n in names if n.startswith("era51_freeze_2")]), 2)
        self.assertTrue(any(n.endswith("_2.sav") for n in names))

    def test_drafts_already_there_are_left_unless_asked(self):
        os.makedirs(os.path.join(self.presets, "era51_min5"))
        os.makedirs(os.path.join(self.presets, "era51_min10"))
        open(os.path.join(self.presets, "era51_min5", "edited.tres"), "w").close()
        runs = Runs(self.presets)
        self.assertEqual(self.flow(runs, start=False).go(), 0)
        self.assertFalse(any("export_presets" in " ".join(c) for c in runs.commands), "Both folders exist: no export")
        self.assertTrue(any("classify_presets" in " ".join(c) for c in runs.commands))
        os.remove(os.path.join(self.folder, "era.json"))
        runs = Runs(self.presets)
        self.flow(runs, start=False, redo_drafts=True).go()
        self.assertEqual(len([c for c in runs.commands if "export_presets" in " ".join(c)]), 2)

    def test_a_fresh_start_and_no_commit(self):
        runs = Runs(self.presets)
        self.assertEqual(self.flow(runs, fresh=True, commit=False).go(), 0)
        self.assertFalse(any(command[0] == "git" for command in runs.commands))
        self.assertIn("--new", runs.started[0][0])
        self.assertNotIn("--new-era", runs.started[0][0])

    def test_an_islands_start_starts_the_era_here_then_the_islands(self):
        runs = Runs(self.presets)
        self.assertEqual(self.flow(runs, start="islands", segments="19").go(), 0)
        starter = [command for command in runs.commands if "tools/evolution_sim.gd" in command]
        self.assertEqual(len(starter), 1, "One short run starts the era (records start over) before the islands")
        self.assertIn("--new-era", starter[0])
        self.assertIn("--hours=0.01", starter[0])
        command, log = runs.started[0]
        self.assertEqual(command, ["python3", "tools/devtool/islands.py", "run", "19"])
        self.assertTrue(os.path.basename(log).startswith("islands_"))

    def test_a_failed_start_run_starts_no_islands(self):
        runs = Runs(self.presets, fail="evolution_sim.gd")
        self.assertEqual(self.flow(runs, start="islands").go(), 1)
        self.assertEqual(runs.started, [])
        self.assertEqual(json.load(open(os.path.join(self.folder, "era.json")))["era"], 52, "The era is recorded; only its start failed")

    def test_bad_names_are_refused_first(self):
        runs = Runs(self.presets)
        self.assertEqual(self.flow(runs, next_label="Fuel Era").go(), 1)
        self.assertEqual(runs.commands, [])

    def test_the_run_starts_detached_with_its_console_in_the_log(self):
        log = os.path.join(self.folder, "era52_fuel.log")
        import time
        evolution.start_detached(["sh", "-c", "echo EVOSIM running"], log)
        text = ""
        for _ in range(50):
            with open(log) as handle:
                text = handle.read()
            if text:
                break
            time.sleep(0.1)
        self.assertIn("EVOSIM running", text)

    def test_going_on_starts_detached_unless_it_runs(self):
        runs = Runs(self.presets)
        said = []
        self.assertEqual(evolution.go_on("2", "8", self.folder, runs.start, said.append), 0)
        command, log = runs.started[0]
        self.assertIn("tools/evolution_sim.gd", command)
        self.assertIn("--hours=2", command)
        self.assertNotIn("--new", command, "Goes on with the save")
        self.assertTrue(os.path.basename(log).startswith("continued_") and os.path.dirname(log) == self.folder)
        self.assertIn("x stops it", said[-1])
        self.status(state="running", pid=os.getpid())
        self.assertEqual(evolution.go_on("2", "8", self.folder, runs.start, said.append), 1)
        self.assertEqual(len(runs.started), 1, "Not a second run")

    def test_a_run_of_its_own_passes_its_options_and_may_run_beside(self):
        runs = Runs(self.presets)
        self.status(state="running", pid=os.getpid())
        options = {"probe": "yes", "save_dir": "user://probe/"}
        self.assertEqual(evolution.go_on("1", "6", self.folder, runs.start, lambda text: None, options=options), 0)
        command = runs.started[0][0]
        self.assertIn("--probe", command)
        self.assertIn("--save-dir=user://probe/", command)

    def test_a_pid_taken_by_another_process_is_not_a_run(self):
        import time
        now = time.time()
        mine = evolution.process_started(os.getpid())
        self.assertIsNotNone(mine)
        self.assertLess(abs(mine - now), 3 * 86400, "This process started recently")
        self.assertTrue(evolution.writer_alive({"pid": os.getpid(), "updated": int(now)}), "It wrote the file")
        self.assertFalse(evolution.writer_alive({"pid": os.getpid(), "updated": int(mine) - 600}),
                         "Updated before this process began: a blackout's old run, its pid reused")
        self.assertTrue(evolution.writer_alive({"pid": os.getpid()}), "No time to compare: the pid alone")
        self.assertTrue(evolution.writer_alive({"pid": os.getpid(), "updated": 0}, started=lambda pid: None))
        self.status(state="running", pid=os.getpid(), updated=int(mine) - 600)
        self.assertFalse(evolution.status(self.folder)["running"])

    def test_user_dir_is_godots(self):
        saved = os.environ.pop("GODOT_USER_DIR", None)
        try:
            self.assertTrue(evolution.user_dir().endswith(os.path.join("godot", "app_userdata", "GDTLancer")))
        finally:
            if saved is not None:
                os.environ["GODOT_USER_DIR"] = saved


    def test_role_economy_aggregates_wp_per_hour_and_payback(self):
        with tempfile.TemporaryDirectory() as folder:
            log = os.path.join(folder, "run_test.jsonl")
            rows = [
                {"niche": "light|prospector", "age": 1800.0, "cost": 10000.0, "earned": 6000, "spent": 1000.0, "died": False},
                {"niche": "light|prospector", "age": 1800.0, "cost": 10000.0, "earned": 6000, "spent": 1000.0, "died": True},
                {"niche": "light|fighter", "age": 3600.0, "cost": 10000.0, "earned": 0, "bounty": 5000.0, "spent": 0.0, "died": False},
            ]
            with open(log, "w") as handle:
                for r in rows:
                    handle.write(json.dumps(r) + "\n")
            summary = evolution.role_economy(log)
            self.assertEqual([r["role"] for r in summary], ["prospector", "fighter"])
            prosp = summary[0]
            self.assertEqual(prosp["lives"], 2)
            self.assertAlmostEqual(prosp["survival_rate"], 0.5)
            self.assertAlmostEqual(prosp["op_net_wp_h"], 10000.0)
            self.assertAlmostEqual(prosp["op_roi_h"], 1.0)
            self.assertAlmostEqual(prosp["payback_h"], 1.0)
            fighter = summary[1]
            self.assertAlmostEqual(fighter["op_net_wp_h"], 5000.0)
            text = "\n".join(evolution.format_role_economy(summary))
            self.assertIn("prospector", text)
            self.assertIn("1.00x", text)


if __name__ == "__main__":
    unittest.main()
