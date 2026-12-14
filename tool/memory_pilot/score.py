#!/usr/bin/env python3
"""Score the agent memory pilot against the pre-registered rules.

Reads results/validity.jsonl and results/runs.jsonl, keeps valid tasks only,
and prints per arm: resolved, rescued and harmed against arm B, tokens,
steps, plus the stop-rule verdict from PREREGISTRATION.md. Results are per
task; repeats are averaged per task (a task counts as resolved in an arm
when at least half of its runs resolved). Each model is scored on its own:
arms are never compared across models.

  score.py                         stage 1 (runs.jsonl)
  score.py --stage 2               stage 2 (runs-stage2.jsonl, chosen tasks)
  score.py --calibration [--write] stage 2 calibration: which tasks to keep

Calibration rule (PREREGISTRATION.md, "Stage 2"): a valid task is kept when
arm B solved it in at least one and not all of its calibration runs (1 or 2
of 3). --write saves the list to results/stage2_tasks.json, which run.py
--stage 2 requires; commit it before the stage 2 runs.
"""

import argparse
import json
import statistics
import sys
from collections import defaultdict
from pathlib import Path

RESULTS = Path(__file__).resolve().parent / "results"


def rows(name):
    path = RESULTS / name
    if not path.exists():
        return []
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()]


def calibration(valid, write):
    by = defaultdict(list)
    for r in rows("calibration.jsonl"):
        if r["task"] in valid and r["arm"] == "B":
            by[(r["model"], r["task"])].append(r["resolved"])
    if not by:
        print("No calibration runs yet.")
        return 1
    models = sorted({m for m, _ in by})
    if len(models) > 1:
        print("Calibration runs from more than one model: " + ", ".join(models))
        return 1
    keep = []
    print("task           solved/runs  keep")
    for (_, task), res in sorted(by.items()):
        ok = 0 < sum(res) < len(res)
        if ok:
            keep.append(task)
        print(f"{task:14} {sum(res):>3}/{len(res):<7}  {'yes' if ok else '-'}")
    short = [t for (_, t), res in by.items() if len(res) < 3]
    print(f"\nKept {len(keep)} of {len(by)} tasks (model {models[0]}).")
    if short:
        print("Fewer than 3 runs: " + ", ".join(sorted(short)))
    if len(keep) < 16:
        print("Fewer than 16 tasks kept: add tasks before stage 2 (rule V2).")
    if write:
        (RESULTS / "stage2_tasks.json").write_text(json.dumps(
            {"model": models[0], "tasks": keep}, indent=2) + "\n")
        print("Wrote results/stage2_tasks.json")
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stage", type=int, default=1, choices=(1, 2))
    ap.add_argument("--calibration", action="store_true")
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()
    valid = {r["task"] for r in rows("validity.jsonl") if r.get("valid")}
    if args.calibration:
        return calibration(valid, args.write)
    name = "runs.jsonl"
    if args.stage == 2:
        name = "runs-stage2.jsonl"
        chosen = RESULTS / "stage2_tasks.json"
        if not chosen.exists():
            print("No results/stage2_tasks.json yet (score.py --calibration --write).")
            return 1
        plan = json.loads(chosen.read_text())
        valid &= set(plan["tasks"])
    runs = [r for r in rows(name) if r["task"] in valid]
    if args.stage == 2 and plan.get("arm_b_from") == "calibration.jsonl":
        # Deviation 2026-12-14: no task was selected on the calibration, so
        # its arm B runs are the stage 2 arm B runs (PREREGISTRATION.md).
        runs = [r for r in runs if r["arm"] != "B"] + [
            r for r in rows("calibration.jsonl")
            if r["task"] in valid and r["arm"] == "B" and r["model"] == plan["model"]]
    if not runs:
        print("No runs on valid tasks yet.")
        return 1
    for model in sorted({r["model"] for r in runs}):
        print(f"== model {model}")
        score([r for r in runs if r["model"] == model], valid)
        print()
    return 0


def score(runs, valid):
    by = defaultdict(list)
    for r in runs:
        by[(r["task"], r["arm"])].append(r)
    arms = sorted({r["arm"] for r in runs})
    tasks = sorted({r["task"] for r in runs})
    solved = {
        (t, a): sum(r["resolved"] for r in by[(t, a)]) * 2 >= len(by[(t, a)])
        for (t, a) in by
    }
    common = [t for t in tasks if all((t, a) in by for a in arms)]
    print(f"Valid tasks: {len(valid)}; tasks with every arm: {len(common)}")
    print("arm  resolved  rescued_vs_B  harmed_vs_B  in_tokens(med)  out_tokens(med)  steps(med)")
    summary = {}
    for a in arms:
        res = sum(solved[(t, a)] for t in common)
        rescued = harmed = 0
        if a != "B" and "B" in arms:
            rescued = sum(solved[(t, a)] and not solved[(t, "B")] for t in common)
            harmed = sum(solved[(t, "B")] and not solved[(t, a)] for t in common)
        all_runs = [r for t in common for r in by[(t, a)]]
        med = lambda k: statistics.median([r.get(k, 0) for r in all_runs]) if all_runs else 0
        summary[a] = {"resolved": res, "rescued": rescued, "harmed": harmed}
        print(f"{a:4} {res:8}  {rescued:12}  {harmed:11}  {med('input_tokens'):14}  "
              f"{med('output_tokens'):15}  {med('steps'):10}")
    if {"B", "C", "D"} <= set(arms):
        b, c, d = summary["B"], summary["C"], summary["D"]
        print()
        if len(valid) < 16:
            print("Verdict: fewer than 16 valid tasks; report only, no decision (rule V).")
        elif d["resolved"] < b["resolved"]:
            print("Verdict: checked memory lowers success; stop memory feature work (rule S1).")
        elif d["harmed"] > d["rescued"]:
            print("Verdict: checked memory harms more than it rescues; stop (rule S2).")
        elif d["harmed"] >= c["harmed"] and c["harmed"] > 0:
            print("Verdict: source checks do not reduce harm; do not extend checks (rule S3).")
        else:
            print("Verdict: continue to the next step (rule G): repeat with the second model, then AMS.5.")


if __name__ == "__main__":
    sys.exit(main())
