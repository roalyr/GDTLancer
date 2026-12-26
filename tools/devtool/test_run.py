"""
The GUT tests as the tests task and the release run them:

    python3 tools/devtool/test_run.py [pack=all|fast|unit|scenes|content|sim|changed] [dir=res://src/tests/...] [file=test_x.gd]

1. Godot compiles every selected test script first (one bridge, a few seconds): a script that does
   not parse stops the run with its name. GUT 7.4.3 hangs on such a file instead of failing, so
   without this a run (or a release) would wait for good.
2. GUT runs under coreutils `timeout` (TIMEOUT s): whatever else hangs, the run ends with code 124.
"""

import json
import os
import subprocess
import sys

if __package__ in (None, ""):
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    from devtool.tasks import ROOT, environment, godot_script  # noqa: E402
    from devtool.bridge import Bridge  # noqa: E402
else:
    from .tasks import ROOT, environment, godot_script
    from .bridge import Bridge

TESTS = "res://src/tests"
TIMEOUT = 2700  # s for the whole GUT run
PACKS = ("all", "fast", "unit", "scenes", "content", "sim", "changed")

SIM_FILES = {
    "test_steady_course.gd",
    "test_charge_flight.gd",
    "test_platform_controller.gd",
    "test_mining.gd",
    "test_bridge_commands.gd",
}
CONTENT_FILES = {
    "test_strings.gd",
    "test_sector_layout.gd",
    "test_template_indexer.gd",
}
CONTENT_PREFIXES = (
    "res://src/tests/database/",
    "res://src/tests/core/validation/",
    "res://src/tests/art/",
)
SCENES_PREFIXES = (
    "res://src/tests/core/ui/",
    "res://src/tests/scenes/",
    "res://src/tests/core/sound/",
)


def scripts(folder=TESTS, root=ROOT):
    """res:// paths of the test scripts under `folder` (res://)."""
    base = os.path.join(root, folder[len("res://"):])
    found = []
    for here, _dirs, files in os.walk(base):
        for name in sorted(files):
            if name.endswith(".gd"):
                found.append("res://" + os.path.relpath(os.path.join(here, name), root).replace(os.sep, "/"))
    return sorted(found)


def classify(path):
    """Classifies a res:// test script path into 'sim', 'content', 'scenes', or 'unit'."""
    name = os.path.basename(path)
    if name in SIM_FILES or name.endswith("_sim.gd") or name.endswith("_slow.gd"):
        return "sim"
    if name in CONTENT_FILES or path.startswith(CONTENT_PREFIXES):
        return "content"
    if path.startswith(SCENES_PREFIXES):
        return "scenes"
    return "unit"


def scripts_for_pack(pack, folder=TESTS, root=ROOT):
    """Returns sorted res:// test paths belonging to `pack` under `folder`."""
    all_scripts = scripts(folder, root)
    if pack == "all":
        return all_scripts
    if pack == "fast":
        return [p for p in all_scripts if classify(p) in ("unit", "scenes")]
    if pack in ("unit", "scenes", "content", "sim"):
        return [p for p in all_scripts if classify(p) == pack]
    raise ValueError("Unknown test pack: %r" % pack)


def write_pack_config(selected, root=ROOT):
    """Writes a temporary GUT config selecting `selected` scripts; returns its res:// path."""
    with open(os.path.join(root, ".gutconfig.json")) as handle:
        cfg = json.load(handle)
    cfg["dirs"] = []
    cfg["tests"] = list(selected)
    out_dir = os.path.join(root, ".dev", "out")
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, "gut_pack.json")
    with open(path, "w") as handle:
        json.dump(cfg, handle, indent=2)
    return "res://.dev/out/gut_pack.json"


def unparsable(folder=TESTS, bridge=None, root=ROOT, paths=None):
    """The test scripts under `folder` (or `paths`) that Godot cannot compile, each as
    'res://path' or 'res://path: Godot's parse error'."""
    if bridge is None:
        with Bridge() as line:
            return unparsable(folder, line, root, paths=paths)
    targets = scripts(folder, root) if paths is None else list(paths)
    bad = []
    for path in targets:
        with open(os.path.join(root, path[len("res://"):])) as handle:
            source = handle.read()
        log = getattr(bridge, "log", [])
        seen = len(log)
        if not bridge.call("check_script", source=source).get("ok"):
            new = log[seen:]
            errors = [line.strip().replace("SCRIPT ERROR: ", "") for line in new if "error" in line.lower() and "at:" not in line]
            where = [line.rsplit("built-in:", 1)[1].rstrip(")") for line in new if "built-in:" in line]
            if errors:
                path += ":%s" % where[0] if where else ""
                path += ": " + errors[0]
            bad.append(path)
    return bad


def gut_command(folder="", file="", config=""):
    """GUT over every test (or `folder`'s, `file`'s, or `config`'s), under `timeout` TIMEOUT."""
    args = ["addons/gut/gut_cmdln.gd", "-gexit"]
    if config:
        args.append("-gconfig=" + config)
    elif folder:
        args.append("-gdir=" + folder)
    if file:
        args.append("-gselect=" + file)
    return ["timeout", str(TIMEOUT)] + godot_script(*args)


def changed_files(root=ROOT):
    """Returns sorted repo-relative paths modified, staged, or untracked in git."""
    out = subprocess.check_output(["git", "status", "--porcelain"], cwd=root, text=True)
    paths = []
    for line in out.splitlines():
        if not line.strip():
            continue
        entry = line[3:]
        if " -> " in entry:
            entry = entry.split(" -> ", 1)[1]
        paths.append(entry.strip().replace(os.sep, "/"))
    return sorted(set(paths))


def plan_for_changes(paths, root=ROOT):
    """Maps repo-relative changed paths to {'gut_packs', 'gut_files', 'validate', 'py_tests'}."""
    packs = []
    gut_files = []
    validate = False
    py_tests = "none"

    def add_pack(name):
        if name not in packs:
            packs.append(name)

    for rel in paths:
        rel = rel.replace(os.sep, "/").lstrip("./")
        if rel.startswith(("database/", "scenes/levels/", "assets/", "tools/data/")):
            validate = True
            add_pack("content")
        elif rel.startswith(("src/core/agents/", "src/modules/piloting/")):
            add_pack("unit")
            add_pack("sim")
        elif rel.startswith(("src/core/ui/", "scenes/ui/")):
            add_pack("scenes")
        elif rel.startswith((
            "src/autoload/",
            "src/core/systems/",
            "src/core/evolution/",
            "src/core/utils/",
            "src/core/targeting/",
        )):
            add_pack("unit")
        elif rel.startswith("src/core/validation/"):
            validate = True
            add_pack("content")
        elif rel.startswith("src/scenes/"):
            add_pack("scenes")
            add_pack("content")
        elif rel.startswith("src/tests/") and rel.endswith(".gd"):
            full = os.path.join(root, rel)
            if os.path.isfile(full):
                res = "res://" + rel
                if res not in gut_files:
                    gut_files.append(res)
        elif rel.startswith("tools/devtool/"):
            if "app.py" in rel or "bridge" in rel:
                py_tests = "full"
            elif py_tests == "none":
                py_tests = "fast"
            if "bridge_commands.gd" in rel:
                add_pack("sim")
        elif rel == "tools/dev.py" or (rel.startswith("tools/") and rel.endswith(".py")):
            if py_tests == "none":
                py_tests = "fast"
        else:
            validate = True
            add_pack("all")

    if "all" in packs:
        packs = ["all"]
    return {
        "gut_packs": packs,
        "gut_files": sorted(gut_files),
        "validate": validate,
        "py_tests": py_tests,
    }


def _run_validate():
    print("Running content validation...", flush=True)
    return subprocess.call(godot_script("tools/devtool/validate.gd"), cwd=ROOT, env=environment())


def _run_gut(selected, folder="", file=""):
    if selected is not None and not selected:
        print("No matching GUT scripts; skipping GUT.")
        return 0
    print("Compiling the test scripts first (a test that does not parse hangs GUT)...", flush=True)
    bad = unparsable(folder or TESTS, paths=selected)
    if bad:
        print("These test scripts do not parse; fix them first:")
        for path in bad:
            print("  " + path)
        return 1
    cfg = ""
    try:
        if selected is not None:
            cfg = write_pack_config(selected)
        code = subprocess.call(gut_command("" if cfg else folder, file, config=cfg), cwd=ROOT, env=environment())
    finally:
        if cfg:
            cfg_path = os.path.join(ROOT, cfg[len("res://"):])
            if os.path.exists(cfg_path):
                os.remove(cfg_path)
    if code == 124:
        print("GUT did not finish in %d s and was stopped." % TIMEOUT)
    return code


def _run_python_tests(mode):
    venv_py = os.path.join(ROOT, ".dev", "venv", "bin", "python")
    py = venv_py if os.path.exists(venv_py) else sys.executable
    env = dict(environment())
    tools_dir = os.path.join(ROOT, "tools")
    env["PYTHONPATH"] = tools_dir + (os.pathsep + env["PYTHONPATH"] if env.get("PYTHONPATH") else "")
    if mode == "fast":
        tests_dir = os.path.join(tools_dir, "devtool", "tests")
        files = sorted(
            name for name in os.listdir(tests_dir)
            if name.startswith("test_") and name.endswith(".py")
            and name not in ("test_app.py", "test_bridge_live.py")
        )
        print("Running fast Python devtool tests (%d modules)..." % len(files), flush=True)
        for name in files:
            code = subprocess.call([py, "-m", "unittest", "devtool.tests." + name[:-3]], cwd=ROOT, env=env)
            if code != 0:
                return code
        return 0
    print("Running full Python devtool tests...", flush=True)
    return subprocess.call([py, "-m", "unittest", "discover", "-s", os.path.join(tools_dir, "devtool", "tests"), "-p", "test_*.py"], cwd=ROOT, env=env)


def main(argv):
    values = dict(arg.split("=", 1) for arg in argv if "=" in arg)
    folder = values.get("dir", "")
    file_arg = values.get("file", "")
    pack = values.get("pack", "all")
    run_validate = values.get("validate", "no").lower() in ("1", "true", "yes")

    if pack not in PACKS:
        print("Unknown pack '%s'. Choose from: %s" % (pack, ", ".join(PACKS)))
        return 2

    if pack == "changed":
        changed = changed_files()
        plan = plan_for_changes(changed)
        print("Changed test plan: %s" % plan, flush=True)
        if not plan["validate"] and not plan["gut_packs"] and not plan["gut_files"] and plan["py_tests"] == "none":
            print("Nothing changed; no tests to run.")
            return 0
        if plan["validate"]:
            code = _run_validate()
            if code != 0:
                return code
        if any(p == "database/strings/strings.json" for p in changed):
            from . import strings as strings_mod
            str_probs = strings_mod.problems(strings_mod.load(), strings_mod.used_keys())
            if str_probs:
                print("String problems:")
                for key, prob in str_probs[:20]:
                    print("  %s: %s" % (key, prob))
                return 1
        selected = []
        for p in plan["gut_packs"]:
            selected.extend(scripts_for_pack(p, folder or TESTS))
        selected.extend(plan["gut_files"])
        selected = sorted(set(selected))
        if selected:
            code = _run_gut(None if plan["gut_packs"] == ["all"] else selected)
            if code != 0:
                return code
        if plan["py_tests"] != "none":
            code = _run_python_tests(plan["py_tests"])
            if code != 0:
                return code
        return 0

    if run_validate:
        code = _run_validate()
        if code != 0:
            return code

    if pack == "all" or file_arg:
        selected = None
    else:
        selected = scripts_for_pack(pack, folder or TESTS)
    return _run_gut(selected, folder=folder, file=file_arg)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
