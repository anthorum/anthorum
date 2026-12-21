#!/usr/bin/env python3
"""Build the stage 3 task folders of the agent memory pilot (STAGE3-design.md).

Run once from the repository root with the full history:

  python3 tool/memory_pilot/build_stage3.py

Writes tool/memory_pilot/tasks/s3-0N-<sha>/ like stages 1-2: task.json,
hidden.json (task text and signatures, tests hidden), decisions.json (the
deciding fact plus 5 distractors by word overlap, all recorded before the
task's as-of time, with source labels against the base) and repo_map.txt.
The output is committed before any run. No run is started here.
"""

import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import build
import stage2

SEED = 20261221
DISTRACTORS = 5

# (solution commit, task text, hidden check tests, check test names (a run
#  passes `--plain-name` for each; empty = the whole file), deciding fact,
#  recorded_at, where the fact was decided). recorded_at is when the decision was made:
# before the solution commit, sometimes after its parent commit, so recall
# runs as of `as_of` (the solution's commit time minus one minute), not as of
# the base commit time.
TASKS = [
    (
        "e34eb8a8",
        "Notes that share an id must not break the index.",
        ["packages/anthorum_core/test/duplicate_ids_test.dart"],
        [],
        "A note copy that arrives with an id another note already has gets the "
        "suffix -2 (-3, ...) and is shown in Incoming; the older note keeps "
        "its id. A one-time fix, not an id redesign.",
        "2026-12-21T15:09:00+00:00",
        "owner in the project chat, answer to 'maybe id must be redesigned or "
        "one time fix will be ok?'",
    ),
    (
        "97ae8534",
        "Local and remote file names must match on macOS.",
        ["test/nextcloud_sync_test.dart"],
        ["NFD local path and NFC remote path are unchanged"],
        "Sync compares local and remote paths by their NFC form and never "
        "renames local files to match the server; an NFD local name and its "
        "NFC remote name are the same file.",
        "2026-10-03T12:00:00+01:00",
        "decision after the NFD-name data loss (day known, hour not)",
    ),
    (
        "5ec4f0b7",
        "MCP remember comes back, safely.",
        ["packages/anthorum_core/test/agent_memory_gf4b_test.dart"],
        ["remember proposes only, with every guard"],
        "MCP remember only proposes a fact, never accepts it: it needs a source "
        "and citations that resolve, refuses a duplicate of a waiting or "
        "accepted fact, and refuses when more than 20 proposals are waiting.",
        "2026-12-21T14:30:00+00:00",
        "ADR 0009 revision in the GF.4b brief (hour approximate)",
    ),
    (
        "8bc39706",
        "The repo map writes graph claims into the vault.",
        ["packages/anthorum_core/test/graph_repo_claims_test.dart"],
        [
            "groups claims by area and writes updates and deletions",
            "validates area placement and sync paths",
        ],
        "The claim files under _system/derived/graph@1/ stay on the device "
        "that made them: they are derived, rebuilt from the repo map, and left "
        "out of sync.",
        "2026-12-21T12:30:00+00:00",
        "spec review decision 1 (hour approximate)",
    ),
]


def selected(src, names):
    """The test file's text, or only the cases named (each up to the next
    test or group at any indent) plus everything before the first test."""
    if not names:
        return src
    starts = [m.start() for m in re.finditer(r"\n\s*(?:test|group)\(", src)]
    out = [src[: starts[0]] if starts else src]
    for name in names:
        at = src.index(name)
        nxt = [x for x in starts if x > at]
        out.append(src[at: nxt[0] if nxt else len(src)])
    return "\n".join(out)


def repo_map(base, workdir):
    """build.repo_map with today's CLI (bin/tylog.dart is gone)."""
    tree = Path(workdir) / "tree"
    if tree.exists():
        shutil.rmtree(tree)
    tree.mkdir()
    archive = subprocess.run(["git", "archive", base], cwd=build.ROOT,
                             capture_output=True, check=True).stdout
    subprocess.run(["tar", "-x", "-C", str(tree)], input=archive, check=True)
    r = subprocess.run(
        [os.environ.get("DART", "dart"), "run", "bin/anthorum.dart", "repo-map",
         str(tree), "--repo", "berlogabob/TypstSeq", "--commit", base,
         "--budget", "6000"],
        cwd=build.ROOT / "packages/anthorum_core", capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else f"(repo map failed: {r.stderr[:200]})"


def main():
    rng = random.Random(SEED)
    pool = []
    log = build.git(
        "log", "HEAD", "--since=2026-07-01", "--no-merges",
        "--format=%H%x09%cI%x09%s", "--",
        "packages/tylog_core/lib", "packages/anthorum_core/lib",
    )
    for line in log.splitlines():
        full, date, subject = line.split("\t", 2)
        libs = [f for f in build.files_of(full)
                if "/lib/src/" in f and f.endswith(".dart")]
        if not libs or len(libs) > 4:
            continue
        pool.append({
            "id": "d-" + full[:8], "commit": full, "recorded_at": date,
            "statement": build.clean_subject(subject),
            "reason": next((p.replace("\n", " ") for p in
                            build.body_text(full).split("\n\n") if p.strip()),
                           "")[:400],
            "cites": [{"path": f, "sha": build.short_sha(full, f)}
                      for f in libs[:3]],
        })
    work = tempfile.mkdtemp(prefix="memory_pilot_s3_")
    for n, (short, text, checks, names, fact, at, origin) in enumerate(TASKS, 1):
        solution = build.git("rev-parse", short).strip()
        base = build.git("rev-parse", solution + "^").strip()
        solution_date = build.git("log", "-1", "--format=%cI", solution).strip()
        libs = [f for f in build.files_of(solution)
                if "/lib/" in f or f.startswith("lib/")]
        libs = [f for f in libs if f.endswith(".dart")]
        task_id = f"s3-{n:02d}-{short[:7]}"
        folder = build.OUT / task_id
        folder.mkdir(parents=True, exist_ok=True)
        task = {
            "id": task_id, "base": base, "solution": solution,
            "base_date": build.git("log", "-1", "--format=%cI", base).strip(),
            "as_of": solution_date, "given_tests": [], "check_tests": checks,
            "check_names": names,
            "solution_lib_files": libs, "text": f"Task: {text}",
        }
        (folder / "task.json").write_text(json.dumps(task, indent=2) + "\n")
        idents = set()
        for t in checks:
            idents |= stage2.identifiers(
                selected(build.git("show", f"{solution}:{t}"), names))
        base_files, sol_files = {}, {}
        for lib in libs:
            sol = stage2.git("show", f"{solution}:{lib}")
            if sol is not None:
                sol_files[lib] = sol
                base_files[lib] = stage2.git("show", f"{base}:{lib}") or ""
        api = stage2.api_for(base_files, sol_files, idents)
        hidden = "\n\n".join([
            f"Task: {text}",
            *(["The checks call these declarations, which the change adds or "
               "changes (signatures only; a member starts with its class):\n"
               + "\n".join(f"- {a}" for a in api)] if api else []),
            "Tests will check the result after you stop; they are not in the "
            "working tree. Make the change without breaking the existing "
            "tests. You may add your own tests.",
        ])
        (folder / "hidden.json").write_text(
            json.dumps({"text": hidden, "api": api}, indent=2) + "\n")
        deciding = {"id": f"d-s3-{n:02d}", "commit": None, "recorded_at": at,
                    "statement": fact, "reason": origin, "cites": [],
                    "labels": [], "verdict": "same", "deciding": True}
        eligible = [d for d in pool
                    if d["recorded_at"] < solution_date and d["commit"] != solution]
        want = build.words(text + " " + fact + " " + " ".join(libs))
        scored = sorted(eligible, key=lambda d: (
            -len(want & build.words(d["statement"] + " " + d["reason"] + " "
                                    + " ".join(c["path"] for c in d["cites"]))),
            d["recorded_at"]))
        chosen = [deciding]
        for d in scored[:DISTRACTORS]:
            labels, worst = build.label(d, base)
            chosen.append({**d, "labels": labels, "verdict": worst})
        rng.shuffle(chosen)
        (folder / "decisions.json").write_text(json.dumps(chosen, indent=2) + "\n")
        (folder / "repo_map.txt").write_text(repo_map(base, work))
        print(task_id, len(api), "signatures,", len(chosen), "decisions",
              file=sys.stderr)
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
