"""Swift source as text: what is code, what is a comment, what is a string."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

_TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|(#*)"""(.*?)"""\1|(#+)"(.*?)"\3|"((?:\\\((?:[^()]|\([^()]*\))*\)|\\.|[^"\\\n])*)"', re.S)


def split(text):
    """The code with comments and strings blanked out (lines stay where they
    were), and the strings as (line, text)."""
    strings = []

    def blank(match):
        found = match.group(0)
        if not found.startswith("/"):
            said = next(g for g in (match.group(2), match.group(4), match.group(5)) if g is not None)
            strings.append((text.count("\n", 0, match.start()) + 1, said))
        return ('""' if not found.startswith("/") else "") + "\n" * found.count("\n")

    return _TOKEN.sub(blank, text), strings


def swift(*folders, previews=False):
    """Every Swift file under `folders`, previews aside: they aren't the app."""
    for folder in folders:
        for path in sorted((ROOT / folder).rglob("*.swift")):
            if previews or not path.name.startswith("Previews"):
                yield path


def app_folders():
    """The folders whose code is in the app: all but the command-line probes."""
    return [f"Sources/{p.name}" for p in sorted((ROOT / "Sources").iterdir()) if p.is_dir() and not p.name.endswith("Probe")]


def where(path, line):
    return f"{Path(path).relative_to(ROOT)}:{line}"
