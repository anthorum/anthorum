#!/usr/bin/env python3
"""Fail when something private would be public: this repository is open.

    python3 tool/public_files.py            all tracked files (CI)

It looks for working records under docs/ (they belong in the vault), email
addresses that are not made up, and hardware (MAC) addresses. Real names can't
be listed here without publishing them: keep them one per line in
~/.config/anthorum/private-names.txt (or the file ANTHORUM_PRIVATE_NAMES names)
and this script looks for them too. It never prints what it found, only where,
because CI logs are public as well.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# docs/ keeps guides and references. A folder or file that is not here is a
# record; a new guide folder is added on purpose.
FOLDERS = ("adr", "brand", "dev", "fonts", "modules", "ontology", "roadmap", "audits/2026-12-25")
FILES = (
    "docs/plans/activity-plan.md",
    "docs/research/2026-12-15-pkm-comparison.md",
    "docs/research/2026-12-15-tinymist-comparison.md",
    "docs/thesis/conceptual-model.md",
)
EMAIL = re.compile(r"[A-Za-z0-9][A-Za-z0-9._%+-]*@((?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,})\b")
# Made-up domains of the tests, our own domain, and addresses that are public on purpose.
MADE_UP = re.compile(
    r"(.*\.)?(png|anthorum\.org|example(\.[a-z]+)?|test|invalid|localhost|fakeiad\.pt|zed\.org|acme\.pt|uni\.pt|host\.com|bar\.com|domain\.tld|[a-z]\.[a-z]+)$"
)
PUBLIC = {"noreply@anthropic.com", "git@github.com"}
VENDORED = ("packages/typst_flutter/",)  # keeps its author's address
MAC = re.compile(r"(?<![0-9A-Fa-f:])(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:])")


def record(path):
    """Whether [path] is a working record that doesn't belong in docs/."""
    if not path.startswith("docs/") or path in FILES:
        return False
    rest = path[len("docs/"):]
    if "/" not in rest:
        return bool(re.match(r"\d{4}-\d\d", rest)) or not rest.endswith(".md")
    return not rest.startswith(tuple(f + "/" for f in FOLDERS))


def private_names():
    path = Path(os.environ.get("ANTHORUM_PRIVATE_NAMES") or Path.home() / ".config/anthorum/private-names.txt")
    names = [n.strip() for n in path.read_text(encoding="utf-8").splitlines()] if path.is_file() else []
    names = [re.escape(n) for n in names if n and not n.startswith("#")]
    return re.compile(r"(?<!\w)(?:" + "|".join(names) + r")(?!\w)") if names else None


def faults(path, text, names=None):
    """(line, what) for each private thing in [text]."""
    found = []
    for n, line in enumerate(text.splitlines(), 1):
        if not path.startswith(VENDORED):
            for m in EMAIL.finditer(line):
                if m[0].lower() not in PUBLIC and not MADE_UP.match(m[1].lower()):
                    found.append((n, "an email address that is not made up (use example.org)"))
        if MAC.search(line):
            found.append((n, "a hardware address"))
        if names and names.search(line):
            found.append((n, "a name from your private list"))
    return found


def main():
    listed = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, text=True, check=True)
    names, bad = private_names(), []
    for path in filter(None, listed.stdout.split("\0")):
        if record(path):
            bad.append(f"{path}: a working record; keep it in the vault (docs/README.md)")
        try:
            text = (ROOT / path).read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):  # a picture, a font, a link
            continue
        bad += [f"{path}:{n}: {what}" for n, what in faults(path, text, names)]
    print("\n".join(bad) or "Nothing private found.")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
