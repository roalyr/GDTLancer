"""
Evolution's data (user://evolution/) as the tool sees it, and the new-era flow: what has to happen
before the rules change under evolution, in order, each step checked before the next.

    tools/dev.py new_era label=freeze next=fuel hours=20      (or the Tools tab's n key)

1. Evolution must be stopped (its status.json says "running" and its process lives: stop it first).
2. The save is copied to backups/era<N>_<label>_t<hours>h_<date>.sav and the copy compared byte
   for byte: everything after this works from that copy.
3. Preset drafts are exported from the copy, one folder per minimum of lives:
   tools/data/drafts/era<N>_min<k>/. A folder already there is left as it is (drafts get
   edited after export), unless redo_drafts=yes.
4. tools/classify_presets.gd rewrites tools/data/CATALOG.md for them.
5. The drafts and the catalog are committed (tools/data/drafts/ and CATALOG.md only, nothing else).
6. era.json records the new era (number, label, when it started, at what simulated time).
7. Evolution starts the new era (--new-era: genomes stay, their records start over; or --new: from
   scratch), detached, its console going to era<N+1>_<label>.log. The Tools tab shows it running.
   start=islands instead: a run of a minute (--hours=0.01) starts the era on the save the same way,
   then islands.py runs `segments` segments from it, detached (docs/ISLANDS.md); start=no stops at 6.

Going on with the saved evolution (the evolution task, go_on):

    python3 tools/devtool/evolution.py go_on hours=1 speed=6

starts it detached the same way (unless it runs already), its console going to
continued_<date>.log: the menu comes back at once, the Tools tab shows it and x stops it cleanly
(the stop file: evolution saves, then quits), where a run in the terminal could only be killed,
losing what it had not saved.

The era number: era.json's, else the highest era<N> among the backups and drafts (a guess the flow
asks to confirm). Nothing is ever deleted: a backup name that exists gets a number.
"""

import glob
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import time

if __package__ in (None, ""):  # Run as a file: tools/devtool/evolution.py
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    __package__ = "devtool"

from .tasks import GODOT, ROOT, environment, user_dir as tasks_user_dir  # noqa: E402

DRAFTS_DIR = os.path.join(ROOT, "tools", "data", "drafts")  # era<N>_min<k>/ folders
CATALOG = "tools/data/CATALOG.md"
ERA_FILE = "era.json"
ERA_NAME = re.compile(r"^(?:drafts_)?era(\d+)_")
MIN_LIVES = (10, 5)
LABEL = re.compile(r"^[a-z0-9_]+$")


def user_dir():
    """Godot's user:// for this project (tasks.user_dir: the one answer the whole tool uses)."""
    return tasks_user_dir()


def evolution_dir():
    return os.path.join(user_dir(), "evolution")


def read_json(path):
    try:
        with open(path) as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


def alive(pid):
    try:
        os.kill(int(pid), 0)
    except (OSError, ValueError, TypeError):
        return False
    return True


def process_started(pid, proc="/proc"):
    """Unix time the process `pid` started (Linux /proc), or None when unknown."""
    try:
        with open(os.path.join(proc, str(int(pid)), "stat")) as handle:
            fields = handle.read().rsplit(")", 1)[1].split()  # The name in brackets may hold spaces
        with open(os.path.join(proc, "stat")) as handle:
            boot = next(int(line.split()[1]) for line in handle if line.startswith("btime "))
        return boot + int(fields[19]) / float(os.sysconf("SC_CLK_TCK"))  # Field 22, starttime, in clock ticks after boot
    except (OSError, ValueError, TypeError, IndexError, StopIteration):
        return None


def writer_alive(info, started=process_started):
    """True if status.json's process still lives and is the one that wrote it: after a blackout and a
    reboot its pid can belong to another process, which started after the file's last update."""
    if not alive(info.get("pid")):
        return False
    begun, updated = started(info.get("pid")), info.get("updated")
    if begun is None or not isinstance(updated, (int, float)):
        return True  # Nothing to compare: the pid alone
    return begun <= updated + 2  # Whole seconds in the file, clock ticks here


def status(folder):
    """status.json of the run, with "running": its state says so and the process that wrote it still lives."""
    info = read_json(os.path.join(folder, "status.json"))
    if not isinstance(info, dict):
        return None
    info["running"] = info.get("state") == "running" and writer_alive(info)
    return info


def era(folder, drafts_dir=DRAFTS_DIR):
    """(number, label, guessed): era.json's, else the highest era<N> in the backups' and drafts' names."""
    info = read_json(os.path.join(folder, ERA_FILE))
    if isinstance(info, dict) and "era" in info:
        return int(info["era"]), str(info.get("label", "")), False
    names = [os.path.basename(p) for p in glob.glob(os.path.join(folder, "backups", "*.sav")) + glob.glob(os.path.join(drafts_dir, "era*"))]
    found = [(int(m.group(1)), name) for name in names for m in [ERA_NAME.match(name)] if m]
    if not found:
        return 0, "", True
    number = max(n for n, _ in found)
    labels = [m.group(1) for n, name in found if n == number for m in [re.match(r"^(?:drafts_)?era\d+_([a-z]+)", name)]
              if m and m.group(1) not in ("auto", "min")]
    return number, (labels[0] if labels else ""), True


def backup_name(number, label, game_time, today=None):
    hours = "_t%.1fh" % (game_time / 3600.0) if game_time else ""
    return "era%d_%s%s_%s.sav" % (number, label, hours, today or time.strftime("%Y%m%d"))


def free_path(path):
    """`path`, or path with _2, _3... before its extension if it exists: nothing is overwritten."""
    if not os.path.exists(path):
        return path
    stem, extension = os.path.splitext(path)
    number = 2
    while os.path.exists("%s_%d%s" % (stem, number, extension)):
        number += 1
    return "%s_%d%s" % (stem, number, extension)


def same_bytes(a, b):
    digests = []
    for path in (a, b):
        with open(path, "rb") as handle:
            digests.append(hashlib.sha256(handle.read()).hexdigest())
    return digests[0] == digests[1]


def godot_script(script, *args):
    return [GODOT, "--no-window", "-s", script] + list(args)


class Step(Exception):
    """A step failed: the flow stops there, and says what is already done."""


class NewEra:
    """The flow, step by step. `run(command)` runs a command and returns its exit code; `start(command,
    log)` starts the sim detached and returns its pid (both stand-ins in the tests)."""

    def __init__(self, folder, label, next_label, hours="20", speed="8", min_lives=MIN_LIVES, fresh=False,
                 commit=True, start=True, number=None, redo_drafts=False, run=None, start_process=None, drafts_dir=DRAFTS_DIR, say=print,
                 segments="6", run_logged=None):
        self.folder, self.label, self.next_label = folder, label, next_label
        self.hours, self.speed, self.min_lives, self.fresh = str(hours), str(speed), list(min_lives), fresh
        self.commit, self.start, self.number, self.drafts_dir = commit, start, number, drafts_dir
        self.redo_drafts = redo_drafts
        self.run = run or (lambda command: subprocess.call(command, cwd=ROOT, env=environment()))
        self.start_process = start_process or start_detached
        self.segments = str(segments)  # start="islands": how many segments
        self.run_logged = run_logged or ((lambda command, log: self.run(command)) if run else call_logged)
        self.say = say
        self.done = []

    def step(self, text):
        self.say("\n== %s" % text)

    def finish(self, text):
        self.done.append(text)
        self.say("   " + text)

    def go(self):
        try:
            return self._go()
        except Step as problem:
            self.say("\nStopped: %s" % problem)
            if self.done:
                self.say("Already done:\n" + "\n".join("  - " + text for text in self.done))
            return 1

    def _go(self):
        for name, label in (("label", self.label), ("next", self.next_label)):
            if not LABEL.match(label or ""):
                raise Step("%s %r: lower case letters, digits and _ only" % (name, label))
        save = os.path.join(self.folder, "save_0.sav")
        self.step("1. Is evolution stopped?")
        info = status(self.folder) or {}
        if info.get("running"):
            raise Step("evolution is running (pid %s): stop it first (Tools: x), wait for 'done', then run this again" % info.get("pid"))
        if not os.path.exists(save) or os.path.getsize(save) == 0:
            raise Step("no save at %s" % save)
        self.finish("stopped; the save is %d KB" % (os.path.getsize(save) // 1024))
        number, _label, guessed = era(self.folder, self.drafts_dir)
        if self.number is not None:
            number = int(self.number)
        if number <= 0:
            raise Step("no era number known: give one (era=N)")
        self.say("   this era: %d%s" % (number, " (from the backups' names)" if guessed and self.number is None else ""))

        self.step("2. Back up the save")
        game_time = float(info.get("game_time") or 0.0)
        backups = os.path.join(self.folder, "backups")
        os.makedirs(backups, exist_ok=True)
        backup = free_path(os.path.join(backups, backup_name(number, self.label, game_time)))
        shutil.copyfile(save, backup)
        if not same_bytes(save, backup):
            raise Step("the copy %s differs from the save" % backup)
        self.finish("backup %s (checked byte for byte)" % os.path.relpath(backup, self.folder))

        self.step("3. Export preset drafts from the backup")
        folders = []
        for lives in self.min_lives:
            out = "res://tools/data/drafts/era%d_min%d/" % (number, lives)
            if os.path.isdir(os.path.join(self.drafts_dir, "era%d_min%d" % (number, lives))) and not self.redo_drafts:
                self.finish("%s is there already (perhaps edited since): left as it is (redo_drafts=yes exports it again)"
                            % out.replace("res://", ""))
                continue
            code = self.run(godot_script("tools/export_presets.gd", "--", "--save=" + backup, "--min-lives=%d" % lives,
                                         "--out=" + out, "--clean"))
            if code != 0:
                raise Step("export_presets (min %d lives) ended with %d" % (lives, code))
            drafts = glob.glob(os.path.join(self.drafts_dir, "era%d_min%d" % (number, lives), "**", "*.tres"), recursive=True)
            if not drafts:
                raise Step("export_presets (min %d lives) wrote no drafts: no genome has flown that many lives?" % lives)
            folders.append(out.replace("res://", ""))
            self.finish("%d drafts in %s" % (len(drafts), out.replace("res://", "")))

        self.step("4. Rewrite the catalog")
        if self.run(godot_script("tools/classify_presets.gd")) != 0:
            raise Step("classify_presets failed")
        self.finish("tools/data/CATALOG.md rewritten")

        if self.commit:
            self.step("5. Commit the drafts and the catalog")
            paths = ["tools/data/drafts", CATALOG]
            self.run(["git", "add", "--"] + paths)
            if self.run(["git", "diff", "--cached", "--quiet", "--"] + paths) == 0:
                self.finish("nothing changed in the drafts or the catalog: no commit")
            else:
                message = "Era %d preset drafts (%s) and catalog" % (number, self.label)
                if self.run(["git", "commit", "-q", "-m", message, "--"] + paths) != 0:
                    raise Step("git commit failed")
                self.finish("committed: " + message)
        else:
            self.say("\n== 5. (not committing: commit tools/data/drafts and %s yourself)" % CATALOG)

        self.step("6. Record the new era")
        new_number = number + 1
        with open(os.path.join(self.folder, ERA_FILE), "w") as handle:
            json.dump({"era": new_number, "label": self.next_label, "started": int(time.time()), "fresh": self.fresh,
                       "game_time": 0.0 if self.fresh else game_time, "after": os.path.basename(backup)}, handle, indent=1)
        self.finish("era %d (%s)" % (new_number, self.next_label))

        if not self.start:
            self.say("\n== 7. (not started: run evolution yourself with --%s)" % ("new" if self.fresh else "new-era"))
            return 0
        self.step("7. Start era %d" % new_number)
        log = free_path(os.path.join(self.folder, "era%d_%s.log" % (new_number, self.next_label)))
        if self.start == "islands":
            # The islands never start an era themselves: a minute's run here does (records start over), then they go on from its save.
            self.say("   starting the era on the save (about a minute; its console: %s)" % os.path.basename(log))
            command = godot_script("tools/evolution_sim.gd", "--", "--hours=0.01", "--speed=" + self.speed, "--new" if self.fresh else "--new-era")
            if self.run_logged(command, log) != 0:
                raise Step("the run that starts the era failed: see %s" % os.path.basename(log))
            self.finish("era %d started on the save" % new_number)
            if islands_detached("run", self.segments, self.folder, start_process=self.start_process, say=self.say) != 0:
                raise Step("the islands did not start: Tools, m, Evolution islands, run")
            self.finish("islands running, %s segments (Tools: x or islands stop ends them after a segment)" % self.segments)
            return 0
        command = godot_script("tools/evolution_sim.gd", "--", "--hours=" + self.hours, "--speed=" + self.speed,
                               "--new" if self.fresh else "--new-era")
        pid = self.start_process(command, log)
        self.finish("running, pid %d; its console: %s (the Tools tab shows it; x stops it)" % (pid, os.path.basename(log)))
        return 0


def call_logged(command, log):
    """Runs `command` to its end, its output appended to `log`; returns its exit code."""
    with open(log, "a") as handle:
        return subprocess.call(command, cwd=ROOT, env=environment(), stdout=handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)


def start_detached(command, log):
    """Starts `command` in its own session (it outlives the tool and the terminal), output to `log`."""
    handle = open(log, "a")
    process = subprocess.Popen(command, cwd=ROOT, env=environment(), stdout=handle, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                               start_new_session=True)
    return process.pid


def go_on(hours, speed, folder=None, start_process=start_detached, say=print, options=None):
    """Starts the saved evolution again, detached (0), or says why not (1: it runs already).
    `options`: the evolution task's other answers (tasks.EVOLUTION_OPTIONS); a run with its own
    save_dir is apart from the saved evolution and may run beside it."""
    from .tasks import evolution_sim_args
    options = dict(options or {})
    folder = folder or evolution_dir()
    info = status(folder)
    if info and info.get("running") and not options.get("save_dir"):
        say("Evolution is running already (pid %s): the Tools tab's x stops it." % info.get("pid"))
        return 1
    os.makedirs(folder, exist_ok=True)
    log = free_path(os.path.join(folder, "continued_%s.log" % time.strftime("%Y%m%d")))
    pid = start_process(godot_script("tools/evolution_sim.gd", "--", *evolution_sim_args(dict(options, hours=str(hours), speed=str(speed)))), log)
    say("Evolution is running, pid %d; its console: %s.\nThe Tools tab shows it; x stops it (it saves first)." % (pid, log))
    return 0


def islands_detached(action, count="1", folder=None, start_process=start_detached, say=print):
    """islands.py's long actions (segment, run N) started detached, their output in
    logs/islands_<date>.log: hours of segments outlive the menu and the terminal; the Tools tab shows
    them and x (or islands stop) ends the run after the segment that is running."""
    folder = folder or evolution_dir()
    info = status(folder)
    if info and info.get("running"):
        say("Evolution is running already (pid %s%s): stop it first." % (info.get("pid"), ", islands" if info.get("islands") else ""))
        return 1
    os.makedirs(os.path.join(folder, "logs"), exist_ok=True)
    log = free_path(os.path.join(folder, "logs", "islands_%s.log" % time.strftime("%Y%m%d")))
    command = ["python3", "tools/devtool/islands.py", action] + ([str(count)] if action == "run" else [])
    pid = start_process(command, log)
    say("Islands are running (%s), pid %d; their output: %s.\nThe Tools tab shows them; x (or islands stop) ends the run after this segment."
        % (" ".join(command[2:]), pid, log))
    return 0


def latest_run_log(folder):
    """Newest run_*.jsonl path under `folder`/logs, or None."""
    paths = glob.glob(os.path.join(folder, "logs", "run_*.jsonl"))
    return max(paths, key=os.path.getmtime) if paths else None


def role_economy(jsonl_path, by_model=False):
    """Aggregate WP/h, cost-normalized ROI/h, and payback hours by role from an evolution run_*.jsonl log."""
    buckets = {}
    with open(jsonl_path) as handle:
        for raw in handle:
            raw = raw.strip()
            if not raw:
                continue
            row = json.loads(raw)
            age = float(row.get("age", 0.0) or 0.0)
            if age <= 0.0:
                continue
            niche = str(row.get("niche", ""))
            mid = niche.split("|")[1] if "|" in niche else ""
            if by_model:
                role = mid or str((row.get("genome") or {}).get("model", "")) or str(row.get("job", "")) or "unknown"
            elif ":" in mid:
                role = mid.split(":", 1)[1]
            else:
                role = str(row.get("job", "")) or mid or "unknown"
            b = buckets.setdefault(role, {
                "lives": 0, "deaths": 0, "time": 0.0, "earned": 0.0, "spent": 0.0, "died_cost": 0.0, "cost_time": 0.0,
            })
            cost = float(row.get("cost", 0.0) or 0.0)
            died = bool(row.get("died", False))
            b["lives"] += 1
            b["deaths"] += 1 if died else 0
            b["time"] += age
            b["earned"] += float(row.get("earned", 0.0) or 0.0) + float(row.get("bounty", 0.0) or 0.0)
            b["spent"] += float(row.get("spent", 0.0) or 0.0)
            b["died_cost"] += cost if died else 0.0
            b["cost_time"] += cost * age
    out = []
    for role, b in buckets.items():
        hours = b["time"] / 3600.0
        avg_cost = b["cost_time"] / b["time"] if b["time"] > 0 else 0.0
        gross_wp_h = b["earned"] / hours if hours > 0 else 0.0
        op_net_wp_h = (b["earned"] - b["spent"]) / hours if hours > 0 else 0.0
        full_net_wp_h = (b["earned"] - b["spent"] - b["died_cost"]) / hours if hours > 0 else 0.0
        out.append({
            "role": role,
            "lives": b["lives"],
            "deaths": b["deaths"],
            "survival_rate": (b["lives"] - b["deaths"]) / float(b["lives"]) if b["lives"] > 0 else 0.0,
            "hours": hours,
            "avg_cost": avg_cost,
            "gross_wp_h": gross_wp_h,
            "op_net_wp_h": op_net_wp_h,
            "full_net_wp_h": full_net_wp_h,
            "op_roi_h": op_net_wp_h / avg_cost if avg_cost > 0 else 0.0,
            "full_roi_h": full_net_wp_h / avg_cost if avg_cost > 0 else 0.0,
            "payback_h": avg_cost / op_net_wp_h if op_net_wp_h > 0 else math.inf,
        })
    return sorted(out, key=lambda r: -r["op_roi_h"])


def format_role_economy(rows):
    """Plain-text table of role_economy() rows."""
    lines = ["Role              Lives  Surv%    Hours  AvgCost   Gross/h  OpNet/h  FullNet/h   OpROI   Payback"]
    for r in rows:
        payback = "%.1f h" % r["payback_h"] if math.isfinite(r["payback_h"]) else "never"
        lines.append("%-16s  %5d  %4.0f%%  %7.1f  %7.0f  %+8.0f  %+7.0f  %+9.0f  %5.2fx  %8s" % (
            r["role"][:16], r["lives"], r["survival_rate"] * 100.0, r["hours"], r["avg_cost"],
            r["gross_wp_h"], r["op_net_wp_h"], r["full_net_wp_h"], r["op_roi_h"], payback))
    return lines


def main(argv):
    values = dict(arg.split("=", 1) for arg in argv if "=" in arg)
    if argv[:1] == ["economy"]:
        log_path = values.get("log") or latest_run_log(evolution_dir())
        if not log_path or not os.path.exists(log_path):
            print("No evolution run_*.jsonl log found.")
            return 1
        by_model = str(values.get("by_model", "no")).lower() in ("yes", "y", "true", "1")
        print("EVOLUTION ROLE ECONOMY (%s%s)" % (os.path.basename(log_path), ", by model" if by_model else ""))
        print("\n".join(format_role_economy(role_economy(log_path, by_model=by_model))))
        return 0
    if argv[:1] == ["islands"]:
        return islands_detached(values.get("action", "segment"), values.get("segments", "1"))
    if argv[:1] == ["go_on"]:
        return go_on(values.get("hours", "1"), values.get("speed", "6"), options=values)
    yes = lambda key, default: str(values.get(key, default)).lower() in ("yes", "y", "true", "1")
    flow = NewEra(evolution_dir(), values.get("label", ""), values.get("next", ""), values.get("hours", "20"), values.get("speed", "8"),
                  [int(n) for n in values.get("min_lives", "10,5").split(",") if n.strip()], fresh=values.get("kind") == "fresh",
                  commit=yes("commit", "yes"), number=values.get("era") or None, redo_drafts=yes("redo_drafts", "no"),
                  start="islands" if values.get("start") == "islands" else yes("start", "yes"), segments=values.get("segments", "6"))
    return flow.go()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
