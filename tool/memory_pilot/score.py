#!/usr/bin/env python3
"""Score the agent memory pilot against the pre-registered rules.

Reads results/validity.jsonl and results/runs.jsonl, keeps valid tasks only,
and prints per arm: resolved, rescued and harmed against arm B, tokens,
steps, plus the stop-rule verdict from PREREGISTRATION.md. Results are per
task; repeats are averaged per task (a task counts as resolved in an arm
when at least half of its runs resolved). Each model is scored on its own:
arms are never compared across models.
"""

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


def main():
    valid = {r["task"] for r in rows("validity.jsonl") if r.get("valid")}
    runs = [r for r in rows("runs.jsonl") if r["task"] in valid]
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
