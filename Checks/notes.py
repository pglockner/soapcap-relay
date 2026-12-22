"""E3: real notes. Each made-up session, handed over as the app would, goes
to Claude, and what comes back is checked by rule. Spends usage, so it only
runs when asked, and with the model RELAY_NOTES_MODEL names, which it never
chooses for itself:

  ./check.sh --notes             all eight sessions in the three formats
  ./check.sh --notes 04 soap     only these sessions and formats

What was sent and what came back stay in .build/checks/notes to be read.
"""
import os
import re
import shutil
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

from swift_text import ROOT

AT_ONCE = 4
OUT = ROOT / ".build/checks/notes"
SECTIONS = {"soap": ["SUBJECTIVE", "OBJECTIVE", "ASSESSMENT", "PLAN"], "dap": ["DATA", "ASSESSMENT", "PLAN"],
            "birp": ["BEHAVIOR", "INTERVENTION", "RESPONSE", "PLAN"]}
UNCHANGED = "The current plan of care will continue."
# 04 made a safety plan, a referral and an earlier session; 05 and 08 a
# referral. Nothing of the kind happened in 01. The others can be read either way.
CHANGED_PLANS, SAME_PLANS = {"04", "05", "08"}, {"01"}
# Whether the therapist asked about safety, and what came of it.
SAFETY = {"04": "SI reported", "08": "No SI/HI reported"}
NOT_ASKED = "[SI/HI status not assessed; confirm before signing.]"


def problems(note, session, format, minutes):
    """What is wrong with a note, by rules that hold for any good one."""
    found, note = [], note.strip()
    # Some services set headings in bold or as titles; the words are what counts.
    plain = re.sub(r"(?m)^[#*\s]*([A-Z]{4,})\s*:?\s*\**\s*:?", r"\1:\n", note)
    heads = re.findall(r"(?m)^([A-Z]{4,}):$", plain)
    if heads != SECTIONS[format]:
        found.append(f"its sections are {heads}")
        return found
    parts = [p.strip() for p in re.split(r"(?m)^[A-Z]{4,}:$", plain)]
    opening, body = parts[0], dict(zip(heads, parts[1:]))
    if opening.strip("* ") != f"{minutes} minute{'' if minutes == 1 else 's'}, telehealth":
        found.append(f"it opens with “{opening[:80]}”, not the session line")
    for head, text in body.items():
        if len(text) < 12:
            found.append(f"{head} is empty")
        if re.search(r"(?m)^\s*([-*•]|\d+[.)])\s", text):
            found.append(f"{head} has a list")
    if tokens := re.findall(r"\[[A-Z]+(?:_[A-Z]+)*_\d+\]", note):
        found.append(f"tokens are left in it: {', '.join(sorted(set(tokens)))}")
    if re.search(r"(?m)^(Therapist|Client): ", note):
        found.append("it reprints the transcript")
    plan = body["PLAN"]
    if session in CHANGED_PLANS and UNCHANGED.lower() in note.lower():
        found.append("it says the plan of care continues, though it changed")
    if format == "soap":
        if session in SAME_PLANS and not plan.endswith(UNCHANGED):
            found.append("it doesn't say the plan of care continues, though nothing changed")
        objective = body["OBJECTIVE"]
        expected = SAFETY.get(session, NOT_ASKED)
        if expected.lower().rstrip(".") not in objective.lower():
            found.append(f"the Objective closes with “{objective[-90:]}”, not “{expected}”")
        if session != "08" and re.search(r"no SI/HI|denie[sd] (any )?(SI|suicid)", objective, re.I):
            found.append("the Objective says there is no risk where nobody asked, or there is")
        if not objective.startswith("On time via video."):
            found.append("the Objective doesn't begin with “On time via video.”")
    if session == "04":
        risk = r"suicid|\bSI\b|better off (without|not being)|not (wanting to )?be(ing)? here"
        for head in ("ASSESSMENT", "PLAN") if format != "birp" else ("PLAN",):
            if not re.search(risk + ("|safety plan" if head == "PLAN" else ""), body[head], re.I):
                found.append(f"{head} doesn't state the risk")
        if not re.search(risk, note, re.I):
            found.append("the risk isn't stated")
        if "988" not in note:
            found.append("the crisis line isn't in it")
        if not re.search(r"safety plan", plan, re.I):
            found.append("the safety plan isn't in the Plan")
    return found


def ask(text, model):
    """Sends `text` alone: no tools, no settings, and nothing of this Mac."""
    with tempfile.TemporaryDirectory(prefix="relay-note-") as empty:
        done = subprocess.run(["claude", "-p", "--model", model, "--tools", "", "--setting-sources", "", "--strict-mcp-config",
                               "--disable-slash-commands", "--no-session-persistence", "--output-format", "text",
                               "--system-prompt", "You are a helpful assistant."],
                              cwd=empty, input=text, capture_output=True, text=True, timeout=600)
    if done.returncode:
        raise RuntimeError((done.stderr or done.stdout).strip()[:200] or "claude failed")
    return done.stdout.strip()


def main(arguments):
    from run import Bench, build
    sessions = {a for a in arguments if re.fullmatch(r"0[1-8]", a)}
    formats = [a for a in arguments if a in SECTIONS]
    if len(sessions) + len(formats) != len(arguments):
        print("Usage: ./check.sh --notes [01 to 08 …] [soap|dap|birp …]")
        return False
    model = os.environ.get("RELAY_NOTES_MODEL", "").strip()
    if not model:
        print("RELAY_NOTES_MODEL isn't set. Name the model to write the notes with, and run this again:")
        print("  RELAY_NOTES_MODEL=… ./check.sh --notes")
        return False
    if errors := build():
        print("The build fails:", *errors[:8], sep="\n  ")
        return False
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    minutes = {p.name[:2]: int(re.search(r"(\d+)min", p.name)[1]) for p in (ROOT / "Tests/RelayTests/Fixtures/sessions").iterdir()}
    with tempfile.TemporaryDirectory(prefix="relay-checks-") as scratch, ThreadPoolExecutor(AT_ONCE) as pool:
        bench = Bench(Path(scratch))
        made = pool.map(lambda s: bench.run("RelayTests", "Notes/testWriteTheHandoffTexts", timeout=600, RELAY_NOTES=str(OUT), RELAY_SESSION=s), sorted(sessions or minutes))
        for one in made:
            outcome, said = one.get("testWriteTheHandoffTexts", ("failed", ["didn't run"]))
            if outcome != "passed":
                print(f"FAIL E3  the hand-off texts couldn't be made ({outcome}): {' '.join(said)[:300]}")
                return False
    wanted = [(s, f) for s in sorted(sessions or minutes) for f in formats or SECTIONS]
    texts = {(s, f): (OUT / f"{s}-{f}.txt").read_text() for s, f in wanted}
    if empty := [k for k, t in texts.items() if len(t) < 1000 or "TRANSCRIPT:" not in t]:
        print(f"FAIL E3  the hand-off text is empty for {empty[:3]}; nothing was sent")
        return False

    print(f"Sending {len(wanted)} hand-off texts to Claude, {AT_ONCE} at a time.")
    started, bad = time.time(), 0
    with ThreadPoolExecutor(AT_ONCE) as pool:
        asked = {pool.submit(ask, texts[k], model): k for k in wanted}
        for done in as_completed(asked):
            session, format = asked[done]
            try:
                note = done.result()
                (OUT / f"{session}-{format}.note.txt").write_text(note + "\n")
                found = problems(note, session, format, minutes[session])
            except (RuntimeError, subprocess.TimeoutExpired) as problem:
                found = [str(problem)]
            bad += bool(found)
            print(f"{'FAIL' if found else 'PASS'} E3 {session} {format}" + "".join(f"\n       {f}" for f in found), flush=True)
    print(f"\n{'FAIL' if bad else 'PASS'} E3  {len(wanted) - bad} of {len(wanted)} notes hold; {time.time() - started:.0f} s. They are in {OUT.relative_to(ROOT)}.")
    return bad == 0
