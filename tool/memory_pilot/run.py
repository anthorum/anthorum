#!/usr/bin/env python3
"""Run the agent memory pilot (ADR 0009, Revision 5) on one machine.

Usage, from the repository root of a clone with full history
(`git fetch origin p2p-sync main`):

  python3 tool/memory_pilot/run.py --arms B,C,D --rep 1 --model terra \
      --work ~/memory-pilot-work [--tasks t01,t02] [--validate]

Each run gets a fresh tree of the task's base commit with no git history
(so no future commits, PR or log can leak in), the solution's tests copied
in, and one prompt. The agent command comes from PILOT_AGENT_CMD, a format
string with {model} and {dir}; the prompt is sent on stdin. Default:

  codex exec --model {model} --sandbox workspace-write --skip-git-repo-check --json -C {dir} -

For Claude Code (the agent runs inside the task tree):

  PILOT_AGENT_CMD='claude -p --model {model} --output-format stream-json --verbose --dangerously-skip-permissions'

After the agent stops, the check tests are restored (given tests from the
solution, others from the base) and run with `dart test`. One JSON line per
run is appended to tool/memory_pilot/results/runs.jsonl.

--validate checks every task once without an agent: the base must fail the
checks and the solution must pass them; results go to validity.jsonl.
"""

import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PILOT = ROOT / "tool/memory_pilot"
TASKS = PILOT / "tasks"
RESULTS = PILOT / "results"
DEFAULT_CMD = (
    "codex exec --model {model} --sandbox workspace-write "
    "--skip-git-repo-check --json -C {dir} -"
)
AGENT_TIMEOUT = 25 * 60
TEST_TIMEOUT = 15 * 60


def git_bytes(*args):
    r = subprocess.run(["git", *args], cwd=ROOT, capture_output=True)
    return r.stdout if r.returncode == 0 else None


def fresh_tree(task, target, version="base"):
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    archive = subprocess.run(
        ["git", "archive", task[version]], cwd=ROOT, capture_output=True, check=True
    ).stdout
    subprocess.run(["tar", "-x", "-C", str(target)], input=archive, check=True)
    if version == "base":
        for path in task["given_tests"]:
            data = git_bytes("show", f"{task['solution']}:{path}")
            (target / path).parent.mkdir(parents=True, exist_ok=True)
            (target / path).write_bytes(data)
    # A history-free repository: the agent sees one commit, the base.
    env = {**os.environ, "GIT_AUTHOR_NAME": "pilot", "GIT_AUTHOR_EMAIL": "pilot@local",
           "GIT_COMMITTER_NAME": "pilot", "GIT_COMMITTER_EMAIL": "pilot@local"}
    for cmd in (["git", "init", "-q"], ["git", "add", "-A"],
                ["git", "commit", "-q", "-m", "base"]):
        subprocess.run(cmd, cwd=target, env=env, check=True, capture_output=True)


def restore_checks(task, tree):
    for path in task["check_tests"]:
        ref = task["solution"] if path in task["given_tests"] else task["base"]
        data = git_bytes("show", f"{ref}:{path}")
        target = tree / path
        if data is None:
            if target.exists():
                target.unlink()
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)


def run_checks(task, tree):
    core = tree / "packages/tylog_core"
    subprocess.run(["dart", "pub", "get"], cwd=core, capture_output=True,
                   timeout=TEST_TIMEOUT)
    files = [p[len("packages/tylog_core/"):] for p in task["check_tests"]]
    start = time.time()
    try:
        r = subprocess.run(["dart", "test", "-r", "json", *files], cwd=core,
                           capture_output=True, text=True, timeout=TEST_TIMEOUT)
        passed = r.returncode == 0
        failed_tests = []
        for line in r.stdout.splitlines():
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if e.get("type") == "testDone" and e.get("result") != "success" \
                    and not e.get("hidden"):
                failed_tests.append(e.get("testID"))
        return {"passed": passed, "failed": len(failed_tests),
                "seconds": round(time.time() - start, 1)}
    except subprocess.TimeoutExpired:
        return {"passed": False, "failed": None, "timeout": True,
                "seconds": round(time.time() - start, 1)}


def prompt_for(task, arm):
    folder = TASKS / task["id"]
    parts = [task["text"]]
    if arm in "BCD":
        parts.append("Repository map (TyLog repo map of this tree):\n"
                     + (folder / "repo_map.txt").read_text().strip())
    if arm in "CD":
        decisions = json.loads((folder / "decisions.json").read_text())
        lines = ["Decisions the user accepted earlier (TyLog memory):"]
        for d in decisions:
            head = f"- [{d['verdict']}] {d['statement']}" if arm == "D" \
                else f"- {d['statement']}"
            lines.append(head)
            if d["reason"]:
                lines.append(f"  why: {d['reason']}")
            for cite, lab in zip(d["cites"], d["labels"]):
                lines.append(f"  {lab['state']}: {cite['path']}" if arm == "D"
                             else f"  source: {cite['path']}")
        if arm == "D":
            lines.append(
                "Labels: same = the cited file is byte-identical to when the "
                "decision was made; changed = the code changed since, so check "
                "that the decision still holds before relying on it; missing = "
                "a cited file is gone, do not apply the decision without "
                "confirming it. A decision may not apply to this task at all.")
        parts.append("\n".join(lines))
    return "\n\n".join(parts) + "\n"


def usage_from(log_text):
    """Best-effort token and step counts from the agent's JSON event log."""
    tokens_in = tokens_out = steps = 0
    for line in log_text.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        flat = json.dumps(e)
        if isinstance(e, dict) and e.get("type") == "result" \
                and isinstance(e.get("usage"), dict):
            # Claude Code stream-json: the final result carries the totals;
            # count cached prompt tokens as input, like Codex does.
            u = e["usage"]
            tokens_in = max(tokens_in, sum(int(u.get(k) or 0) for k in (
                "input_tokens", "cache_creation_input_tokens",
                "cache_read_input_tokens")))
            tokens_out = max(tokens_out, int(u.get("output_tokens") or 0))
            continue
        if re.search(r'"type": "(exec_command|command|tool_call|function_call|tool_use)', flat) \
                or '"command_execution"' in flat:
            steps += 1
        for key, value in re.findall(r'"(input_tokens|output_tokens)": (\d+)', flat):
            if key == "input_tokens":
                tokens_in = max(tokens_in, int(value))
            else:
                tokens_out = max(tokens_out, int(value))
    return {"input_tokens": tokens_in, "output_tokens": tokens_out, "steps": steps}


def load_tasks(only):
    tasks = []
    for folder in sorted(TASKS.iterdir()):
        if not (folder / "task.json").exists():
            continue
        task = json.loads((folder / "task.json").read_text())
        if only and not any(task["id"].startswith(o) for o in only):
            continue
        tasks.append(task)
    return tasks


def append(name, row):
    RESULTS.mkdir(parents=True, exist_ok=True)
    with open(RESULTS / name, "a") as f:
        f.write(json.dumps(row) + "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arms", default="B,C,D")
    ap.add_argument("--rep", type=int, default=1)
    ap.add_argument("--model", default="terra")
    ap.add_argument("--work", default=str(Path.home() / "memory-pilot-work"))
    ap.add_argument("--tasks", default="")
    ap.add_argument("--validate", action="store_true")
    args = ap.parse_args()
    work = Path(os.path.expanduser(args.work))
    tasks = load_tasks([t for t in args.tasks.split(",") if t])
    if args.validate:
        for task in tasks:
            row = {"task": task["id"]}
            for version in ("base", "solution"):
                tree = work / f"{task['id']}-validate-{version}"
                fresh_tree(task, tree, version)
                row[version] = run_checks(task, tree)
                shutil.rmtree(tree, ignore_errors=True)
            row["valid"] = (not row["base"]["passed"]) and row["solution"]["passed"]
            append("validity.jsonl", row)
            print(json.dumps(row), flush=True)
        return
    template = os.environ.get("PILOT_AGENT_CMD", DEFAULT_CMD)
    done = set()
    runs = RESULTS / "runs.jsonl"
    if runs.exists():
        for line in runs.read_text().splitlines():
            r = json.loads(line)
            done.add((r["task"], r["arm"], r["rep"], r["model"]))
    for task in tasks:
        for arm in args.arms.split(","):
            key = (task["id"], arm, args.rep, args.model)
            if key in done:
                continue
            tree = work / f"{task['id']}-{arm}-r{args.rep}-{args.model}"
            fresh_tree(task, tree)
            prompt = prompt_for(task, arm)
            cmd = shlex.split(template.format(model=args.model, dir=str(tree)))
            start = time.time()
            try:
                agent = subprocess.run(cmd, input=prompt, capture_output=True,
                                       text=True, timeout=AGENT_TIMEOUT,
                                       cwd=tree)
                log, code, timed_out = agent.stdout, agent.returncode, False
            except subprocess.TimeoutExpired as e:
                log = (e.stdout or b"").decode() if isinstance(e.stdout, bytes) \
                    else (e.stdout or "")
                code, timed_out = None, True
            seconds = round(time.time() - start, 1)
            logs = RESULTS / "logs"
            logs.mkdir(parents=True, exist_ok=True)
            (logs / f"{tree.name}.jsonl").write_text(log)
            restore_checks(task, tree)
            check = run_checks(task, tree)
            row = {"task": task["id"], "arm": arm, "rep": args.rep,
                   "model": args.model, "agent_exit": code,
                   "agent_timeout": timed_out, "agent_seconds": seconds,
                   "resolved": check["passed"], "check": check,
                   **usage_from(log)}
            append("runs.jsonl", row)
            print(json.dumps(row), flush=True)
            shutil.rmtree(tree, ignore_errors=True)


if __name__ == "__main__":
    main()
