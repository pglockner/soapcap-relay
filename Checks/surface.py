"""C1: what the built modules let the rest of the app do with a transcript.

Read from the compiler's own list of a module's public symbols, so it holds
however the source is written: a DeidentifiedTranscript comes only from
de-identifying, from a Removal that was given one, or from a file in which one
was sealed, and the hand-off text only from a DeidentifiedTranscript.
"""
import json
import re
import subprocess
import tempfile
from pathlib import Path

from swift_text import ROOT

SOURCES = {"Deidentifier.transcript(_:)", "Removal.transcript", "SealedFiles.Opened.transcript"}


def symbols(module):
    sdk = subprocess.run(["xcrun", "--show-sdk-path"], capture_output=True, text=True).stdout.strip()
    with tempfile.TemporaryDirectory() as out:
        run = subprocess.run(["xcrun", "swift-symbolgraph-extract", "-module-name", module, "-I", str(ROOT / ".build/debug"),
                              "-target", "arm64-apple-macosx26.0", "-sdk", sdk, "-output-dir", out, "-minimum-access-level", "public"],
                             capture_output=True, text=True)
        file = Path(out) / f"{module}.symbols.json"
        if not file.is_file():
            raise RuntimeError(f"can't read {module}'s symbols: {run.stderr.strip()[:200]}")
        return json.loads(file.read_text())


def can_be_set(module, name):
    """Whether code outside `module` may set Owner.property, tried on the
    compiler: its list says "get set" of some that only the module may set."""
    owner, member = name.rsplit(".", 1)
    with tempfile.TemporaryDirectory() as out:
        probe = Path(out) / "probe.swift"
        probe.write_text(f"import {module}\nfunc probe(_ x: inout {owner}, _ y: {owner}) {{ x.{member} = y.{member} }}\n")
        run = subprocess.run(["xcrun", "swiftc", "-typecheck", "-I", str(ROOT / ".build/debug"), "-target", "arm64-apple-macosx26.0", str(probe)],
                             capture_output=True, text=True)
    if run.returncode and "setter is inaccessible" not in run.stderr and "get-only" not in run.stderr and "is a 'let' constant" not in run.stderr:
        raise RuntimeError(f"can't tell whether {name} can be set: {run.stderr.strip()[:200]}")
    return run.returncode == 0


def problems():
    found = []
    graph = symbols("SoapcapDeidentify")
    for s in graph["symbols"]:
        name, kind = ".".join(s["pathComponents"]), s["kind"]["identifier"]
        text = "".join(f["spelling"] for f in s.get("declarationFragments", []))
        result = text.rsplit("->", 1)[1] if "->" in text else text.split(":", 1)[1] if kind.endswith("property") and ":" in text else ""
        if name.startswith("DeidentifiedTranscript.") and kind == "swift.init":
            found.append(f"anything can make a DeidentifiedTranscript: {text}")
        elif "DeidentifiedTranscript" in result and "DeidentifiedTranscript." not in result and name not in SOURCES:
            found.append(f"{name} is another place a DeidentifiedTranscript comes from")
        if (name.startswith("DeidentifiedTranscript.") or name == "Removal.transcript") and re.search(r"\bvar\b", text) and "static" not in text and can_be_set("SoapcapDeidentify", name):
            found.append(f"{name} can be changed from outside: {text}")
        if name.startswith("DeidentifiedTranscript.") and kind == "swift.method" and "mutating" in text:
            found.append(f"{name} changes a DeidentifiedTranscript")
        if name.startswith("SealedFiles.Opened.") and kind == "swift.init":
            found.append(f"anything can pass for a file that was opened: {text}")
        if name == "SealedFiles.Opened.transcript" and re.search(r"\bvar\b", text) and can_be_set("SoapcapDeidentify", name):
            found.append(f"{name} can be changed from outside: {text}")
        # What is sealed is a de-identified transcript, and the words come from nowhere else.
        if name.startswith("SealedFiles.") and kind == "swift.method" and re.search(r"\b(save|seal|write|add|keep)\w*\(", text) and (
                "DeidentifiedTranscript" not in text or re.search(r":\s*(String|Substring|Data|LabeledText)\b", text)):
            found.append(f"something not de-identified can be sealed: {text}")
        if name.startswith("Removal.") and kind == "swift.init" and s["pathComponents"][1].startswith("init") and "DeidentifiedTranscript" not in text:
            found.append(f"a Removal is made from something else: {text}")
    names = {s["identifier"]["precise"]: ".".join(s["pathComponents"]) for s in graph["symbols"]}
    for r in graph["relationships"]:
        if names.get(r["source"], "").startswith("DeidentifiedTranscript") and r["kind"] == "conformsTo" and re.search(r"Decodable|ExpressibleBy|RawRepresentable", r.get("targetFallback", "")):
            found.append(f"a DeidentifiedTranscript can be made as {r['targetFallback']}")

    made = 0
    for s in symbols("SoapcapNote")["symbols"]:
        name, kind = ".".join(s["pathComponents"]), s["kind"]["identifier"]
        text = "".join(f["spelling"] for f in s.get("declarationFragments", []))
        if name.startswith("HandoffText.") and kind == "swift.init":
            made += 1
            if "DeidentifiedTranscript" not in text or re.search(r"\b(String|Substring|LabeledText)\b", text):
                found.append(f"a hand-off text is made from something not de-identified: {text}")
        if name.startswith("HandoffText.") and re.search(r"\bvar\b", text) and "static" not in text and can_be_set("SoapcapNote", name):
            found.append(f"{name} can be changed: {text}")
    return found or ([] if made else ["HandoffText has no init"])


if __name__ == "__main__":
    print("\n".join(problems()) or "pass")
