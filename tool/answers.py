#!/usr/bin/env python3
"""Answers about the code, kept so that nobody pays for them twice (FAST.24).

    python3 tool/answers.py "Which code writes ai.local.json?"           # what we already know
    python3 tool/answers.py --save "Which code writes ai.local.json?" --agent me < answer.txt

An answer is a note of kind `code-answer` next to the owner's decisions: in the vault on
the Mac, in the project's private folder in a cloud session ($ANTHORUM_MEMORY overrides).
Never in this repository: it can quote private notes. It keeps the hash of every file it
cites, so it is marked old as soon as one of them changed.
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import app_paths  # noqa: E402
import vault_files  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
KIND = "code-answer"
CLOUD = Path("/mnt/project-files/app-memory")
STRING = r'"((?:[^"\\]|\\.)*)"'


def memory():
    """The folder that holds the owner's decisions here, or None."""
    given = os.environ.get("ANTHORUM_MEMORY")
    for folder in [Path(given)] if given else [CLOUD, app_paths.anthorum_dir() / "Vault"]:
        if (folder / "notes/records").is_dir():
            return folder
    return None


def words(text):
    """The words of a question, in any order; only articles don't count."""
    return set(re.findall(r"[\w.]*\w", text.lower())) - {"a", "an", "the"}


def digest(path):
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()[:16]
    except OSError:
        return "gone"


def cited(answer, root):
    """The files of this repository that an answer names."""
    names = dict.fromkeys(re.findall(r"[\w./-]+\.\w+", answer))
    return [n for n in names if not n.startswith(("/", ".")) and ".." not in n and (root / n).is_file()]


def quote(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def unquote(text):
    return re.sub(r"\\(.)", r"\1", text)


def read(path):
    """The properties of a kept answer; lists stay lists."""
    text = path.read_text(encoding="utf-8")
    return {m[1]: unquote(m[2]) if m[3] is None else [unquote(s[1]) for s in re.finditer(STRING, m[3])]
            for m in re.finditer(rf'"(\w+)": (?:{STRING}|\(((?:{STRING},? ?)*)\))', text)}


def note(name, title, kind, properties):
    """The text of a record's page."""
    fields = ", ".join(f"{quote(k)}: " + (f"({', '.join(map(quote, v))},)" if isinstance(v, list) else quote(v))
                       for k, v in properties.items())
    return (f'#import "/_system/tylog.typ" as tylog\n\n#show: tylog.note.with(\n  id: {quote(name)},\n'
            f"  title: {quote(title)},\n  kind: {quote(kind)},\n  properties: ({fields},),\n)\n")


def kept(root=ROOT):
    """All kept answers, newest first, each with the cited files that changed since."""
    folder = memory()
    if not folder:
        return []
    out = []
    for path in (folder / "notes/records" / KIND).glob("*.typ"):
        note = read(path)
        if not all(note.get(k) for k in ("question", "answer", "files", "shas", "asked_at")):
            continue
        note["changed"] = [f for f, sha in zip(note["files"], note["shas"]) if digest(root / f) != sha]
        out.append(note)
    return sorted(out, key=lambda n: n["asked_at"], reverse=True)


def same(question, root=ROOT):
    """The kept answer to exactly this question, when no cited file changed since."""
    return next((n for n in kept(root) if words(n["question"]) == words(question) and not n["changed"]), None)


def near(question, root=ROOT, most=2):
    """Kept answers to questions that share at least half of their words."""
    asked = words(question)
    scored = [(len(asked & words(n["question"])) / len(asked | words(n["question"])), n) for n in kept(root)] \
        if asked else []
    return [n for score, n in sorted(scored, key=lambda s: -s[0]) if score >= 0.5][:most]


def show(note):
    state = f"OLD, changed since: {', '.join(note['changed'])}" if note["changed"] else "cited files unchanged"
    return "\n".join([f"{note['question']} ({note['agent']}, {note['asked_at'][:10]}, {state})", *note["answer"]])


def save(question, answer, agent, root=ROOT):
    """Keeps an answer that cites a file. Returns its id, or None when there is nothing to check it by."""
    folder, files = memory(), cited(answer, root)
    if not folder or not files:
        return None
    question = " ".join(question.split())
    # The same question gets the same note: a newer answer replaces the old one.
    name = "answer-" + hashlib.sha256(" ".join(sorted(words(question))).encode()).hexdigest()[:16]
    props = {"question": question, "answer": [line.replace("\t", " ") for line in answer.splitlines() if line.strip()],
             "files": files, "shas": [digest(root / f) for f in files], "agent": agent,
             "asked_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    if (folder / ".anthorum").is_dir():
        tool = shutil.which("anthorum")
        if not tool:
            return None
        run = subprocess.run([tool, "call", str(folder), "upsert_record", json.dumps(
            {"kind": KIND, "id": name, "title": question[:120], "owner": "worker", "properties": props})],
            capture_output=True, text=True, timeout=60)
        if run.returncode:
            print(f"The answer was not kept: {(run.stderr or run.stdout).strip()[:200]}", file=sys.stderr)
            return None
        return name
    target = folder / "notes/records" / KIND / f"{name}.typ"
    vault_files.write_text(target, note(name, question[:120], KIND, {**props, "owner": "worker"}))
    return name


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("question")
    ap.add_argument("--save", action="store_true", help="keep the answer on standard input")
    ap.add_argument("--agent", default="claude-code")
    args = ap.parse_args()
    if args.save:
        name = save(args.question, sys.stdin.read(), args.agent)
        print(f"Kept as {name}" if name else "Not kept: it needs a cited file of this repository and the private folder.")
        return 0 if name else 1
    print("\n\n".join(map(show, near(args.question))) or "Nothing kept about this.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
