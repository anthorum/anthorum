#!/usr/bin/env python3
"""What the owner decided and what the repo map knows, shown where the work happens.

Sessions rarely ask for either (24 Dec 2026: 2 of 20), so this comes by itself:

    python3 tool/nearby.py           # decisions about the files this branch changes (tool/quiet.sh runs it)
    python3 tool/nearby.py --hook    # a Claude Code hook: decisions about the files a call touches, and
                                     # the map's answer when it searches for a declaration's name

Each thing is said once per session. Decisions are private: in CI nothing is read or printed.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import answers  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
MOST = 3  # decisions at a time


def accepted(folder):
    """The accepted decisions: id, statement and the paths they cite. The last row of a decision counts."""
    state = {}
    try:
        for line in (folder / "_system/decisions/facts.jsonl").read_text(encoding="utf-8").splitlines():
            row = json.loads(line)
            state[row["fact"]] = row["decision"]
    except (OSError, ValueError, KeyError):
        return
    for name, decision in state.items():
        path = folder / f"notes/records/fact/{name}.typ"
        if decision == "accepted" and path.is_file():
            note = answers.read(path)
            cites = note.get("cites") or []
            yield name, note.get("statement", ""), [c.split(":", 1)[1].split("#")[0] for c in cites if "/" in
                                                    c.split(":", 1)[0] and ":" in c]


def new(key):
    """Whether this session has not been told [key] yet."""
    session = os.environ.get("CLAUDE_CODE_SESSION_ID", "none")
    folder = Path(tempfile.gettempdir()) / f"anthorum-said-{session}"
    folder.mkdir(exist_ok=True)
    mark = folder / re.sub(r"\W+", "-", key)[:120]
    if mark.exists():
        return False
    mark.touch()
    return True


def decided(files):
    """Lines about decisions that cite one of [files] and were not shown yet."""
    folder = answers.memory()
    if not folder or os.environ.get("CI"):
        return []
    found = [(name, said) for name, said, cites in accepted(folder) if set(cites) & set(files)]
    told = []
    for name, said in found:
        if len(told) == MOST:
            break  # the others are not marked: they come the next time
        if new(name):
            told.append(f"- {said}")
    return told


def changed():
    """The files this branch changes, committed or not."""
    out = subprocess.run(["git", "diff", "--name-only", "origin/main"], cwd=ROOT, capture_output=True, text=True)
    return out.stdout.split()


def tree(call):
    """The work tree a call runs in. The app can start this script from the main checkout instead."""
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=call.get("cwd") or ROOT, capture_output=True,
                         text=True).stdout.strip()
    return Path(top) if top and (Path(top) / "tool/nearby.py").is_file() else ROOT


def mapped(name, root=ROOT):
    """The map's short answer about a declaration, from the map as it is: `explore.sh` refreshes it."""
    cache = next((c for c in (root / ".anthorum-explore", ROOT / ".anthorum-explore")
                  if (c / "anthorum").is_file() and (c / "vault").is_dir()), None)
    if not cache:
        return ""

    def ask(what):
        try:
            return subprocess.run([cache / "anthorum", "explore", cache / "vault", what, "--budget", "250"],
                                  capture_output=True, text=True, timeout=5).stdout
        except (OSError, subprocess.TimeoutExpired):
            return ""  # a slow map must not stop the call this hook runs beside
    out = ask(name)
    if out.startswith("Several nodes"):
        ids = re.findall(r"^- (\S+#\S+)", out, re.M)
        out = ask(ids[0]) if ids else ""
    return out if re.search(r"^\d+ claims around this node", out, re.M) else ""


def touched(call, root=ROOT):
    """The repository files a tool call names, and the names of declarations it searches for."""
    given = call.get("tool_input") or {}
    text = " ".join(str(given.get(k, "")) for k in ("file_path", "path", "command"))
    files = [w.removeprefix(f"{root}/") for w in re.findall(r"[\w./-]+\.\w+", text)]
    search = given.get("pattern", "") if call.get("tool_name") == "Grep" else " ".join(
        re.findall(r"\b(?:rg|grep)\b([^|;&\n]*)", str(given.get("command", ""))))
    # Only names that look like a declaration: SomeClass or someFunction, not a plain word.
    names = re.findall(r"(?<![\w./-])[A-Za-z]\w*[a-z][A-Z]\w*(?![\w./-])", search)
    return [f for f in dict.fromkeys(files) if (root / f).is_file()], list(dict.fromkeys(names))


def main():
    hook = json.load(sys.stdin) if "--hook" in sys.argv else {}
    root = tree(hook)
    files, names = touched(hook, root) if hook else (changed(), [])
    out = []
    if lines := decided(files):
        out += ["The owner decided about these files (private, not for the repository):", *lines]
    for name in names[:1]:
        if new(f"map {name}") and (known := mapped(name, root)):
            out += [f"The repo map about {name} (more: tool/explore.sh {name}):", known.strip()]
    if out and hook:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": hook["hook_event_name"],
                                                 "additionalContext": "\n".join(out)}}))
    elif out:
        print("\n".join(out))


if __name__ == "__main__":
    main()
