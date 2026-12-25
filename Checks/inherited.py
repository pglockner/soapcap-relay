"""B3: Soapcap's own tests, function by function, against the commit this
repository started from.

A test that is gone or says something else is listed in REMOVED_TESTS.md, as
  - `ClassTests.testName`: why
A whole class may be listed as `ClassTests` when nothing it tests is left.
In the bundles that test recording, transcribing and de-identifying nothing
may be gone; what changed there is listed too.
"""
import re
import subprocess

from swift_text import ROOT

BASE = "a7cc2a2"
KEPT = ("SoapcapCaptureTests", "SoapcapDeidentifyTests", "SoapcapPIITests")
LIST = "REMOVED_TESTS.md"


def functions(text, bundle):
    """{Class.function: its text, but for names, comments and spacing}."""
    found, owner = {}, "top"
    text = re.sub(r"(?m)^\s*//.*$", "", text)
    starts = list(re.finditer(r"(?m)^([ \t]*)[^\n/\"]*?\b(?:func\s+(\w+)|((?:final\s+)?(?:class|struct|enum|actor|extension))\s+(\w+))", text))
    for i, start in enumerate(starts):
        if start.group(4):
            if not start.group(1) or owner == "top":
                owner = start.group(4)
            continue
        end = starts[i + 1].start() if i + 1 < len(starts) else len(text)
        body = re.sub(r"[Ss]oapcap[ -]?[Rr]elay", "soapcap", text[start.start():end])
        found[f"{owner}.{start.group(2)}"] = (bundle, re.sub(r"\s+", "", body).rstrip("}").lower())
    return found


def before():
    names = subprocess.run(["git", "ls-tree", "-r", "--name-only", BASE, "Tests"], cwd=ROOT, capture_output=True, text=True).stdout.split()
    names = [n for n in names if n.endswith(".swift")]
    batch = subprocess.run(["git", "cat-file", "--batch"], cwd=ROOT, capture_output=True, input="".join(f"{BASE}:{n}\n" for n in names).encode()).stdout
    all_of, at = {}, 0
    for name in names:
        end = batch.index(b"\n", at)
        size = int(batch[at:end].split()[2])
        all_of |= functions(batch[end + 1:end + 1 + size].decode(), name.split("/")[1])
        at = end + 2 + size
    return all_of


def now():
    all_of = {}
    for path in (ROOT / "Tests").rglob("*.swift"):
        bundle = path.relative_to(ROOT / "Tests").parts[0]
        if bundle != "RelayTests":
            all_of |= functions(path.read_text(), bundle)
    return all_of


def problems():
    """What is wrong, and a line on what is listed."""
    listed = {}
    if (ROOT / LIST).is_file():
        for name, why in re.findall(r"(?m)^\s*[-*]\s*`([\w.]+)`\s*[:—–-]\s*(.+)$", (ROOT / LIST).read_text()):
            listed[name] = why
    was, here, found, used = before(), now(), [], []
    for name, (bundle, text) in was.items():
        state = "gone" if name not in here else "changed" if here[name][1] != text else None
        if not state:
            continue
        is_test = name.split(".")[1].startswith("test")
        if state == "gone" and bundle in KEPT and is_test:
            found.append(f"{bundle} {name} is gone; recording, transcribing and de-identifying keep every test")
            continue
        entry = name if name in listed else name.split(".")[0] if name.split(".")[0] in listed else None
        # A helper that went with its tests needs no line of its own.
        if entry is None and (is_test or (state == "changed" and bundle in KEPT)):
            found.append(f"{bundle} {name} is {state} and isn't listed in {LIST}")
        elif entry and len(listed[entry].split()) < 3:
            found.append(f"{LIST}: {entry} has no reason")
        elif entry and is_test:
            used.append((bundle, name, state))
    kept = [f"{n} {s}" for b, n, s in used if b in KEPT]
    note = f"{len(used)} tests listed in {LIST}, to be read by hand" + (f", of them in recording, transcribing or de-identifying: {', '.join(kept)}" if kept else "") if used else ""
    return found, note


if __name__ == "__main__":
    found, note = problems()
    print("\n".join(found) or "pass", note, len(before()), "functions")
