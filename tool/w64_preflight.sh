#!/bin/bash
# Checks the Wave 64 task table before the loop starts (and from the gate).
# Each check is a problem that already cost time in an earlier wave:
#   duplicate task ids (W55.T50), a brief that defers work to "later" without a
#   plan line (W55.T111, T113), a row without a brief or a DONE WHEN, a code row
#   queued before its test row, a row that spans too many files, a gate that
#   names a test file that does not exist (W56.35b), a full disk.
# Usage: tool/w64_preflight.sh        exit 0 clean, 1 with a list of problems
set -u
cd "$(dirname "$0")/.." || exit 1
TASKS=docs/plans/w64/tasks.tsv
PLAN=docs/plans/activity-plan.md
bash tool/disk_guard.sh || { echo "FAIL: disk guard"; exit 1; }
python3 - "$TASKS" "$PLAN" <<'PY'
import collections, csv, os, re, sys
tasks_path, plan_path = sys.argv[1:3]
problems = []
rows = list(csv.DictReader(open(tasks_path, encoding='utf-8'), delimiter='\t'))
plan = open(plan_path, encoding='utf-8').read()
section = plan[plan.index('\n## Wave 64'):]
plan_ids = re.findall(r'^- \[[ x]\] (W64\.[A-Za-z0-9]+) ', section, re.M)

for tid, n in collections.Counter(r['id'] for r in rows).items():
    if n > 1: problems.append(f'{tid}: {n} rows share this id in tasks.tsv')
for tid, n in collections.Counter(plan_ids).items():
    if n > 1: problems.append(f'{tid}: {n} plan lines share this id')

seen = set()
for r in rows:
    tid = r['id']
    if tid not in plan_ids:
        problems.append(f'{tid}: no plan line "- [ ] {tid} " in Wave 64')
    brief = r['brief']
    if not os.path.isfile(brief):
        problems.append(f'{tid}: brief {brief} is missing')
    else:
        text = open(brief, encoding='utf-8').read()
        if 'DONE WHEN:' not in text:
            problems.append(f'{tid}: brief has no "DONE WHEN:" line')
        m = re.search(r'^Not in this task:(.*)$', text, re.M)
        if not m:
            problems.append(f'{tid}: brief has no "Not in this task:" line')
        elif 'nothing is left for later' not in m.group(1):
            named = re.findall(r'W(?:4[0-9]|5[0-9]|6[0-4])\.[A-Za-z0-9]+', m.group(1))
            if not named:
                problems.append(f'{tid}: "Not in this task" names no plan id')
            for other in named:
                if not re.search(r'^- \[[ x]\] ' + re.escape(other) + ' ', plan, re.M):
                    problems.append(f'{tid}: "Not in this task" names {other}, which has no plan line')
        for other in re.findall(r'\blater\b[^.\n]*', text):
            pass  # wording is free; the "Not in this task" line is what is checked
    files = [f for f in r['files'].split(',') if f]
    if len(files) > 3:
        problems.append(f'{tid}: {len(files)} files in one row (limit 3): split it')
    if r['worker'] not in ('luna', 'terra', 'ornith', 'flint', 'claude', 'sonnet'):
        problems.append(f'{tid}: unknown worker {r["worker"]}')
    # Every test path a gate names must exist, or be written by this or an
    # earlier row (W56.35b named a file that was not there).
    for path in re.findall(r'(?<![\w/.])(test/[\w/.-]+\.dart)', r['gate']):
        made = any(path == f or f.endswith('/' + path) for q in rows[: rows.index(r) + 1] for f in q['files'].split(','))
        if not (made or os.path.exists(path) or os.path.exists('packages/anthorum_core/' + path)):
            problems.append(f'{tid}: the gate names {path}, which does not exist')
    if tid.endswith('b') and tid[:-1] not in seen:
        problems.append(f'{tid}: its test row {tid[:-1]} is not queued before it')
    seen.add(tid)

if problems:
    print('PREFLIGHT FAILED:')
    for p in problems: print(' -', p)
    sys.exit(1)
print(f'preflight ok: {len(rows)} rows, {len(plan_ids)} plan lines')
PY
