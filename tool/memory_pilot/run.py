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

Stage 2 (PREREGISTRATION.md, "Stage 2"): --stage 2 hides the tests. The tree
is the plain base and the prompt is tasks/<id>/hidden.json (task text plus the
signatures the checks call; built by stage2.py). Checks are unchanged. Runs go
to runs-stage2.jsonl. The calibration that picks the stage 2 tasks:

  python3 tool/memory_pilot/run.py --stage 2 --calibrate --rep 1-3 --model terra
  python3 tool/memory_pilot/score.py --calibration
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


def fresh_tree(task, target, version="base", give_tests=True):
    if target.exists():
        shutil.rmtree(target)
    target.mkdir(parents=True)
    archive = subprocess.run(
        ["git", "archive", task[version]], cwd=ROOT, capture_output=True, check=True
    ).stdout
    subprocess.run(["tar", "-x", "-C", str(target)], input=archive, check=True)
    if version == "base" and give_tests:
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


def prompt_for(task, arm, stage=1):
    folder = TASKS / task["id"]
    if stage == 2:
        parts = [json.loads((folder / "hidden.json").read_text())["text"]]
    else:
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


CLAUDE_INPUT_KEYS = ("input_tokens", "cache_creation_input_tokens",
                     "cache_read_input_tokens")


def usage_from(log_text):
    """Best-effort token and step counts from the agent's JSON event log.

    Claude Code stream-json writes its totals only in the final `result`
    event, which a run cut by the timeout never writes. Then the totals are
    summed from the per-message usage of the `assistant` events (one message
    can span several events with the same id; the last one counts).
    """
    tokens_in = tokens_out = steps = 0
    result_seen = False
    per_message = {}
    for line in log_text.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        flat = json.dumps(e)
        if isinstance(e, dict) and e.get("type") == "result" \
                and isinstance(e.get("usage"), dict):
            # count cached prompt tokens as input, like Codex does
            u = e["usage"]
            tokens_in = max(tokens_in, sum(int(u.get(k) or 0) for k in CLAUDE_INPUT_KEYS))
            tokens_out = max(tokens_out, int(u.get("output_tokens") or 0))
            result_seen = True
            continue
        if isinstance(e, dict) and e.get("type") == "assistant" \
                and isinstance(e.get("message"), dict):
            msg = e["message"]
            u = msg.get("usage")
            if isinstance(u, dict):
                per_message[msg.get("id") or len(per_message)] = (
                    sum(int(u.get(k) or 0) for k in CLAUDE_INPUT_KEYS),
                    int(u.get("output_tokens") or 0))
            steps += sum(1 for c in msg.get("content") or []
                         if isinstance(c, dict) and c.get("type") == "tool_use")
            continue
        if re.search(r'"type": "(exec_command|command|tool_call|function_call|tool_use)', flat) \
                or '"command_execution"' in flat:
            steps += 1
        for key, value in re.findall(r'"(input_tokens|output_tokens)": (\d+)', flat):
            if key == "input_tokens":
                tokens_in = max(tokens_in, int(value))
            else:
                tokens_out = max(tokens_out, int(value))
    if per_message and not result_seen:
        tokens_in = sum(i for i, _ in per_message.values())
        tokens_out = sum(o for _, o in per_message.values())
    return {"input_tokens": tokens_in, "output_tokens": tokens_out, "steps": steps,
            "usage_from": "result" if result_seen
            else ("messages" if per_message else "events")}


def not_started(code, usage):
    """An agent that exited with an error and used no tokens never worked on
    the task (stage 1's Codex usage limit: exit 1, 0 tokens, a few seconds)."""
    return code not in (0, None) and not usage["input_tokens"]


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
    ap.add_argument("--rep", default="1", help="a repeat number or a range, 1-3")
    ap.add_argument("--stage", type=int, default=1, choices=(1, 2))
    ap.add_argument("--calibrate", action="store_true",
                    help="stage 2 calibration: arm B only, into calibration.jsonl")
    ap.add_argument("--results", default="",
                    help="results file (default runs.jsonl, stage 2 runs-stage2.jsonl)")
    ap.add_argument("--model", default="terra")
    ap.add_argument("--work", default=str(Path.home() / "memory-pilot-work"))
    ap.add_argument("--tasks", default="")
    ap.add_argument("--validate", action="store_true")
    args = ap.parse_args()
    if args.calibrate:
        if args.stage != 2:
            ap.error("--calibrate needs --stage 2")
        args.arms = "B"
    lo, _, hi = args.rep.partition("-")
    reps = list(range(int(lo), int(hi or lo) + 1))
    results_name = args.results or ("calibration.jsonl" if args.calibrate else
                                    "runs-stage2.jsonl" if args.stage == 2 else
                                    "runs.jsonl")
    work = Path(os.path.expanduser(args.work))
    tasks = load_tasks([t for t in args.tasks.split(",") if t])
    if args.stage == 2 and not args.calibrate and not args.validate:
        chosen = RESULTS / "stage2_tasks.json"
        if not chosen.exists():
            sys.exit("stage 2 runs need results/stage2_tasks.json "
                     "(score.py --calibration --write)")
        keep = set(json.loads(chosen.read_text())["tasks"])
        tasks = [t for t in tasks if t["id"] in keep]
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
    runs = RESULTS / results_name
    if runs.exists():
        for line in runs.read_text().splitlines():
            r = json.loads(line)
            done.add((r["task"], r["arm"], r["rep"], r["model"]))
    plan = [(task, arm, rep) for rep in reps for task in tasks
            for arm in args.arms.split(",")]
    for task, arm, rep in plan:
        key = (task["id"], arm, rep, args.model)
        if key in done:
            continue
        tree = work / f"{task['id']}-{arm}-r{rep}-{args.model}-s{args.stage}"
        fresh_tree(task, tree, give_tests=args.stage == 1)
        prompt = prompt_for(task, arm, args.stage)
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
        usage = usage_from(log)
        if not_started(code, usage):
            # The agent never started (a usage limit, a bad command): not a
            # task result. Keep its output aside and stop; a rerun of the
            # same command skips the finished runs.
            aside = RESULTS / "logs-not-started"
            aside.mkdir(parents=True, exist_ok=True)
            (aside / f"{tree.name}.jsonl").write_text(log + (agent.stderr or ""))
            shutil.rmtree(tree, ignore_errors=True)
            sys.exit(f"{tree.name}: the agent did not start (exit {code}, "
                     f"0 tokens); stopped. Output in {aside}. Rerun the same "
                     "command later.")
        logs = RESULTS / "logs"
        logs.mkdir(parents=True, exist_ok=True)
        (logs / f"{tree.name}.jsonl").write_text(log)
        restore_checks(task, tree)
        check = run_checks(task, tree)
        row = {"task": task["id"], "arm": arm, "rep": rep,
               "stage": args.stage, "model": args.model, "agent_exit": code,
               "agent_timeout": timed_out, "agent_seconds": seconds,
               "resolved": check["passed"], "check": check,
               **usage}
        append(results_name, row)
        print(json.dumps(row), flush=True)
        shutil.rmtree(tree, ignore_errors=True)


if __name__ == "__main__":
    main()
