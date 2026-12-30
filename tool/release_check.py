#!/usr/bin/env python3
# Feature: ci
"""Before a release: did the command line or the agent tools fall behind?

    python3 tool/release_check.py            # against the newest version tag

It runs every night (nightly.yml, a failure opens the issue that `tool/brief.py`
names) and before anything of a release is published (release.yml).

`doors_test.dart` lets a feature go without a command or an agent tool
when it names the task that adds it (`missing: FAST.35`). Such a gap may wait,
but not go out unseen: one that is new since the last version stops the
release. A new reason without a task (`by design: ...`) stops nothing and is
printed, for the release's readiness table.

The packages on Typst Universe have a check of their own: `tool/universe.py check`.
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOORS = "packages/anthorum_core/test/agents/doors_test.dart"
TEXT = r"((?:\s*(?:'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"))+)"


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, encoding="utf-8").stdout


def gaps(source):
    """(feature, "command" or "agent tool") -> why it has none, from the text of doors_test.dart."""
    consts = dict(re.findall(r"^const (_\w+) = '([^']*)';", source, re.M))
    found = {}
    for part in re.split(r"^  _feature\(", source, flags=re.M)[1:]:
        part = part.split("\n];")[0]
        name = re.match(r"\s*'((?:[^'\\]|\\.)*)'", part)
        for key, door in (("noCli", "command"), ("noMcp", "agent tool")):
            if m := re.search(rf"\b{key}:(?:{TEXT}|\s*(_\w+))", part):
                words = consts[m[2]] if m[2] else "".join(
                    a or b for a, b in re.findall(r"'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\"", m[1]))
                found[name[1], door] = words
    return found


def doors(old, new):
    """What stops the release, and what is only said."""
    before, faults, said = gaps(old), [], []
    now = gaps(new)
    for (name, door), why in now.items():
        if before.get((name, door)) == why:
            continue
        # A gap that was open at the last version, under another task or name of the same task, is not new.
        if why.startswith("missing"):
            if not before.get((name, door), "").startswith("missing"):
                faults.append(f"{name}: no {door} yet ({why}). Add it, or decide that it has none and why")
        else:
            said.append(f"{name}: no {door}, {why}")
    waiting = sum(1 for key, why in now.items() if why.startswith("missing") and key in before)
    if waiting:
        said.append(f"{waiting} older gaps wait for their task")
    return faults, said


def main():
    # The tag of the version being released is on this commit: compare with the one before.
    last = git("describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", "HEAD^").strip()
    faults, said = doors(git("show", f"{last}:{DOORS}"), (ROOT / DOORS).read_text(encoding="utf-8"))
    print(f"Command line and agent tools since {last}")
    for line in said:
        print(f"  {line}")
    for line in faults:
        print(f"  BEHIND: {line}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
