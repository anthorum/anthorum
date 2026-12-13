#!/usr/bin/env python3
"""Build the agent memory pilot's task set (ADR 0009, Revision 5).

Run once from the repository root with the full history fetched
(`git fetch origin p2p-sync main`). Writes tool/memory_pilot/tasks/<id>/:

- task.json: base commit, solution commit, the tests given to the agent and
  the tests that check the result, the task text;
- decisions.json: the fixed candidate decisions for arms C and D (only
  decisions recorded before the task's base commit), with D's source labels;
- repo_map.txt: arm B's repo map overview of the base tree (needs `dart`).

The output is committed before any run, so the task set and the decision
candidates cannot be tuned to results.
"""

import hashlib
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "tool/memory_pilot/tasks"
SEED = 20261213

# Past tylog_core changes with tests (selected 2026-12-13 from p2p-sync and
# main history: 1-3 test files, 5-200 added lib lines, no new lib file the
# tests depend on). Order is the order in history.
TASKS = [
    "0bb3e619", "b5f6c0d8", "2ffd917a", "154daf39", "04b4e22d", "6f3ee187",
    "cf959fa3", "56a91f67", "09c05426", "92ca01b4", "17a405dc", "20b7126b",
    "748172df", "e94e587e", "2aef85f0", "69a8c49b", "2e3f98b9", "6892e3db",
    "604cd357", "fc6064d4", "55878ea1", "c391201e", "ca3027b", "e85095a",
]

DECISION_WINDOW = ("2026-10-01", "2026-12-11")
CANDIDATES_RELEVANT = 5
CANDIDATES_OTHER = 2
STOP = set(
    "a an and are as at be by for from in into is it its no not of on or the"
    " to with when without only never now new one two all any this that than"
    " codex terra luna sonnet claude fable opus ornith".split()
)


def git(*args, check=True):
    return subprocess.run(
        ["git", *args], cwd=ROOT, capture_output=True, text=True, check=check
    ).stdout


def git_bytes(*args):
    r = subprocess.run(["git", *args], cwd=ROOT, capture_output=True)
    return r.stdout if r.returncode == 0 else None


def short_sha(commit, path):
    data = git_bytes("show", f"{commit}:{path}")
    return None if data is None else hashlib.sha1(data).hexdigest()[:16]


def clean_subject(subject):
    s = re.sub(r"^(W\d+(\.[A-Z]?\d+[a-z]?)?|[A-Z]{1,3}\.\d+[a-z]?:?|E\d+:)\s*", "", subject)
    s = re.sub(r"\s*\((codex \w+|Sonnet|Ornith 35b|#\d+)\)\s*$", "", s)
    return s.strip()


def body_text(commit):
    lines = []
    for line in git("log", "-1", "--format=%b", commit).splitlines():
        if re.match(r"^(Co-Authored-By|Claude-Session|Signed-off-by):", line):
            continue
        lines.append(line)
    return "\n".join(lines).strip()


def words(text):
    return {
        w
        for w in re.findall(r"[a-z][a-z0-9]{2,}", text.lower())
        if w not in STOP
    }


def files_of(commit):
    out = []
    for line in git("show", "--numstat", "--format=", commit).splitlines():
        parts = line.split("\t")
        if len(parts) == 3:
            out.append(parts[2])
    return out


def related_tests(base, lib_files, given):
    """Test files at base whose name shares a stem with a touched lib file."""
    tests = git("ls-tree", "-r", "--name-only", base, "packages/tylog_core/test").split()
    stems = {Path(f).stem for f in lib_files}
    out = set(given)
    for t in tests:
        if not t.endswith("_test.dart"):
            continue
        name = Path(t).stem[: -len("_test")]
        if any(name == s or name.startswith(s + "_") for s in stems):
            out.add(t)
    return sorted(out)


def decision_pool():
    since, until = DECISION_WINDOW
    pool = []
    for ref in ("origin/p2p-sync", "origin/main"):
        log = git(
            "log", ref, f"--since={since}", f"--until={until}", "--no-merges",
            "--format=%H%x09%cI%x09%s", "--", "packages/tylog_core/lib",
        )
        for line in log.splitlines():
            full, date, subject = line.split("\t", 2)
            libs = [
                f for f in files_of(full)
                if f.startswith("packages/tylog_core/lib/src/") and f.endswith(".dart")
            ]
            if not libs or len(libs) > 4:
                continue
            body = body_text(full)
            reason = next((p.replace("\n", " ") for p in body.split("\n\n") if p.strip()), "")
            pool.append({
                "id": "d-" + full[:8],
                "commit": full,
                "recorded_at": date,
                "statement": clean_subject(subject),
                "reason": reason[:400],
                "cites": [
                    {"path": f, "sha": short_sha(full, f)} for f in libs[:3]
                ],
            })
    seen, unique = set(), []
    for d in sorted(pool, key=lambda d: d["recorded_at"]):
        if d["commit"] in seen:
            continue
        seen.add(d["commit"])
        unique.append(d)
    return unique


def label(decision, base):
    """Arm D's check of each citation against the base tree (ADR 0009)."""
    labels = []
    for cite in decision["cites"]:
        now = short_sha(base, cite["path"])
        state = "missing" if now is None else ("same" if now == cite["sha"] else "changed")
        labels.append({"path": cite["path"], "state": state})
    worst = max(
        (l["state"] for l in labels),
        key=["same", "changed", "missing"].index,
        default="same",
    )
    return labels, worst


def repo_map(base, workdir):
    tree = Path(workdir) / "tree"
    if tree.exists():
        shutil.rmtree(tree)
    tree.mkdir()
    archive = subprocess.run(
        ["git", "archive", base], cwd=ROOT, capture_output=True, check=True
    ).stdout
    subprocess.run(["tar", "-x", "-C", str(tree)], input=archive, check=True)
    dart = os.environ.get("DART", "dart")
    r = subprocess.run(
        [dart, "run", "bin/tylog.dart", "repo-map", str(tree),
         "--repo", "berlogabob/TypstSeq", "--commit", base, "--budget", "6000"],
        cwd=ROOT / "packages/tylog_core", capture_output=True, text=True,
    )
    return r.stdout if r.returncode == 0 else f"(repo map failed: {r.stderr[:200]})"


def main():
    rng = random.Random(SEED)
    pool = decision_pool()
    OUT.mkdir(parents=True, exist_ok=True)
    work = tempfile.mkdtemp(prefix="memory_pilot_")
    for n, short in enumerate(TASKS, 1):
        solution = git("rev-parse", short).strip()
        base = git("rev-parse", solution + "^").strip()
        base_date = git("log", "-1", "--format=%cI", base).strip()
        files = files_of(solution)
        libs = [f for f in files if f.startswith("packages/tylog_core/lib/")]
        given = [
            f for f in files
            if f.startswith("packages/tylog_core/test/") and f.endswith("_test.dart")
        ]
        subject = git("log", "-1", "--format=%s", solution).strip()
        title = clean_subject(subject)
        body = body_text(solution)
        text = (
            f"Task: {title}.\n\n"
            + (f"Background from the issue:\n{body}\n\n" if body else "")
            + "The tests that describe the wanted behaviour are already in the "
            "working tree: " + ", ".join(given) + ". Make them pass in "
            "packages/tylog_core without breaking other tests. Change code, not "
            "those tests."
        )
        task_id = f"t{n:02d}-{short[:7]}"
        folder = OUT / task_id
        folder.mkdir(exist_ok=True)
        task = {
            "id": task_id,
            "base": base,
            "solution": solution,
            "base_date": base_date,
            "given_tests": given,
            "check_tests": related_tests(base, libs, given),
            "solution_lib_files": libs,
            "text": text,
        }
        (folder / "task.json").write_text(json.dumps(task, indent=2) + "\n")
        eligible = [
            d for d in pool
            if d["recorded_at"] < base_date and d["commit"] != solution
        ]
        want = words(title + " " + body + " " + " ".join(libs))
        scored = sorted(
            eligible,
            key=lambda d: (
                -len(want & words(d["statement"] + " " + d["reason"] + " "
                                  + " ".join(c["path"] for c in d["cites"]))),
                d["recorded_at"],
            ),
        )
        relevant = scored[:CANDIDATES_RELEVANT]
        rest = [d for d in eligible if d not in relevant]
        other = rng.sample(rest, min(CANDIDATES_OTHER, len(rest)))
        chosen = []
        for d in relevant + other:
            labels, worst = label(d, base)
            chosen.append({**d, "labels": labels, "verdict": worst})
        (folder / "decisions.json").write_text(json.dumps(chosen, indent=2) + "\n")
        (folder / "repo_map.txt").write_text(repo_map(base, work))
        print(task_id, len(given), "given,", len(task["check_tests"]), "check,",
              len(chosen), "decisions:",
              ", ".join(d["verdict"] for d in chosen), file=sys.stderr)
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
