"""The checks that read the source, the help and the build script.

Each returns the problems it found, as lines a person can act on; an empty
list is a pass. They are listed in CHECKS at the end, by requirement ID.
"""
import json
import re
import subprocess
from functools import lru_cache
from itertools import zip_longest
from pathlib import Path

from swift_text import ROOT, app_folders, split, swift, where

HELP = "Sources/SoapcapUI/Resources/Help/help.md"
BASE = "a7cc2a2"  # The Soapcap commit this repository started from (b0f1f51 there).


def read(path):
    path = ROOT / path
    return path.read_text(errors="replace") if path.is_file() else ""


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True).stdout


@lru_cache
def app_source():
    """(path, code without comments and strings, strings) of the app's Swift files."""
    return [(path, *split(path.read_text())) for path in swift(*app_folders())]


@lru_cache
def tracked():
    """Every text file that is, or is about to be, in the repository, apart
    from the history, the tests and these checks."""
    names = git("ls-files", "-co", "--exclude-standard").splitlines()
    skip = ("Checks/", "Tests/", "CHANGELOG.md", "check.sh", "REMOVED_TESTS.md", "Package.resolved")
    kinds = (".swift", ".md", ".sh", ".json", ".yml", ".plist", ".svg", ".txt", ".entitlements")
    return [ROOT / n for n in names if not n.startswith(skip) and n.endswith(kinds) and (ROOT / n).is_file()]


def grep(pattern, paths, flags=0, message=None):
    found, rule = [], re.compile(pattern, flags)
    for path in paths:
        for number, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
            if match := rule.search(line):
                found.append(f"{where(path, number)}: {message or line.strip()[:110]}" + (f" ({match.group(0)})" if message else ""))
    return found


def in_code(pattern, allowed=(), message="", flags=0):
    """Uses of `pattern` in the app's code, outside the files `allowed` it."""
    found = []
    for path, code, _ in app_source():
        if path.name in allowed:
            continue
        for match in re.finditer(pattern, code, flags):
            found.append(f"{where(path, code.count(chr(10), 0, match.start()) + 1)}: {match.group(0).strip()} {message}".strip())
    return found


def in_strings(pattern, flags=0):
    return [f"{where(path, line)}: “{text.strip()[:110]}”" for path, _, strings in app_source()
            for line, text in strings if re.search(pattern, text, flags)]


def lines_of(path):
    return [(number, line) for number, line in enumerate(read(path).splitlines(), 1)]


# A. Apart from Soapcap

def a1_its_own_id():
    found = grep(r"com\.jukenzie\.soapcap(?!-relay)", tracked(), message="Soapcap's ID")
    script = read("build.sh")
    if "com.jukenzie.soapcap-relay" not in script:
        found.append("build.sh: doesn't give the app the ID com.jukenzie.soapcap-relay")
    if not re.search(r"<key>CFBundleName</key>\s*<string>Soapcap Relay</string>", script):
        found.append("build.sh: doesn't name the app Soapcap Relay")
    if re.search(r"<key>CFBundleExecutable</key>\s*<string>Soapcap</string>", script):
        found.append("build.sh: the program inside is still called Soapcap, so Activity Monitor can't tell the two apart")
    if "Soapcap.app" in script:
        found.append("build.sh: still makes Soapcap.app")
    # Settings, folder and key all go by the ID, so that a trial build shares none of them.
    found += [f"{f}, outside AppIdentity.swift" for f in in_strings(r"com\.jukenzie\.soapcap-relay") if "AppIdentity.swift" not in f]
    found += in_code(r"\.applicationSupportDirectory\b", {"AppIdentity.swift"}, "finds the folder by itself")
    keychain = split(read("Sources/SoapcapUI/LoginKeychain.swift"))[0]
    if not re.search(r"kSecAttrService:\s*\w*(\.bundleID|[sS]ervice)\b", keychain) or "AppIdentity" not in keychain:
        found.append("LoginKeychain.swift: the key isn't kept under the app's own ID")
    return found


def a2_nothing_of_soapcaps():
    found = in_strings(r"(^|/)Soapcap(/|$)")
    found += in_strings(r"\.local/share/soapcap(?!-relay)|Preferences/com\.jukenzie\.soapcap(?!-relay)")
    found += grep(r"removeRetired", [p for p, _, _ in app_source()], message="must go")
    return found


def a3_its_own_name():
    allowed = [re.compile(l) for l in read("Checks/allowed-soapcap.txt").splitlines() if l and not l.startswith("#")]
    plain = re.compile(r"\bSoapcap\b(?! Relay)")

    def bad(line):
        return plain.search(line) and not any(a.search(line) for a in allowed)

    found = [f"{where(path, line)}: “{text.strip()[:100]}”" for path, _, strings in app_source() for line, text in strings if bad(text)]
    found += [f"{HELP}:{n}: {l.strip()[:100]}" for n, l in lines_of(HELP) if bad(l)]
    for path in (ROOT / "Sources/SoapcapUI/Resources/Credits").glob("*.json"):
        found += [f"{where(path, n)}: {l.strip()[:100]}" for n, l in enumerate(path.read_text().splitlines(), 1) if bad(l)]
    found += [f"build.sh:{n}: {l.strip()[:100]}" for n, l in lines_of("build.sh") if "<string>" in l and bad(l)]
    return found


# B. The note engine is gone

def b1_no_note_engine():
    words = (r"llama|gguf|bonsai|gemma|qwen|ollama|cmake|engine\.sh|\.build/engine|EngineBackend|NoteBackend|NoteModel|ModelCatalog"
             r"|MemoryCharts?|MemoryStatus|note[ -]models?|language model on (this|your) Mac")
    # The license texts of packages that stay aren't about this app's engine.
    kept = {"mlx-swift.txt", "openmed.txt", "openmed-model.txt", "swift-transformers.txt"}
    found = grep(words, [p for p in tracked() if p.name not in kept], re.I)
    found += [f"{n} is still here" for n in ("engine.sh", "Sources/NoteProbe") if (ROOT / n).exists()]
    return found


def b2_script_adds_no_helper():
    return grep(r"Helpers|engine\.sh|llama", [ROOT / "build.sh"], message="a helper program")


def b2_starts_no_program():
    found = in_code(r"\bProcess\(\)", {"Uninstall.swift"}, "starts another program")
    others = [text for path, _, strings in app_source() if path.name == "Uninstall.swift"
              for _, text in strings if text.startswith(("/usr/", "/bin/", "/sbin/", "/opt/")) and text != "/usr/bin/tccutil"]
    return found + [f"Uninstall.swift starts {o}" for o in others]


# C. Nothing leaves without de-identifying

def c1_only_deidentified():
    found = in_code(r"\b(ShareLink|NSSharingServicePicker|NSSharingService|NSUserActivity|NSItemProvider|UIActivityViewController)\b", message="is another way out")
    found += in_code(r"\.(draggable|onDrag|copyable|exportsItemProviders|userActivity|focusedSceneValue)\b", message="is another way out")
    found += in_code(r"@testable\s+import", message="gets around what a module keeps to itself")
    found += in_code(r"(class|struct|actor|enum|extension)\s+\w+[^{]*\bPIIDetector\b[^{]*\{", {"OpenMedDetector.swift"}, "is a second detector")
    found += in_code(r"\bunsafeBitCast\b|\bwithUnsafe\w*", {"OpenMedDetector.swift", *(p.name for p in swift("Sources/SoapcapCapture"))}, "gets around the types")
    # Only what the de-identifying module sealed itself can be opened as a transcript.
    found += in_code(r"\b(AES\.GCM|AES\.KeyWrap|ChaChaPoly|SealedBox|HPKE)\b", {"SealedFiles.swift"}, "seals or opens something")
    if not (ROOT / "Sources/SoapcapDeidentify/SealedFiles.swift").is_file():
        found.append("Sources/SoapcapDeidentify/SealedFiles.swift isn't there: sealing belongs in the module that de-identifies")
    # Text put on a clipboard: the hand-off, and a problem report.
    found += in_code(r"\.(setString|writeObjects|setData|declareTypes|setPropertyList)\(", {"SessionModel.swift", "ProblemReport.swift"}, "puts something on a clipboard")
    return found


def c1_report_knows_no_session():
    code = split(read("Sources/SoapcapUI/ProblemReport.swift"))[0]
    return [f"ProblemReport.swift: {m} has no place in a problem report" for m in
            re.findall(r"\b(?:SessionModel|DeidentifiedTranscript|Removal|HandoffText|transcript|handoffText|AppDelegate)\b", code)]


def c3_raw_text_cannot_be_selected():
    """Selected text can be copied, so the transcript, which may not be
    de-identified, can't be."""
    return [f for f in in_code(r"\.textSelection\(\.enabled\)|\bReadingText\(|\bTextEditor\(|\bNSTextView\b", message="lets the transcript be copied") if "/Transcript" in f]


def c5_the_view_takes_clicks():
    """No click can be made off screen, so this only reads that the words are
    wired up: a click passes on whether Shift was held."""
    code = "\n".join(code for _, code, _ in app_source())
    found = []
    clicks = re.findall(r"\.click\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)", code)
    if not clicks:
        found.append("no view calls Removal.click: a word can't be picked")
    elif not any(re.search(r"shift:\s*(?!false\b|true\b)\S", c) for c in clicks) and not (
            any(re.search(r"shift:\s*true", c) for c in clicks) and re.search(r"modifiers\(\.shift\)|\.shift\b", code)):
        found.append("clicks never say whether Shift was held")
    if not re.search(r"\.escape\b|\.cancelAction\b|onExitCommand", code):
        found.append("nothing takes Escape")
    if not re.search(r"scrollTo\(|scrollPosition\(|ScrollPosition\b|scrollRangeToVisible", code):
        found.append("nothing scrolls to a place that is found")
    return found


# D. Hand off

def d8_one_way_to_save():
    code = "\n".join(code for path, code, _ in app_source() if path.name != "SessionModel.swift")
    found = [] if re.search(r"\.save\(to:", code) else ["no view calls SessionModel.save(to:)"]
    if not re.search(r"NSSavePanel|fileExporter|fileImporter", code):
        found.append("nothing asks where to save")
    return found + in_code(r"\bFileDocument\b|\bReferenceFileDocument\b|\.fileExporter\(", message="is a second way to save; save(to:) is the one that is checked")


def d_quit_knows_the_session():
    """The tests hand the delegate its session, and stop at its door: that the
    app does too, and has no other way to end, is read here."""
    app = split(read("Sources/SoapcapUI/App.swift"))[0]
    found = [] if re.search(r"(AppDelegate|delegate)\.session\s*=", app) else [
        "Sources/SoapcapUI/App.swift: AppDelegate.session is never given the session, so Quit can't ask about it or clear the clipboard"]
    return found + in_code(r"(?<![\w.])_?exit\(|\bquick_exit\(|\bforceTerminate\(|\b(enable|disable)SuddenTermination\(", message="ends the app without asking")


# E. The prompts

# The two rules DAP and BIRP have otherwise than Soapcap: its words, and what stands there now.
MEDICATION = ("""  ("a couple of times", "three or four days").
""", """  ("a couple of times", "three or four days").
- About medication, write only what was said. No dose, how often it is
  taken, or decision to continue, stop or change it unless someone in the
  transcript says so.
""")
TOKENS = ("""Never reprint a
  bracketed token itself in your output, and a bracketed token never
  counts as the kind of name or pronoun that lets you drop the "the
  client"/"the therapist" framing above. Two different tokens in the
  same category ([FIRST_NAME_1] vs. [FIRST_NAME_2]) are two different
  people — never conflate them.
""", """Never reprint a
  token itself, not even after a title: "Dr. [LAST_NAME_1]" becomes "the
  prescriber". A bracketed token never counts as the kind of name or
  pronoun that lets you drop the "the client"/"the therapist" framing
  above. Two different tokens in the same category ([FIRST_NAME_1] vs.
  [FIRST_NAME_2]) are two different people — never conflate them.
""")


def e1_soapcaps_but_for_two_rules():
    """The saved prompts against Soapcap's own. That the app hands off the
    saved ones is among the tests in Swift."""
    found = []
    for name in ("dap", "birp"):
        expected = git("show", f"{BASE}:Sources/SoapcapNote/Resources/prompts/{name}.md")
        for rule, (theirs, ours) in (("medication", MEDICATION), ("token", TOKENS)):
            if expected.count(theirs) != 1:
                found.append(f"{name}: no place for the {rule} rule in Soapcap's prompt at {BASE}")
            expected = expected.replace(theirs, ours)
        saved = read(f"Tests/RelayTests/Fixtures/prompts/{name}.md")
        if saved != expected:
            pairs = zip_longest(saved.split("\n"), expected.split("\n"), fillvalue="(ended)")
            number, (a, b) = next((n, p) for n, p in enumerate(pairs, 1) if p[0] != p[1])
            found.append(f"{name}.md:{number}: differs from Soapcap's in more than the two rules: “{a}”, not “{b}”")
    return found


# F. Privacy

def f1_nothing_is_sent():
    downloads = {"ModelInstaller.swift", "Fetcher.swift"}
    found = in_code(r"\b(URLSession|URLRequest|NWConnection|NWListener|NWEndpoint|CFSocket\w*|CFStreamCreate\w*|NSURLConnection|WKWebView|WebSocket\w*|MultipeerConnectivity|CKContainer|NSUbiquitous\w+)\b", downloads, "goes online")
    found += in_code(r"\b(Data|String|NSData|NSString|XMLParser)\(contentsOf:\s*URL\(string", message="reads from the network")
    hosts = {"chatgpt.com", "claude.ai", "huggingface.co", "github.com", "jukenzie.com", "www.apache.org"}
    for path, _, strings in app_source():
        for line, text in strings:
            for scheme, host in re.findall(r"\b(https?|wss?|ftp)://([^/\s\"?#\\]*)", text):
                if scheme != "https" or host not in hosts:
                    found.append(f"{where(path, line)}: {scheme}://{host} is not a place this app goes to")
            for repo in re.findall(r"huggingface\.co/(?!\\)([^/]+)/", text):
                if repo != "OpenMed":
                    found.append(f"{where(path, line)}: downloads from {repo}")
            if re.search(r"(chatgpt\.com|claude\.ai)[^\"]*(\?|#|\\\()", text):
                found.append(f"{where(path, line)}: “{text}” has something added to the address")
    return found


def f2_nothing_readable_is_written():
    downloads = {"ModelInstaller.swift", "Fetcher.swift"}
    writes = (r"\.write\(to(File)?:|\bcreateFile\(|FileHandle\(for(Writing|Updating)|\bfopen\(|\bNSKeyedArchiver\b|\bOutputStream\("
              r"|\bAVAudioRecorder\b|AVAudioFile\(forWriting|\bExtAudioFile\w*|\bAVAssetWriter\b|\bAudioFileCreate\w*|\bAVCaptureAudioFileOutput\b"
              r"|\bNSPersistentContainer\b|\bModelContainer\b|\bsqlite3_\w+|@SceneStorage|\.replaceItem\w*\(")
    found = in_code(writes, downloads | {"SessionModel.swift", "SealedFiles.swift"}, "writes to disk")
    for path, only in (("Sources/SoapcapUI/SessionModel.swift", "save(to:)"), ("Sources/SoapcapDeidentify/SealedFiles.swift", "the one that writes what was sealed")):
        if len(re.findall(writes, split(read(path))[0])) > 1:
            found.append(f"{path}: writes to disk in more places than {only}")
    found += in_code(r"(?<![\w.])(print|debugPrint|dump|NSLog|os_log|syslog)\(|\bLogger\(|\bOSLog\b", message="can put a session in a log")
    return found


def f3_true_wording():
    texts = [("README.md", read("README.md")), (HELP, read(HELP))]
    said = "\n".join(text for _, _, strings in app_source() for _, text in strings)
    found = []
    old = [r"\bno cloud\b", r"nothing (from a session )?(is|gets) sent anywhere\b(?![^.]*\b(until|unless|except)\b)",
           r"(nothing|never|not|n[o']t) (ever )?leaves? (your|the|this) Mac(?![^.]*\b(until|unless|except)\b)",
           r"sessions? stays? on (this|your) Mac(?![^.]*\b(until|unless|except)\b)",
           r"\b(is|are|being|fully|it's) (HIPAA[- ]compliant|anonymous|anonymized)\b",
           r"(note|draft) (is|are) (written|drafted|made) on (this|your) Mac",
           # True until transcripts were kept.
           r"nothing is saved unless", r"text is written only when", r"(is|are) gone when you start a new",
           r"(only|just) (held|kept) in memory(?![^.]*\b(until|if|names|undo|removed)\b)"]
    for name, text in texts:
        flat = re.sub(r"\s+", " ", text)
        found += [f"{name}: no longer true: “…{flat[max(0, m.start() - 30):m.end() + 30]}…”" for o in old for m in re.finditer(o, flat, re.I)]
    for o in old:
        found += [f"no longer true: {f}" for f in in_strings(o, re.I)]
    must = {"until you hand it off": r"until you\b[^.]{0,30}\bhand", "that de-identifying is best effort": r"best[- ]effort",
            "to treat the text as patient information": r"patient information", "that the account must be covered by a BAA": r"\bBAA\b",
            "that a BAA covers an account and named features, not a brand": r"BAA[^.]{0,80}(account|features)[^.]*\bnot\b|not (a|the) (brand|company|name)",
            "that it is not legal advice": r"\bnot (be )?(legal|a lawyer)|n[o']t legal advice"}
    help_text = re.sub(r"\s+", " ", texts[1][1])
    found += [f"{HELP}: doesn't say {what}" for what, rule in must.items() if not re.search(rule, help_text, re.I)]
    if not re.search(r"\bBAA\b", said):
        found.append("no screen mentions a BAA")
    kept = {"that transcripts are kept encrypted": r"\bencrypted\b", "for how long": r"\b(7|seven) days\b",
            "that one due while Relay is closed goes when it is next opened": r"\bnext open|\bopened next|\bnext time (you|Relay)",
            "that removing names is best effort": r"best[- ]effort",
            "that one that is open goes when it is left": r"\bopen\b[^.]{0,30}\bleave\b"}
    # Read as written, that would delete each one whenever Relay is opened.
    found += [f"says that opening Relay deletes them: {f}" for f in in_strings(r"\b(days|later|latest|hand-off)\W{1,6}or when (you next open|Relay next opens)")]
    for name, text in texts:
        flat = re.sub(r"\s+", " ", text)
        found += [f"{name}: says that opening Relay deletes them: “{m.group(0)}”" for m in re.finditer(r"\b(days|later|latest|hand-off)\W{1,6}or when (you next open|Relay next opens)", flat)]
        # Until it is removed, a word the model missed is in the file.
        found += [f"{name}: says that of the words, not of what Undo has: “{m.group(0)}”" for m in re.finditer(r"[Ww]ords you remove are[^.]*never on disk", flat)]
    notice = " ".join(text for path, _, strings in app_source() if path.name == "Beta.swift" for _, text in strings)
    for name, text in [*texts, ("Beta.swift", notice)]:
        found += [f"{name}: doesn't say {what}" for what, rule in kept.items() if not re.search(rule, re.sub(r"\s+", " ", text), re.I)]
    # What a provider does or offers changes, so it says when it was so.
    provider, claim = r"\b(ChatGPT|OpenAI|Claude|Anthropic)\b", r"\b(BAA|HIPAA|retain|retention|train(s|ed|ing)? (on|its)|zero data)\b"
    parts = [(name, p) for name, text in texts for p in re.split(r"\n\s*\n|\n[-*] ", text)]
    parts += [(where(path, line), text) for path, _, strings in app_source() for line, text in strings]
    for name, part in parts:
        if re.search(provider, part) and re.search(claim, part) and not re.search(r"\b20[2-9]\d\b", part) and not part.strip().endswith("?"):
            found.append(f"{name}: says something of a provider without a date: “{' '.join(part.split())[:90]}”")
    return found


# G. Finish

BRITISH = (r"\b(colou?r(?<=colour)\w*|behaviour\w*|favour\w*|honour\w*|labour\w*|neighbour\w*|centre[sd]?|licence[sd]?|defence|grey|catalogue\w*"
           r"|cancell(ed|ing)|labell(ed|ing)|travell(ed|ing)|modell(ed|ing)|signall(ed|ing)|programme[sd]?|whilst|amongst|cheque|fulfil|practis(e|es|ed|ing)"
           r"|(recogn|organ|summar|real|minim|maxim|initial|custom|personal|normal|optim|author|categor|emphas|apolog|anonym|general|visual|capital|final|special|util|standard|synchron)is(e|es|ed|ing|ation|er)"
           r"|analys(e|es|ed|ing))\b")


def g4_leftovers():
    docs = [ROOT / "README.md", ROOT / HELP]
    found = [f"{d.relative_to(ROOT)} is missing" for d in docs if not d.is_file()]
    found += grep(r"soapcap-swift|Soapcap\.(app|zip)|SoapcapUI_|\bRegenerate\b|\bDraft note\b|jukenzie\.com/soapcap(?!-relay)", tracked(), message="left over from Soapcap")
    found += grep(BRITISH, tracked(), re.I, message="not US spelling")
    for path in ("README.md", HELP):
        text, before = read(path), git("show", f"{BASE}:{path}")
        if "Soapcap Relay" not in text:
            found.append(f"{path}: doesn't mention Soapcap Relay")
        if not re.search(r"\bhand(s|ed)?[ -]?off\b", text, re.I):
            found.append(f"{path}: doesn't mention handing off")
        if len(text.split()) > len(before.split()):
            found.append(f"{path}: {len(text.split())} words, longer than Soapcap's {len(before.split())}; it should be brief")
    for path in ("Beta.swift", "ProblemReport.swift"):
        said = " ".join(t for p, _, strings in app_source() if p.name == path for _, t in strings)
        if "Relay" not in said and "Bundle" not in said:
            found.append(f"{path}: doesn't mention Relay")
        found += [f"{path}: “{m}” is Soapcap's flow" for m in re.findall(r"language model drafts it|note model[^”]{0,20}|Draft\b", said)]
    return found


def g4_credits_match():
    folder, found = ROOT / "Sources/SoapcapUI/Resources/Credits", []
    text = read("Sources/SoapcapUI/Resources/Credits/credits.json")
    try:
        entries = json.loads(text)
    except ValueError:
        return ["credits.json can't be read"]
    named = {e.get("licenseFile") for e in entries}
    there = {p.name for p in (folder / "licenses").glob("*")}
    found += [f"credits.json names {n}, which isn't there" for n in named - there - {None}]
    return found + [f"licenses/{n} belongs to nothing in credits.json" for n in there - named]


def g5_version():
    """Any version will do, so that later ones can be released. That the built
    app carries the same one is seen in bundle.py; that it calls itself a beta
    only below 1.0 is among Soapcap's tests (B3)."""
    version = read("VERSION").strip()
    found = [] if re.fullmatch(r"(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}", version) else [f"VERSION is “{version}”, not X.Y.Z"]
    if version.startswith("0."):
        if not in_strings(r"\bbeta\b", re.I):
            found.append(f"the app never says that {version} is a beta")
        if not re.search(r"\bbeta\b", read("README.md"), re.I):
            found.append(f"README.md: doesn't say that {version} is a beta")
    return found


# H. The window, and trying the app

def h1_the_clock_leads_back():
    """The clock's menu is tried without the clock, which would come up in
    the menu bar: that the clock opens that menu is read here."""
    app = split(read("Sources/SoapcapUI/App.swift"))[0]
    return [] if re.search(r"MenuBarExtra\b.*?\{\s*SessionMenu\(", app, re.S) else ["Sources/SoapcapUI/App.swift: the clock in the menu bar doesn't open SessionMenu, which leads back to the window"]


def h2_no_other_way_in():
    found = in_code(r"\bNSOpenPanel\b|\.fileImporter\(|\.onOpenURL\b|\.dropDestination\(|\.onDrop\(|\bDocumentGroup\b|\bNSDocument\w*|\bopenFiles?\b|\bopen urls:", message="opens files of the user's own")
    found += grep(r"CFBundleDocumentTypes|UTImportedTypeDeclarations", [ROOT / "build.sh"], message="has macOS open files with it")
    # Nothing but a person at build.sh asks for a trial build.
    scripts = [p for p in tracked() if p.suffix in (".sh", ".yml") and p.name != "build.sh"]
    return found + grep(r"^[^#]*RELAY_TEST_SESSIONS=(?!0\b)", scripts, message="makes a trial build")


# I. Recent transcripts

TESTS = sorted((ROOT / "Tests").rglob("*.swift"))


def i13_only_the_app_names_the_real_ones():
    """The key store, the folder and the clock are given to whatever keeps
    transcripts, and App.swift alone gives the real ones."""
    found = in_code(r"\bLoginKeychain\(", {"App.swift"}, "is the real keychain")
    found += in_code(r"\bSec(Item|Keychain|Access)\w*\(", {"LoginKeychain.swift"}, "reaches the real keychain")
    found += in_code(r"\bSealedFiles\(", {"App.swift"}, "chooses where transcripts are kept")
    for path, code, _ in app_source():
        if path.name in ("SealedFiles.swift", "RecentSessions.swift", "KeptSession.swift", "Recording.swift", "DeidentifyQueue.swift"):
            for rule, what in ((r"\bDate\(\)|\bDate\.now\b|(?<![\w.])\.now\b", "asks the real clock"), (r"\.applicationSupportDirectory\b|\bhomeDirectory\w*|\bURL\.\w+Directory\b", "finds a real folder"),
                               (r"UserDefaults\.standard|@AppStorage", "reads the real settings")):
                found += [f"{where(path, code.count(chr(10), 0, m.start()) + 1)}: {m.group(0)} {what}" for m in re.finditer(rule, code)]
    app = split(read("Sources/SoapcapUI/App.swift"))[0]
    if not re.search(r"\bSealedFiles\(", app) or not re.search(r"\bLoginKeychain\(", app):
        found.append("Sources/SoapcapUI/App.swift: doesn't give the session a place to keep transcripts")
    if not re.search(r"deleteKey:\s*\{[^}]*\bLoginKeychain\(", app):
        found.append("Sources/SoapcapUI/App.swift: uninstalling isn't given the real key to delete")
    # None of these belongs in a test, whatever it stands for there.
    for path in TESTS:
        code = split(path.read_text())[0]
        for m in re.finditer(r"\bLoginKeychain\b|\bSec(Item|Keychain|Access)\w*|\bUserDefaults\.standard\.(set|remove)\w*\(|\bAppDelegate\.makeSession\(|\bNSPasteboard\.general\b|\bUninstaller\.ofTheApp\b", code):
            if "VolatileDomain" in m.group(0):      # in memory, for this process alone
                continue
            found.append(f"{where(path, code.count(chr(10), 0, m.start()) + 1)}: a test reaches {m.group(0).rstrip('(')}")
    return found


def i14_nothing_opens_before_it_is_the_only_one():
    main = split(read("Sources/Soapcap/main.swift"))[0]
    rule = r"\bif\s+OnlyCopy\.isThis\(\)\s*\{\s*SoapcapApp\.main\(\)\s*\}"
    if not re.search(rule, main) or re.search(r"\w", re.sub(rule, "", re.sub(r"import \w+", "", main))):
        return ["Sources/Soapcap/main.swift: does more than open the app if it is the only copy"]
    return []


CHECKS = {
    "A1": [a1_its_own_id], "A2": [a2_nothing_of_soapcaps], "A3": [a3_its_own_name],
    "B1": [b1_no_note_engine], "B2": [b2_script_adds_no_helper, b2_starts_no_program],
    "C1": [c1_only_deidentified, c1_report_knows_no_session], "C3": [c3_raw_text_cannot_be_selected], "C5": [c5_the_view_takes_clicks],
    "D5": [d_quit_knows_the_session], "D8": [d8_one_way_to_save], "D9": [d_quit_knows_the_session],
    "E1": [e1_soapcaps_but_for_two_rules],
    "F1": [f1_nothing_is_sent], "F2": [f2_nothing_readable_is_written], "F3": [f3_true_wording],
    "G4": [g4_leftovers, g4_credits_match], "G5": [g5_version],
    "H1": [h1_the_clock_leads_back], "H2": [h2_no_other_way_in],
    "I13": [i13_only_the_app_names_the_real_ones], "I14": [i14_nothing_opens_before_it_is_the_only_one],
}

if __name__ == "__main__":
    import sys
    for identifier, checks in CHECKS.items():
        if len(sys.argv) > 1 and identifier not in sys.argv[1:]:
            continue
        for check in checks:
            problems = check()
            print(identifier, check.__name__, len(problems) or "pass")
            for problem in problems[:60 if len(sys.argv) > 1 else 6]:
                print("   ", problem)
