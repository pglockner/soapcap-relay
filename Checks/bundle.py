"""The app itself, built from a clean copy of the repository with ./build.sh
(A1, B2, G5). The copy keeps its build folder, so only what changed is built
again, and nothing is built when nothing changed. The app is never started.
"""
import hashlib
import os
import plistlib
import shutil
import subprocess
from pathlib import Path

from source import b2_script_adds_no_helper, read
from swift_text import ROOT

COPY = ROOT / ".build/checks/clone"


def copy():
    """Brings the copy up to date with what git would commit, and returns a
    fingerprint of it. Files that didn't change keep their dates."""
    names = subprocess.run(["git", "ls-files", "-coz", "--exclude-standard"], cwd=ROOT, capture_output=True, text=True).stdout.split("\0")
    names = sorted(n for n in names if n and (ROOT / n).is_file() and not n.startswith(("Tests/", "Checks/")))
    whole = hashlib.sha256()
    for name in names:
        data, target = (ROOT / name).read_bytes(), COPY / name
        whole.update(name.encode() + b"\0" + data)
        if not target.is_file() or target.read_bytes() != data:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        shutil.copymode(ROOT / name, target)
    # The package names its test folders, which have to be there; the app
    # needs nothing in them.
    for folder in (ROOT / "Tests").iterdir():
        if folder.is_dir():
            (COPY / "Tests" / folder.name / "Fixtures").mkdir(parents=True, exist_ok=True)
            (COPY / "Tests" / folder.name / "Empty.swift").touch()
    wanted = set(names)
    for top, folders, files in os.walk(COPY):
        relative = Path(top).relative_to(COPY)
        if relative == Path("."):
            folders[:] = [f for f in folders if f not in (".build", "build", "Tests")]
        for file in files:
            if str(relative / file) not in wanted:
                (Path(top) / file).unlink()
    return whole.hexdigest()


def is_program(path):
    with open(path, "rb") as file:
        head = file.read(16)
    # Mach-O, and of its kinds the one that is started (2).
    return head[:4] == b"\xcf\xfa\xed\xfe" and int.from_bytes(head[12:16], "little") == 2


def problems():
    """{ID: problems}, or a failure to build under every ID."""
    # Not worth minutes of building llama.cpp: it fails as it is.
    if helpers := b2_script_adds_no_helper():
        return {i: [f"not built: build.sh still adds a helper program ({helpers[0]})"] for i in ("B2", "A1", "G5")}
    print_of, done = copy(), COPY / "build/fingerprint"
    if not (done.is_file() and done.read_text() == print_of):
        shutil.rmtree(COPY / "build", ignore_errors=True)
        env = {k: v for k, v in os.environ.items() if not k.startswith(("SOAPCAP_", "RELAY_"))}
        run = subprocess.run(["./build.sh"], cwd=COPY, capture_output=True, text=True, env=env)
        if run.returncode:
            said = [l for l in (run.stdout + run.stderr).splitlines() if "error" in l.lower()] or (run.stdout + run.stderr).splitlines()[-3:]
            return {i: ["./build.sh fails in a clean copy: " + " / ".join(said[:3])[:400]] for i in ("B2", "A1", "G5")}
        done.write_text(print_of)

    found = {"B2": [], "A1": [], "G5": []}
    apps = [p for p in COPY.glob("build/**/*.app") if ".app/" not in str(p.relative_to(COPY))]
    if len(apps) != 1:
        return {i: [f"./build.sh made {[a.name for a in apps] or 'no app'}, not one app"] for i in found}
    app = apps[0]
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    programs = [p for p in app.rglob("*") if p.is_file() and not p.is_symlink() and is_program(p)]
    if [p.name for p in programs] != [info.get("CFBundleExecutable")]:
        found["B2"].append(f"programs in the app: {[str(p.relative_to(app)) for p in programs]}, where only its own belongs")
    if (app / "Contents/Helpers").exists():
        found["B2"].append("the app has a Helpers folder")
    if subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], capture_output=True).returncode:
        found["B2"].append("the app's signature doesn't hold")
    if not (app / "Contents/Resources" / (info.get("CFBundleIconFile", "none").removesuffix(".icns") + ".icns")).is_file():
        found["B2"].append("the app has no icon")
    if not list(app.glob("Contents/Resources/**/default.metallib")):
        found["B2"].append("the app lacks the Metal library that de-identifying runs on")

    if app.name != "Soapcap Relay.app":
        found["A1"].append(f"the app is {app.name}, not Soapcap Relay.app")
    for key, value in (("CFBundleName", "Soapcap Relay"), ("CFBundleIdentifier", "com.jukenzie.soapcap-relay")):
        if info.get(key) != value:
            found["A1"].append(f"{key} is {info.get(key)}, not {value}")
    if info.get("CFBundleExecutable") == "Soapcap":
        found["A1"].append("the program inside is called Soapcap")
    signed = subprocess.run(["codesign", "-d", "-v", str(app)], capture_output=True, text=True).stderr
    if "Identifier=com.jukenzie.soapcap-relay\n" not in signed:
        found["A1"].append("the app is signed under another ID, and macOS keeps permissions by it")
    if info.get("CFBundleShortVersionString") != "0.1.0" or read("VERSION").strip() != "0.1.0":
        found["G5"].append(f"the app says it is {info.get('CFBundleShortVersionString')}, not 0.1.0")
    return found


if __name__ == "__main__":
    print(problems())
