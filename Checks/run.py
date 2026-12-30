"""Runs the checks and prints a line for each requirement. See check.sh."""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import bundle
import inherited
import source
import surface
from swift_text import ROOT

TAG = "checks-v20"
GUARDED = ("check.sh", "Checks", "Tests/RelayTests")
REQUIREMENTS = {
    "A1": "its own name, ID, settings and folder", "A2": "Soapcap's own things are left alone", "A3": "never called plain Soapcap",
    "B1": "no note engine left", "B2": "a clean copy builds, with no helper program", "B3": "Soapcap's tests still pass",
    "C1": "only de-identified text can be handed off", "C2": "de-identifying always runs", "C3": "a model that fails loses nothing",
    "C4": "the model is part of setup", "C5": "removing what the model missed", "C6": "speaker labels from a list",
    "C7": "role words stay", "C8": "no names found is said", "C9": "whole names and their plurals go",
    "C10": "a sign the model doesn't know hides no names",
    "D1": "shown, copied and saved are one text", "D2": "instructions, session line, transcript", "D3": "a silent side is said",
    "D4": "the copy is private", "D5": "the clipboard is cleared", "D6": "the service is opened", "D7": "the BAA question",
    "D8": "save as text", "D9": "leaving asks first",
    "E1": "Soapcap's prompts, but for two rules", "E2": "the Objective's rules", "E3": "complete notes from real sessions",
    "F1": "nothing is sent", "F2": "nothing readable is written", "F3": "the wording is true",
    "G1": "the screens match the mockup", "G2": "names for VoiceOver", "G3": "an hour-long session is quick", "G4": "help and README describe Relay",
    "G5": "one version, and a beta below 1.0",
    "H1": "one window that can be closed and brought back", "H2": "made-up sessions, in a trial build only",
    "I1": "the next session starts right away", "I2": "what is kept, and what never is", "I3": "seven days, and no longer",
    "I4": "fifteen, but none still waiting", "I5": "a day after its hand-off, if chosen", "I6": "names not removed: in memory only",
    "I7": "storage that fails loses nothing silently", "I8": "none open during a recording", "I9": "left out of backups",
    "I10": "the model leaves memory", "I11": "tags stay in Relay", "I12": "uninstalling deletes the key first",
    "I13": "the checks reach nothing real", "I14": "one copy at a time",
}
# What a pass leaves for a person.
STILL = {"B3": "", "C5": "look at the pictures too", "D6": "try it by hand too", "D7": "look at the pictures too",
         "F3": "read the text by hand too", "G1": "the steps' names only; look at the pictures: ./check.sh --pictures DIR", "G4": "read them by hand too", "H1": "try it by hand too",
         "I1": "try it on a real call too", "I9": "the key is tried by hand", "I10": "how much memory is measured by hand", "I14": "try it with two real copies too"}
WORKERS = max(4, (os.cpu_count() or 8) - 2)
SOAPCAP = Path.home() / "Library/Application Support/Soapcap"
RELAY = Path.home() / "Library/Application Support/Soapcap Relay"


def listing(folder):
    return sorted((str(p.relative_to(folder)), p.stat().st_size, p.stat().st_mtime) for p in folder.rglob("*")) if folder.is_dir() else None


def relay_tests():
    """Every check written in Swift, as (requirement, Class/test)."""
    found = []
    for path in sorted((ROOT / "Tests/RelayTests").glob("*.swift")):
        owner = None
        for name, test in re.findall(r"class (\w+): XCTestCase|func (test[A-I]\d+_\w+)\(", path.read_text()):
            owner = name or owner
            if test:
                found.append((test[4:].split("_")[0], f"{owner}/{test}"))
    return found


def inherited_tests():
    """{(bundle, class): the tests written in it}."""
    found = {}
    for path in sorted((ROOT / "Tests").rglob("*.swift")):
        suite, owner = path.relative_to(ROOT / "Tests").parts[0], None
        if suite == "RelayTests":
            continue
        for name, test in re.findall(r"class (\w+): XCTestCase|func (test\w*)\(", path.read_text()):
            owner = name or owner
            if test and owner:
                found.setdefault((suite, owner), []).append(test)
    return found


class Bench:
    """Runs built tests, each lot in a process of its own: one that crashes
    takes no other with it, and they don't wait for each other."""

    def __init__(self, scratch):
        # Foundation is told this is the home folder, so what a test leaves
        # there is seen, and Soapcap's real folder is out of reach.
        self.home = scratch / "home"
        theirs = self.home / "Library/Application Support/Soapcap"
        for name in ("deidentify-model/weights.safetensors", "note-models/a.gguf"):
            (theirs / name).parent.mkdir(parents=True, exist_ok=True)
            (theirs / name).write_text("Soapcap's own")
        (self.home / "Library/Preferences").mkdir(parents=True)
        (self.home / "Library/Preferences/com.jukenzie.soapcap.plist").write_text("Soapcap's own")
        self.theirs = self.snapshot()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("SOAPCAP_", "RELAY_"))}
        self.env["CFFIXED_USER_HOME"] = str(self.home)
        # The keychain goes by HOME: here it finds no login keychain at all.
        self.env["HOME"] = str(self.home)
        model = os.environ.get("SOAPCAP_DEIDENTIFY_MODEL") or str(SOAPCAP / "deidentify-model")
        # Read only. The rest of Soapcap's tests are about its own folder.
        self.model = {"SOAPCAP_DEIDENTIFY_MODEL": model} if Path(model).is_dir() else {}

    def snapshot(self):
        return {str(p.relative_to(self.home)): p.read_bytes() for p in self.home.rglob("*") if p.is_file() and re.search(r"/(Soapcap/|com\.jukenzie\.soapcap\.plist)", str(p))}

    def run(self, suite, only, timeout=90, **env):
        """{test: (outcome, first message)} for one class or test."""
        command = ["xcrun", "xctest", "-XCTest", f"{suite}.{only}", str(ROOT / f".build/debug/{suite}.xctest")]
        if suite in ("RelayTests", "SoapcapPIITests"):
            env |= self.model
        try:
            done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, errors="replace", env=self.env | env, timeout=timeout)
            said, ending = done.stdout + done.stderr, "crashed" if done.returncode < 0 else ""
        except subprocess.TimeoutExpired as late:
            said, ending = (late.stdout or b"").decode(errors="replace") + (late.stderr or b"").decode(errors="replace"), f"still running after {timeout} s"
        results, messages = {}, {}
        for test, message in re.findall(r"error: -\[\S+ (\w+)\] : (.*)", said):
            messages.setdefault(test, []).append(re.sub(r"^(XCTAssert\w+ failed: |failed - |XCTAssert\w+ failed - )", "", message))
        for test, outcome in re.findall(r"Test Case '-\[\S+ (\w+)\]' (passed|failed|skipped)", said):
            results[test] = (outcome, messages.get(test, []))
        for test in re.findall(r"Test Case '-\[\S+ (\w+)\]' started", said):
            crash = next((l for l in said.splitlines() if "Fatal error" in l), "")
            results.setdefault(test, ("failed", messages.get(test, []) + [" ".join(x for x in (ending or "didn't finish", crash[-200:]) if x)]))
        return results


def build():
    """Builds the app and every test; the errors when it can't."""
    done = subprocess.run(["swift", "build", "--build-tests"], cwd=ROOT, capture_output=True, text=True, errors="replace")
    if done.returncode == 0:
        return []
    said = re.sub(r"\x1b\[[\d;]*m", "", done.stdout + done.stderr).replace(str(ROOT) + "/", "")
    # The compiler's own words, and only without them the build's.
    for rule in (r"^\S.*:\d+:\d+: error:", r"\berror:"):
        if errors := list(dict.fromkeys(l for l in said.splitlines() if re.search(rule, l))):
            return errors
    return said.splitlines()[-5:]


def changed_checks():
    if subprocess.run(["git", "rev-parse", "-q", "--verify", f"refs/tags/{TAG}"], cwd=ROOT, capture_output=True).returncode:
        return None
    changed = source.git("diff", "--name-only", TAG, "--", *GUARDED).split("\n") + source.git("ls-files", "-o", "--exclude-standard", "--", *GUARDED).split("\n")
    return [c for c in changed if c]


def check(wanted, details, scratch):
    fails, passes, skips, notes = {i: [] for i in wanted}, {i: 0 for i in wanted}, {i: [] for i in wanted}, {}

    def note(identifier, problems):
        if identifier in fails:
            fails[identifier] += problems
            passes[identifier] += not problems

    real_before, relays_before = listing(SOAPCAP), listing(RELAY)
    tests = [(i, t) for i, t in relay_tests() if i in wanted]
    needs_build = bool(tests) or bool({"B3", "C1"} & set(wanted))
    with ThreadPoolExecutor(WORKERS) as pool, ThreadPoolExecutor(3) as side:
        app = side.submit(bundle.problems) if {"A1", "B2", "G5", "H2"} & set(wanted) else None
        built = side.submit(build) if needs_build else None
        for identifier, checks in source.CHECKS.items():
            if identifier in wanted:
                for one in checks:
                    note(identifier, one())
        if "B3" in wanted:
            found, notes["B3"] = inherited.problems()
            note("B3", found)

        errors = built.result() if built else []
        if errors:
            print("The build fails, so nothing that needs it could run:")
            print("\n".join(f"  {e[:300]}" for e in errors[: 40 if details else 8]) + "\n")
            for identifier in {i for i, _ in tests} | ({"B3", "C1"} & set(wanted)):
                fails[identifier].append("the build fails")
        elif needs_build:
            bench = Bench(scratch)
            # One of H2's reads its sessions from the trial build, so they wait for that, behind the others.
            trial = lambda t: app.result() and bench.run("RelayTests", t, RELAY_TRIAL=str(bundle.TRIAL))
            runs = {t: pool.submit(trial, t) if i == "H2" else pool.submit(bench.run, "RelayTests", t) for i, t in sorted(tests, key=lambda t: t[0] == "H2")}
            older = inherited_tests() if "B3" in wanted else {}
            theirs = {key: pool.submit(bench.run, *key) for key in older}
            if "C1" in wanted:
                try:
                    note("C1", surface.problems())
                except (RuntimeError, OSError) as problem:
                    note("C1", [str(problem)])
            for identifier, test in sorted(tests, key=lambda t: t[0] == "G3"):
                name = test.split("/")[1]
                outcome, said = runs[test].result().get(name, ("failed", ["didn't run"]))
                if outcome == "failed" and identifier == "G3":
                    # It measures time, and had the others beside it: once more, alone.
                    outcome, said = bench.run("RelayTests", test).get(name, (outcome, said))
                if outcome == "skipped":
                    skips[identifier].append(name)
                else:
                    note(identifier, [f"{name.split('_', 1)[-1]}: {m}" for m in said or ["failed"]] if outcome == "failed" else [])
            ran = missed = 0
            for (suite, owner), names in older.items():
                results = theirs[suite, owner].result()
                for name in names:
                    outcome, said = results.get(name, ("failed", ["didn't run"]))
                    ran, missed = ran + 1, missed + (outcome == "skipped")
                    if outcome == "failed":
                        note("B3", [f"{suite} {owner}.{name}: {(said or ['failed'])[0]}"])
            if "B3" in wanted:
                notes["B3"] = "; ".join(x for x in (f"{ran - missed} ran, {missed} skip themselves here", notes["B3"]) if x)
            if "A2" in wanted:
                note("A2", [] if bench.snapshot() == bench.theirs else ["a test changed the stand-in Soapcap folder or settings"])
        if app:
            for identifier, problems in app.result().items():
                note(identifier, problems)
    if "A2" in wanted:
        note("A2", [] if listing(SOAPCAP) == real_before else [f"{SOAPCAP} changed while the checks ran"])
    if "I13" in wanted:
        note("I13", [] if listing(RELAY) == relays_before else [f"{RELAY} changed while the checks ran (is Relay open?)"])
    return fails, passes, skips, notes


def report(wanted, details, results):
    fails, passes, skips, notes = results
    counts = {"PASS": 0, "FAIL": 0, "SKIP": 0}
    for i in wanted:
        said = " ".join(notes.get(i, "").split())
        # One crash keeps the rest of its class from running: what crashed comes first.
        fails[i].sort(key=lambda problem: problem.endswith("didn't run"))
        if fails[i]:
            outcome, reason = "FAIL", f"{len(fails[i])} problems: {fails[i][0]}" if len(fails[i]) > 1 else fails[i][0]
        elif skips[i] and i != "B3":
            outcome, reason = "SKIP", f"{', '.join(skips[i])} can't run here (is the de-identification model installed?)"
        elif i == "E3":
            outcome, reason = "SKIP", "spends usage: ./check.sh --notes"
        elif not passes[i]:
            outcome, reason = "FAIL", "nothing checked it"
        else:
            outcome, reason = "PASS", "; ".join(x for x in (said, STILL.get(i, "")) if x)
        counts[outcome] += 1
        flat = " ".join(reason.split())
        print(f"{outcome} {i}  {REQUIREMENTS[i]}" + (f" | {flat if details else flat[:200]}" if flat else ""))
        if details:
            for problem in fails[i]:
                print(f"         {problem[:600]}")
    print(f"\n{counts['PASS']} pass, {counts['FAIL']} fail, {counts['SKIP']} skipped")
    return counts["FAIL"] == 0


def pictures(folder):
    folder = Path(folder).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    if errors := build():
        print("The build fails:", *errors[:8], sep="\n  ")
        return False
    shares = 6
    with tempfile.TemporaryDirectory(prefix="relay-checks-") as scratch, ThreadPoolExecutor(shares) as pool:
        bench = Bench(Path(scratch))
        runs = list(pool.map(lambda i: bench.run("RelayTests", "Pictures/testDrawEveryState", timeout=600, RELAY_PICTURES=str(folder), RELAY_SHARE=f"{i}/{shares}"), range(shares)))
    outcomes = [run.get("testDrawEveryState", ("failed", ["didn't run"])) for run in runs]
    for outcome, said in outcomes:
        if outcome != "passed":
            print(f"{outcome}:", *said, sep="\n  ")
    print(f"{len(list(folder.glob('*.png')))} pictures in {folder}")
    return all(outcome == "passed" for outcome, _ in outcomes)


def main():
    arguments, details = [a for a in sys.argv[1:] if a != "--details"], "--details" in sys.argv
    if arguments[:1] == ["--notes"]:
        import notes
        return notes.main(arguments[1:])
    if arguments[:1] == ["--pictures"] and len(arguments) == 2:
        return pictures(arguments[1])
    wanted = [a.upper() for a in arguments] or list(REQUIREMENTS)
    if unknown := [w for w in wanted if w not in REQUIREMENTS]:
        print(f"No requirement {', '.join(unknown)}. There are: {' '.join(REQUIREMENTS)}, and --notes, --pictures DIR, --details.")
        return False
    started = time.time()
    with tempfile.TemporaryDirectory(prefix="relay-checks-") as scratch:
        good = report(wanted, details, check(wanted, details, Path(scratch)))
    changed = changed_checks()
    if changed is None:
        print(f"There is no tag {TAG} to compare these checks with.")
    elif changed:
        good = False
        print(f"THE CHECKS THEMSELVES DIFFER FROM {TAG}: {', '.join(changed)}")
    print(f"{time.time() - started:.0f} s")
    return good


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
