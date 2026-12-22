#!/usr/bin/env python3
"""Run stage 3 of the agent memory pilot (STAGE3-design.md).

  python3 tool/memory_pilot/run_stage3.py --validate --cli <anthorum> --work DIR
  python3 tool/memory_pilot/run_stage3.py --cli <anthorum> --work DIR --model haiku --rep 1-2

Conditions: N (task text only), R (+ `pilot-recall` over the task's decision
store), RE (+ `tool/explore.sh`, as AGENTS.md describes it), F (the 3
decisions recall ranks best for the task text, in the prompt). Every tree
carries the current AGENTS.md; N, R and F get it without its explore
section and without tool/explore.sh. Each run
gets a history-free copy of the base (run.fresh_tree), the agent works in it
headless, then the hidden checks are copied in and only the named cases run.
One JSON line per run in results/runs-stage3.jsonl; the agent log is kept
gzipped in results/logs-stage3/.
"""

import argparse
import gzip
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

import run

TEST_TIMEOUT = 15 * 60
AGENT_TIMEOUT = 25 * 60
# Codex as in stages 1-2 (writes only in the run folder); Claude Code as the
# fallback when Codex is at its limit, sandboxed to the run folder.
CODEX = ("codex exec --model {model} --sandbox workspace-write "
         "--skip-git-repo-check --json -C {dir} "
         "-c 'sandbox_workspace_write.writable_roots=[\"{flutter_cache}\"]' -")
DART_SDK = Path(shutil.which("flutter") or "flutter").resolve().parent / "cache/dart-sdk/bin"
CLAUDE = ("claude -p --model {model} --output-format stream-json --verbose "
          "--permission-mode acceptEdits --settings {settings}")
TOOLS = {
    "N": "",
    "R": "Memory: `pilot-recall [query]` prints decisions the user accepted "
         "earlier in this project. Use it if it helps.",
    "RE": "Memory: `pilot-recall [query]` prints decisions the user accepted "
          "earlier in this project. Use it if it helps.",
    "F": "",
}
HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent


def current_agents_md(tree, cond):
    """Today's AGENTS.md (and tool/explore.sh for RE): what a real agent
    gets. N, R and F get AGENTS.md without its explore section."""
    text = (REPO / "AGENTS.md").read_text()
    if cond != "RE":
        text = re.sub(r"## explore\n.*?(?=\n## |\Z)", "", text, flags=re.S)
        assert "explore" not in text
    else:
        (tree / "tool").mkdir(exist_ok=True)
        shutil.copy2(REPO / "tool/explore.sh", tree / "tool/explore.sh")
    (tree / "AGENTS.md").write_text(text)
    with open(tree / ".git/info/exclude", "a") as f:
        f.write(".anthorum-explore/\n")


def best_decisions(cli, vault, text, n=3):
    """The first n decisions `recall` returns for text, statement and why."""
    out = subprocess.run([cli, "recall", str(vault), text], capture_output=True,
                         text=True, check=True).stdout.splitlines()
    picked = []
    for line in out:
        m = re.match(r"- \[\w+\] (.*) · fact-\S+$", line)
        if m:
            if len(picked) == n:
                break
            picked.append([m.group(1)])
        elif picked and line.startswith("  why: "):
            picked[-1].append(line[2:])
    return picked


def check(task, tree):
    """Copy the hidden checks in and run only the named cases."""
    for path in task["check_tests"]:
        # A narrowed check kept in the task folder (round 2), else the
        # solution's own test file.
        own = run.TASKS / task["id"] / "check" / path
        data = own.read_bytes() if own.exists() else \
            run.git_bytes("show", f"{task['solution']}:{path}")
        (tree / path).parent.mkdir(parents=True, exist_ok=True)
        (tree / path).write_bytes(data)
    names = task.get("check_names") or []
    names = ["--name", "|".join(re.escape(n) for n in names)] if names else []
    first = task["check_tests"][0]
    if first.startswith("packages/"):
        pkg = "/".join(first.split("/")[:2])
        cwd, tool, files = tree / pkg, ["dart"], [p[len(pkg) + 1:] for p in task["check_tests"]]
    else:
        cwd, tool, files = tree, ["flutter"], task["check_tests"]
    start = time.time()
    try:
        if tool == ["flutter"] and "unorm_dart" not in (tree / "pubspec.yaml").read_text():
            # s3-02's check imports unorm_dart, which its solution added.
            subprocess.run(["flutter", "pub", "add", "unorm_dart:^0.3.2", "--offline"],
                           cwd=cwd, capture_output=True, timeout=TEST_TIMEOUT)
        subprocess.run([*tool, "pub", "get", "--offline"], cwd=cwd,
                       capture_output=True, timeout=TEST_TIMEOUT)
        r = subprocess.run([*tool, "test", "-r", "expanded", *names, *files],
                           cwd=cwd, capture_output=True, text=True,
                           timeout=TEST_TIMEOUT)
        out = (r.stdout + r.stderr).strip()
        tail = out.splitlines()[-1:] or [""]
        return {"passed": r.returncode == 0, "tail": tail[0][-200:], "output": out[-20000:],
                "seconds": round(time.time() - start, 1)}
    except subprocess.TimeoutExpired:
        return {"passed": False, "timeout": True,
                "seconds": round(time.time() - start, 1)}


def deps(task, tree):
    """Resolve packages before the agent starts: its sandbox cannot write
    the pub or Flutter caches, so without this it cannot run any test."""
    first = task["check_tests"][0]
    if first.startswith("packages/"):
        cwd, tool = tree / "/".join(first.split("/")[:2]), "dart"
    else:
        cwd, tool = tree, "flutter"
    subprocess.run([tool, "pub", "get", "--offline"], cwd=cwd,
                   capture_output=True, timeout=TEST_TIMEOUT)
    if tool == "flutter":
        # Build hooks (PDFium) download on the first test build, which the
        # sandbox cannot: build once here, running no test.
        subprocess.run(["flutter", "test", "--no-pub", *task["check_tests"],
                        "--plain-name", "pilot-no-such-test"], cwd=cwd,
                       capture_output=True, timeout=TEST_TIMEOUT)
    # The checkout's git commit must not show the resolved files as edits.
    subprocess.run(["git", "add", "-A"], cwd=tree, capture_output=True)
    subprocess.run(["git", "-c", "user.name=pilot", "-c", "user.email=pilot@local",
                    "commit", "-q", "-m", "deps"], cwd=tree, capture_output=True)


def tools_for(task, cond, run_dir, cli):
    """A vault with the task's decisions (R, RE) and the base map (RE), and
    pilot-recall / pilot-explore wrappers in run_dir/bin."""
    vault = run_dir / "vault"
    bin_dir = run_dir / "bin"
    bin_dir.mkdir(parents=True)
    if cond == "N":
        return bin_dir, None
    subprocess.run([cli, "init", str(vault)], check=True, capture_output=True)
    decisions = json.loads((run.TASKS / task["id"] / "decisions.json").read_text())
    for d in decisions:
        args = [cli, "facts", str(vault), "add", d["statement"],
                "--from", d["recorded_at"][:10]]
        if d.get("reason"):
            args += ["--reason", d["reason"]]
        subprocess.run(args, check=True, capture_output=True)
    recall = bin_dir / "pilot-recall"
    recall.write_text(f'#!/bin/sh\nexec {shlex.quote(cli)} recall '
                      f'{shlex.quote(str(vault))} "$@"\n')
    recall.chmod(0o755)
    if cond == "F":
        recall.unlink()
    return bin_dir, vault


def counts(cmd):
    return {"recall": "pilot-recall" in cmd, "explore": "explore.sh" in cmd,
            "tests": bool(re.search(r"\b(dart|flutter) (test|run test)\b", cmd))}


def tool_calls(log):
    calls = {"recall": 0, "explore": 0, "tests": 0, "bash": 0, "read": 0}
    for line in log.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        item = e.get("item") if isinstance(e.get("item"), dict) else {}
        if e.get("type") == "item.completed" and \
                item.get("type") == "command_execution":
            cmd = str(item.get("command", ""))
            for k, v in counts(cmd).items():
                calls[k] += v
            calls["bash"] += 1
            continue
        if e.get("type") != "assistant":
            continue
        for c in e.get("message", {}).get("content") or []:
            if not isinstance(c, dict) or c.get("type") != "tool_use":
                continue
            if c.get("name") == "Bash":
                cmd = c.get("input", {}).get("command", "")
                for k, v in counts(cmd).items():
                    calls[k] += v
                calls["bash"] += 1
            elif c.get("name") in ("Read", "Grep", "Glob"):
                calls["read"] += 1
    return calls


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cli", required=True, help="compiled anthorum CLI")
    ap.add_argument("--work", required=True)
    ap.add_argument("--agent", default="codex", choices=("codex", "claude"))
    ap.add_argument("--model", default="gpt-6.1-terra")
    ap.add_argument("--rep", default="1")
    ap.add_argument("--conds", default="N,R,RE,F")
    ap.add_argument("--out", default="runs-stage3.jsonl")
    ap.add_argument("--effort", help="Codex model_reasoning_effort (config default if unset)")
    ap.add_argument("--keep-failed", action="store_true",
                    help="keep the run folder of a failed check, to read why")
    ap.add_argument("--tasks", default="s3-")
    ap.add_argument("--validate", action="store_true")
    args = ap.parse_args()
    work = Path(args.work)
    work.mkdir(parents=True, exist_ok=True)
    tasks = run.load_tasks(args.tasks.split(","))
    if args.validate:
        for task in tasks:
            row = {"task": task["id"]}
            for version in ("base", "solution"):
                tree = work / f"{task['id']}-validate-{version}"
                run.fresh_tree(task, tree, version, give_tests=False)
                row[version] = {k: v for k, v in check(task, tree).items()
                                if k != "output"}
                shutil.rmtree(tree, ignore_errors=True)
            row["valid"] = not row["base"]["passed"] and row["solution"]["passed"]
            run.append("validity-stage3.jsonl", row)
            print(json.dumps(row), flush=True)
        return
    lo, _, hi = args.rep.partition("-")
    done = set()
    results = run.RESULTS / args.out
    if results.exists():
        for line in results.read_text().splitlines():
            r = json.loads(line)
            done.add((r["task"], r["cond"], r["rep"], r["model"]))
    settings = work / "agent-settings.json"
    settings.write_text(json.dumps({
        "sandbox": {"enabled": True, "autoAllowBashIfSandboxed": True,
                    "allowUnsandboxedCommands": False},
        "permissions": {
            "allow": ["Bash", "Read", "Edit", "Write", "Glob", "Grep",
                      # the Flutter wrapper updates its own cache
                      f"Edit({DART_SDK.parent.parent}/**)",
                      # Claude keeps the real HOME (its login), so the Dart
                      # and Flutter tools' own config folders are writable.
                      "Edit(~/.dart-tool/**)", "Edit(~/.dartServer/**)",
                      "Edit(~/.flutter)", "Edit(~/.flutter-devtools/**)",
                      "Edit(~/.config/flutter/**)",
                      "Edit(~/Library/Application Support/dart/**)"],
            "deny": ["Read(~/Documents/**)", "Read(~/Nextcloud/**)",
                     "Read(~/.tylog/**)", "WebFetch", "WebSearch"],
        },
    }))
    for rep in range(int(lo), int(hi or lo) + 1):
        for task in tasks:
            for cond in args.conds.split(","):
                key = (task["id"], cond, rep, args.model)
                if key in done:
                    continue
                run_dir = work / f"{task['id']}-{cond}-r{rep}"
                shutil.rmtree(run_dir, ignore_errors=True)
                tree = run_dir / "tree"
                run.fresh_tree(task, tree, give_tests=False)
                current_agents_md(tree, cond)
                deps(task, tree)
                bin_dir, vault = tools_for(task, cond, run_dir, args.cli)
                prompt = json.loads((run.TASKS / task["id"] / "hidden.json")
                                    .read_text())["text"]
                if TOOLS[cond]:
                    prompt += "\n\n" + TOOLS[cond]
                given = None
                if cond == "F":
                    given = best_decisions(args.cli, vault, prompt)
                    prompt += ("\n\nDecisions the user accepted earlier in this "
                               "project (the 3 that best match this task):\n" +
                               "\n".join("- " + "\n  ".join(d) for d in given))
                # The Dart and Flutter tools write config and telemetry under
                # HOME and the Flutter wrapper updates its cache: inside the
                # sandbox HOME is a folder of the tree (not committed), the
                # SDK's own dart comes first, and the cache is writable.
                home = tree / ".pilot-home"
                home.mkdir()
                with open(tree / ".git/info/exclude", "a") as f:
                    f.write(".pilot-home/\n")
                real_home = os.environ["HOME"]
                env = {**os.environ,
                       "HOME": str(home) if args.agent == "codex" else real_home,
                       "DART_SUPPRESS_ANALYTICS": "true",
                       "FLUTTER_SUPPRESS_ANALYTICS": "true",
                       "CODEX_HOME": os.environ.get("CODEX_HOME", f"{real_home}/.codex"),
                       "PUB_CACHE": os.environ.get("PUB_CACHE", f"{real_home}/.pub-cache"),
                       "ANTHORUM_CLI": args.cli,
                       "PATH": f"{bin_dir}:{DART_SDK}:{os.environ['PATH']}"}
                template = CODEX if args.agent == "codex" else CLAUDE
                cmd = shlex.split(template.format(
                    model=args.model, dir=tree, settings=settings,
                    flutter_cache=DART_SDK.parent.parent))
                if args.effort and args.agent == "codex":
                    cmd[-1:-1] = ["-c", f"model_reasoning_effort={args.effort}"]
                start = time.time()
                try:
                    a = subprocess.run(cmd, input=prompt, capture_output=True,
                                       text=True, timeout=AGENT_TIMEOUT,
                                       cwd=tree, env=env)
                    log, code, timed_out = a.stdout, a.returncode, False
                except subprocess.TimeoutExpired as e:
                    log = e.stdout.decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
                    code, timed_out = None, True
                seconds = round(time.time() - start, 1)
                usage = run.usage_from(log)
                if run.not_started(code, usage):
                    shutil.rmtree(run_dir, ignore_errors=True)
                    sys.exit(f"{run_dir.name}: agent did not start (exit {code}): "
                             f"{(a.stderr or '')[:300]}")
                logs = run.RESULTS / "logs-stage3"
                logs.mkdir(parents=True, exist_ok=True)
                with gzip.open(logs / f"{run_dir.name}-{args.model}.jsonl.gz", "wt") as f:
                    f.write(log)
                result = check(task, tree)
                row = {"task": task["id"], "cond": cond, "rep": rep,
                       "model": args.model, "effort": args.effort,
                       "agent": args.agent, "agent_exit": code,
                       "agent_timeout": timed_out, "agent_seconds": seconds,
                       "resolved": result["passed"],
                       "check": {k: v for k, v in result.items() if k != "output"},
                       "calls": tool_calls(log), **usage}
                if given is not None:
                    decisions = json.loads((run.TASKS / task["id"] / "decisions.json").read_text())
                    deciding = next(d["statement"] for d in decisions if d.get("deciding"))
                    row["given_deciding"] = any(d[0] == deciding for d in given)
                run.append(args.out, row)
                print(json.dumps(row), flush=True)
                if result["passed"] or not args.keep_failed:
                    shutil.rmtree(run_dir, ignore_errors=True)
                else:
                    (run_dir / "check.txt").write_text(result.get("output", ""))


if __name__ == "__main__":
    main()
