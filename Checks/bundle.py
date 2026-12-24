"""The app itself, built from a clean copy of the repository with ./build.sh
(A1, B2, G5, H2). The copy keeps its build folder, so only what changed is built
again, and nothing is built when nothing changed. The app is never started.

It is built three ways into the same place: as a trial build with the made-up
sessions, with them turned off, and plain. So a plain build is also seen not
to keep what a trial build left.
"""
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

from source import b2_script_adds_no_helper, read
from swift_text import ROOT

COPY = ROOT / ".build/checks/clone"
APP = "build/Soapcap Relay.app"
TRIAL = COPY / "trial/Soapcap Relay.app"
SESSIONS = "Tests/RelayTests/Fixtures/sessions/"


def copy():
    """Brings the copy up to date with what git would commit, and returns a
    fingerprint of it. Files that didn't change keep their dates."""
    names = subprocess.run(["git", "ls-files", "-coz", "--exclude-standard"], cwd=ROOT, capture_output=True, text=True).stdout.split("\0")
    names = sorted(n for n in names if n and (ROOT / n).is_file() and (n.startswith(SESSIONS) or not n.startswith(("Tests/", "Checks/"))))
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
            folders[:] = [f for f in folders if f not in (".build", "build", "trial", "Tests")]
        for file in files:
            if str(relative / file) not in wanted:
                (Path(top) / file).unlink()
    return whole.hexdigest()


def is_program(path):
    with open(path, "rb") as file:
        head = file.read(16)
    # Mach-O, and of its kinds the one that is started (2).
    return head[:4] == b"\xcf\xfa\xed\xfe" and int.from_bytes(head[12:16], "little") == 2


def session_lines():
    """The longest line of each made-up session: found in an app, it is there."""
    return {p.name: max(p.read_text().splitlines(), key=len).encode() for p in sorted((ROOT / SESSIONS).glob("*.txt"))}


def held(app):
    """Which of the made-up sessions an app has in it, in whatever file."""
    lines, there = session_lines(), set()
    for path in app.rglob("*"):
        if path.is_file() and not path.is_symlink():
            data = path.read_bytes()
            there |= {name for name, line in lines.items() if line in data}
            if "names-to-catch" in path.name.lower():
                there.add(path.name)
    return sorted(there)


def lacks(text):
    """What "Names to catch" was to have in it, and doesn't. A place inside a
    longer word can't be told from any other long name, so it isn't asked."""
    words = re.findall(r"[\w'’@.-]*\w", re.sub(r"(?m)^\w+: ", "", text))
    bare = {re.sub(r"['’]s$", "", w) for w in words}
    letters = [re.sub(r"\W", "", w) for w in words]
    ordinary = {"She", "He", "That", "It", "Let", "What", "Who", "There", "Here", "How", "Where"}
    has = {
        "a name in one word and in two": any(a + b == w for a, b in zip(letters, letters[1:]) if a[:1].isupper() and b[:1].isupper() for w in letters),
        "a hyphenated name": any(re.fullmatch(r"[A-Z]\w+-[A-Z]\w+", w) for w in bare),
        "a possessive": any(re.fullmatch(r"[A-Z]\w+['’]s", w) and w[:-2] not in ordinary for w in words),
        "a plural": any(b + s in bare for b in bare if re.fullmatch(r"[A-Z]\w{2,}", b) for s in ("s", "es")),
        "a name that is also a word": any(w[:-2].lower() in words for w in words if re.fullmatch(r"[A-Z]\w+['’]s", w) and w[:-2] not in ordinary),
        "an email address": bool(re.search(r"[\w.]+@(example\.(com|org|net)|[\w.]+\.example)\b", text)),
        "a name of two letters": bool(re.search(r"[a-z],? (?!Mc|Dr|Mr|Ms|St)[A-Z][a-z]\b", text)),
    }
    return [what for what, there in has.items() if not there]


def trial_problems(app, trial, off):
    """H2: which builds hold the sessions, and that a trial build has all nine."""
    found, wanted = [], sorted(session_lines())
    for what, there in (("a plain ./build.sh", held(app)), ("RELAY_TEST_SESSIONS=0", off)):
        if there:
            found.append(f"{what} makes an app with made-up sessions in it: {', '.join(there)}")
    if missing := [n for n in wanted if n not in held(trial)]:
        found.append(f"the trial build lacks {', '.join(missing)}")
    signature = "Contents/_CodeSignature"
    extra = [p for p in trial.rglob("*") if p.is_file() and signature not in str(p) and not (app / p.relative_to(trial)).exists()]
    if programs := [p.name for p in extra if is_program(p)]:
        found.append(f"the trial build has another program: {programs}")
    lines = session_lines().values()
    ninth = [p.read_text(errors="replace") for p in extra if not any(l in p.read_bytes() for l in lines)]
    if len(ninth) != 1:
        found.append(f"beside the eight sessions the trial build has {len(ninth)} files of its own, not “Names to catch” alone")
    elif missing := lacks(ninth[0]):
        found.append(f"“Names to catch” lacks {', '.join(missing)}")
    if subprocess.run(["codesign", "--verify", "--deep", "--strict", str(trial)], capture_output=True).returncode:
        found.append("the trial build's signature doesn't hold")
    return found


# Whatever notarize.sh calls, saying yes to all of it and doing nothing.
STAND_IN = """#!/bin/bash
echo "$(basename "$0") $*" >> "$RELAY_CALLS"
case "$(basename "$0") $*" in
  codesign*) echo "Authority=Developer ID Application: Nobody (0000000000)" ;;
  "xcrun notarytool submit"*) printf '  id: 0000\\n  status: Accepted\\n' ;;
  ditto*) touch "${@: -1}" ;;
  pgrep*) exit 1 ;;
esac
"""


def notarize_problems(app, trial):
    """H2: notarize.sh sends a plain app to Apple and refuses one that holds
    the sessions. What it calls is stood in for, and the network is out of its
    reach, so nothing is sent whichever way it goes."""
    found = []
    with tempfile.TemporaryDirectory(prefix="relay-notarize-") as scratch:
        scratch = Path(scratch)
        (scratch / "bin").mkdir()
        for name in ("codesign", "xcrun", "ditto", "spctl", "pgrep", "security", "curl"):
            (scratch / "bin" / name).write_text(STAND_IN)
            (scratch / "bin" / name).chmod(0o755)
        for what, source in (("trial", trial), ("plain", app)):
            copy, calls = scratch / what / source.name, scratch / f"{what}.calls"
            copy.parent.mkdir()
            calls.touch()
            subprocess.run(["cp", "-Rc", str(source), str(copy)], check=True)
            env = {k: v for k, v in os.environ.items() if not k.startswith(("SOAPCAP_", "RELAY_"))}
            env |= {"PATH": f"{scratch / 'bin'}:{env['PATH']}", "RELAY_CALLS": str(calls), "RELAY_NOTARY_PROFILE": "relay-checks-no-such-profile"}
            try:
                run = subprocess.run(["sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", str(ROOT / "notarize.sh"), str(copy)],
                                     cwd=scratch, capture_output=True, text=True, env=env, timeout=60)
            except subprocess.TimeoutExpired:
                found.append(f"notarize.sh doesn't end on a {what} app")
                continue
            said, sent = " ".join((run.stdout + run.stderr).split()), "notarytool submit" in calls.read_text()
            if what == "plain" and (run.returncode or not sent):
                found.append(f"notarize.sh doesn't send a plain app to Apple, with everything it calls stood in for: {said[-200:]}")
            if what == "trial":
                if sent or not run.returncode:
                    found.append("notarize.sh sends an app with made-up sessions in it to Apple")
                elif not re.search(r"test|session|trial|made-up", said.replace(str(scratch), ""), re.I):
                    found.append(f"notarize.sh doesn't say why it refuses a trial build: “{said[-200:]}”")
                if not copy.is_dir():
                    found.append("notarize.sh removes the trial build it was given")
    return found


def build_ways():
    """Builds the app each way, and leaves the plain one in place. An error,
    or None."""
    ways = [("trial", "1"), ("off", "0"), ("plain", None)]
    shutil.rmtree(COPY / "trial", ignore_errors=True)
    (COPY / "trial").mkdir()
    for way, value in ways:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("SOAPCAP_", "RELAY_"))}
        if value:
            env["RELAY_TEST_SESSIONS"] = value
        run = subprocess.run(["./build.sh"], cwd=COPY, capture_output=True, text=True, env=env)
        if run.returncode:
            said = [l for l in (run.stdout + run.stderr).splitlines() if "error" in l.lower()] or (run.stdout + run.stderr).splitlines()[-3:]
            return f"{'RELAY_TEST_SESSIONS=' + value + ' ' if value else ''}./build.sh fails in a clean copy: " + " / ".join(said[:3])[:400]
        if way == "trial" and (COPY / APP).is_dir():
            subprocess.run(["cp", "-Rc", str(COPY / APP), str(TRIAL)], check=True)
        if way == "off":
            (COPY / "trial/off.json").write_text(json.dumps(held(COPY / APP)))
    return None


def problems():
    """{ID: problems}, or a failure to build under every ID."""
    # Not worth minutes of building llama.cpp: it fails as it is.
    if helpers := b2_script_adds_no_helper():
        return {i: [f"not built: build.sh still adds a helper program ({helpers[0]})"] for i in ("B2", "A1", "G5", "H2")}
    print_of, done = copy(), COPY / "build/fingerprint"
    if not (done.is_file() and done.read_text() == print_of):
        shutil.rmtree(COPY / "build", ignore_errors=True)
        if failure := build_ways():
            return {i: [failure] for i in ("B2", "A1", "G5", "H2")}
        done.write_text(print_of)

    found = {"B2": [], "A1": [], "G5": [], "H2": []}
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
    if info.get("CFBundleShortVersionString") != (version := read("VERSION").strip()):
        found["G5"].append(f"the app says it is {info.get('CFBundleShortVersionString')}, and VERSION {version}")
    if not TRIAL.is_dir():
        found["H2"].append("RELAY_TEST_SESSIONS=1 ./build.sh makes no app")
    else:
        found["H2"] += trial_problems(app, TRIAL, json.loads((COPY / "trial/off.json").read_text())) + notarize_problems(app, TRIAL)
    return found


if __name__ == "__main__":
    print(problems())
