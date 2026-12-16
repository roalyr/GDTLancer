#!/usr/bin/env python3
"""Provision Android export prerequisites for Godot 3.6 and optionally export the debug APK.

Ensures on a fresh Linux machine:
  1. JDK (prefers Java 17; falls back to system JDK or downloads Temurin 17 into user data)
  2. Godot 3.6 export templates (~/.local/share/godot/templates/3.6.stable/android_{debug,release}.apk)
  3. Android SDK command-line tools, platform-tools, build-tools;33.0.2, platforms;android-33
  4. Generic Android debug keystore (~/.android/debug.keystore, alias androiddebugkey, pass android)
  5. ~/.config/godot/editor_settings-3.tres wired to those paths
"""

import glob
import os
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request
import zipfile

if __package__ in (None, ""):
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from devtool import tasks  # noqa: E402
from devtool.version_stamp import stamped_build_timestamp  # noqa: E402

TEMPLATES_URL = "https://github.com/godotengine/godot/releases/download/3.6-stable/Godot_v3.6-stable_export_templates.tpz"
CMDTOOLS_URL = "https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"
TEMURIN17_API_URL = "https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse"

GODOT_TEMPLATES_DIR = os.path.expanduser("~/.local/share/godot/templates/3.6.stable")
GODOT_EDITOR_SETTINGS = os.path.expanduser("~/.config/godot/editor_settings-3.tres")
DEFAULT_SDK_DIR = os.path.expanduser("~/.local/share/android-sdk")
DEFAULT_JDK_DIR = os.path.expanduser("~/.local/share/gdtlancer-android/jdk17")
DEFAULT_KEYSTORE = os.path.expanduser("~/.android/debug.keystore")
KEYSTORE_USER = "androiddebugkey"
KEYSTORE_PASS = "android"
BUILD_TOOLS_VER = "33.0.2"
PLATFORM_VER = "android-33"


def _download(url: str, dest: str, label: str) -> None:
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    tmp = dest + ".part"
    print(f"[android] Downloading {label} from {url} ...", flush=True)
    req = urllib.request.Request(url, headers={"User-Agent": "GDTLancer-devtool/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp, open(tmp, "wb") as out:
        shutil.copyfileobj(resp, out)
    os.replace(tmp, dest)


def ensure_jdk() -> str:
    for env_key in ("ANDROID_JAVA_HOME", "JAVA_HOME"):
        val = os.environ.get(env_key, "")
        if val and os.path.isfile(os.path.join(val, "bin", "keytool")):
            return val
    for pattern in ("/usr/lib/jvm/java-17-*", "/usr/lib/jvm/temurin-17-*", "/usr/lib/jvm/java-21-*"):
        for candidate in sorted(glob.glob(pattern)):
            if os.path.isfile(os.path.join(candidate, "bin", "keytool")):
                return candidate
    if os.path.isfile(os.path.join(DEFAULT_JDK_DIR, "bin", "keytool")):
        return DEFAULT_JDK_DIR
    java_bin = shutil.which("java")
    if java_bin:
        jdk_root = os.path.dirname(os.path.dirname(os.path.realpath(java_bin)))
        if os.path.isfile(os.path.join(jdk_root, "bin", "keytool")):
            return jdk_root
    archive = os.path.join(tasks.DEV_DIR, "out", "temurin17.tar.gz")
    _download(TEMURIN17_API_URL, archive, "Temurin OpenJDK 17")
    os.makedirs(DEFAULT_JDK_DIR, exist_ok=True)
    with tarfile.open(archive, "r:gz") as tf:
        tf.extractall(os.path.dirname(DEFAULT_JDK_DIR))
        top_dirs = {m.name.split("/")[0] for m in tf.getmembers() if "/" in m.name}
    extracted = os.path.join(os.path.dirname(DEFAULT_JDK_DIR), sorted(top_dirs)[0])
    if os.path.abspath(extracted) != os.path.abspath(DEFAULT_JDK_DIR):
        if os.path.isdir(DEFAULT_JDK_DIR):
            shutil.rmtree(DEFAULT_JDK_DIR)
        os.rename(extracted, DEFAULT_JDK_DIR)
    os.remove(archive)
    return DEFAULT_JDK_DIR


def ensure_templates() -> str:
    debug_apk = os.path.join(GODOT_TEMPLATES_DIR, "android_debug.apk")
    release_apk = os.path.join(GODOT_TEMPLATES_DIR, "android_release.apk")
    if os.path.isfile(debug_apk) and os.path.isfile(release_apk):
        return GODOT_TEMPLATES_DIR
    tpz = os.path.join(tasks.DEV_DIR, "out", "Godot_v3.6-stable_export_templates.tpz")
    _download(TEMPLATES_URL, tpz, "Godot 3.6 export templates")
    os.makedirs(GODOT_TEMPLATES_DIR, exist_ok=True)
    with zipfile.ZipFile(tpz, "r") as zf:
        for member in zf.infolist():
            if member.is_dir() or not member.filename.startswith("templates/"):
                continue
            rel = member.filename[len("templates/"):]
            if not rel:
                continue
            target = os.path.join(GODOT_TEMPLATES_DIR, rel)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with zf.open(member) as src, open(target, "wb") as dst:
                shutil.copyfileobj(src, dst)
    os.remove(tpz)
    return GODOT_TEMPLATES_DIR


def ensure_android_sdk(jdk_dir: str) -> str:
    sdk_dir = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME") or DEFAULT_SDK_DIR
    adb = os.path.join(sdk_dir, "platform-tools", "adb")
    apksigner = glob.glob(os.path.join(sdk_dir, "build-tools", "*", "apksigner"))
    platform_jar = glob.glob(os.path.join(sdk_dir, "platforms", "*", "android.jar"))
    if os.path.isfile(adb) and apksigner and platform_jar:
        return sdk_dir

    sdkmanager = os.path.join(sdk_dir, "cmdline-tools", "latest", "bin", "sdkmanager")
    if not os.path.isfile(sdkmanager):
        zip_path = os.path.join(tasks.DEV_DIR, "out", "commandlinetools.zip")
        _download(CMDTOOLS_URL, zip_path, "Android SDK command-line tools")
        latest_dir = os.path.join(sdk_dir, "cmdline-tools", "latest")
        tmp_extract = os.path.join(sdk_dir, "cmdline-tools", "_tmp")
        if os.path.isdir(tmp_extract):
            shutil.rmtree(tmp_extract)
        os.makedirs(tmp_extract, exist_ok=True)
        with zipfile.ZipFile(zip_path, "r") as zf:
            zf.extractall(tmp_extract)
        inner = os.path.join(tmp_extract, "cmdline-tools")
        if os.path.isdir(latest_dir):
            shutil.rmtree(latest_dir)
        shutil.move(inner if os.path.isdir(inner) else tmp_extract, latest_dir)
        shutil.rmtree(tmp_extract, ignore_errors=True)
        for exe in glob.glob(os.path.join(latest_dir, "bin", "*")):
            os.chmod(exe, 0o755)
        os.remove(zip_path)

    env = os.environ.copy()
    env["JAVA_HOME"] = jdk_dir
    env["PATH"] = os.path.join(jdk_dir, "bin") + os.pathsep + env.get("PATH", "")
    print("[android] Accepting Android SDK licenses ...", flush=True)
    subprocess.run(
        [sdkmanager, f"--sdk_root={sdk_dir}", "--licenses"],
        input=("y\n" * 30).encode(),
        env=env,
        stdout=subprocess.DEVNULL,
        check=False,
    )
    print(f"[android] Installing platform-tools, build-tools;{BUILD_TOOLS_VER}, {PLATFORM_VER} ...", flush=True)
    subprocess.run(
        [sdkmanager, f"--sdk_root={sdk_dir}", "platform-tools", f"build-tools;{BUILD_TOOLS_VER}", f"platforms;{PLATFORM_VER}"],
        input=("y\n" * 10).encode(),
        env=env,
        check=True,
    )
    return sdk_dir


def ensure_keystore(jdk_dir: str) -> str:
    if os.path.isfile(DEFAULT_KEYSTORE):
        return DEFAULT_KEYSTORE
    os.makedirs(os.path.dirname(DEFAULT_KEYSTORE), exist_ok=True)
    keytool = os.path.join(jdk_dir, "bin", "keytool")
    if not os.path.isfile(keytool):
        keytool = shutil.which("keytool") or "keytool"
    print(f"[android] Creating debug keystore at {DEFAULT_KEYSTORE} ...", flush=True)
    subprocess.run(
        [
            keytool, "-genkey", "-v",
            "-keystore", DEFAULT_KEYSTORE,
            "-storepass", KEYSTORE_PASS,
            "-alias", KEYSTORE_USER,
            "-keypass", KEYSTORE_PASS,
            "-keyalg", "RSA",
            "-keysize", "2048",
            "-validity", "10000",
            "-dname", "CN=Android Debug,O=Android,C=US",
        ],
        check=True,
    )
    return DEFAULT_KEYSTORE


def wire_editor_settings(jdk_dir: str, sdk_dir: str, keystore_path: str) -> None:
    os.makedirs(os.path.dirname(GODOT_EDITOR_SETTINGS), exist_ok=True)
    if os.path.isfile(GODOT_EDITOR_SETTINGS):
        with open(GODOT_EDITOR_SETTINGS, "r", encoding="utf-8") as f:
            text = f.read()
    else:
        text = '[gd_resource type="EditorSettings" format=2]\n\n[resource]\n'

    updates = {
        "export/android/java_sdk_path": f'"{jdk_dir}"',
        "export/android/android_sdk_path": f'"{sdk_dir}"',
        "export/android/debug_keystore": f'"{keystore_path}"',
        "export/android/debug_keystore_user": f'"{KEYSTORE_USER}"',
        "export/android/debug_keystore_pass": f'"{KEYSTORE_PASS}"',
    }
    for key, val in updates.items():
        pattern = re.compile(r"^" + re.escape(key) + r"\s*=.*$", re.MULTILINE)
        line = f"{key} = {val}"
        if pattern.search(text):
            text = pattern.sub(lambda _m: line, text)
        else:
            if not text.endswith("\n"):
                text += "\n"
            text += line + "\n"

    with open(GODOT_EDITOR_SETTINGS, "w", encoding="utf-8") as f:
        f.write(text)


def ensure_android_env() -> dict:
    jdk_dir = ensure_jdk()
    templates_dir = ensure_templates()
    sdk_dir = ensure_android_sdk(jdk_dir)
    keystore_path = ensure_keystore(jdk_dir)
    wire_editor_settings(jdk_dir, sdk_dir, keystore_path)
    return {
        "jdk": jdk_dir,
        "templates": templates_dir,
        "sdk": sdk_dir,
        "keystore": keystore_path,
    }


def export_apk(apk_path: str) -> int:
    info = ensure_android_env()
    out_dir = os.path.dirname(os.path.abspath(apk_path))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    env = tasks.environment()
    env["JAVA_HOME"] = info["jdk"]
    env["ANDROID_HOME"] = info["sdk"]
    env["ANDROID_SDK_ROOT"] = info["sdk"]
    cmd = tasks.godot("--no-window", "--export-debug", "Android", apk_path)
    with stamped_build_timestamp(tasks.ROOT) as stamp:
        print(f"[export] Stamped build version timestamp: {stamp}", flush=True)
        print("$ " + " ".join(cmd), flush=True)
        proc = subprocess.run(cmd, cwd=tasks.ROOT, env=env)
    return proc.returncode


def main(argv: list) -> int:
    if len(argv) >= 2 and argv[0] == "--export":
        return export_apk(argv[1])
    info = ensure_android_env()
    print("Android export environment ready:", info)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
