#!/bin/bash
# Status table without an LLM: every wave with open lines, then the current
# wave's rows with worker, state and a rough ETA (median minutes per worker
# from the run logs; fixed guesses for sonnet/claude rows).
# Usage: tool/status_table.sh [--notify] [wave]   (default: highest wave dir)
# --notify also writes "$HOME/Library/Application Support/org.anthorum.app/dev/status/status.md" and posts a macOS notification.
set -u
cd "$(dirname "$0")/.." || exit 1
notify=0; [ "${1:-}" = --notify ] && { notify=1; shift; }
wave="${1:-$(ls -d docs/plans/w[0-9]*/ | sed 's#.*/w\([0-9]*\)/#\1#' | sort -n | tail -1)}"
out=$(python3 - "$wave" <<'PY'
import csv, datetime, glob, re, statistics, subprocess, sys
wave = sys.argv[1]
plan = open('docs/plans/activity-plan.md', encoding='utf-8').read()
now = datetime.datetime.now()
print(f'Status {now:%Y-%m-%d %H:%M}')
print()
print('| Wave | done | open |')
print('|---|---:|---:|')
for m in re.finditer(r'^## (Wave \d+)[^\n]*\n(.*?)(?=^## |\Z)', plan, re.M | re.S):
    body = m.group(2)
    d = len(re.findall(r'^\s*- \[x\]', body, re.M)); o = len(re.findall(r'^\s*- \[ \]', body, re.M))
    if o: print(f'| {m.group(1)} | {d} | {o} |')
mins = {}
for f in glob.glob('docs/plans/w*-runs.tsv'):
    for r in csv.DictReader(open(f, encoding='utf-8'), delimiter='\t'):
        w = {'gpt-6-luna': 'luna', 'gpt-6.1-terra': 'terra'}.get(r.get('model', ''), r.get('model', ''))
        try: mins.setdefault(w, []).append(float(r['minutes']))
        except (KeyError, ValueError, TypeError): pass
est = {w: max(2, statistics.median(v) + 2) for w, v in mins.items() if v}
est.setdefault('luna', 3); est.setdefault('terra', 5); est['sonnet'] = 15; est['claude'] = 20; est['haiku'] = 5
sec = re.search(rf'^## Wave {wave}\b.*?(?=^## |\Z)', plan, re.M | re.S)
lines = re.findall(rf'^- \[( |x)\] (W{wave}\.\w+) \(([^)]*)\) (.*)$', sec.group(0) if sec else '', re.M)
running = subprocess.run(['pgrep', '-f', 'codex exec'], capture_output=True).returncode == 0
# Lane summary: lane = the letter after "W<wave>." (A, B, C, ...).
lanes = {}
for box, tid, worker, text in lines:
    m = re.match(rf'W{wave}\.([A-Za-z]+)', tid)
    lane = m.group(1).upper() if m else '?'
    w = next((k for k in ('luna', 'terra', 'sonnet', 'haiku', 'claude') if k in worker), 'claude')
    d, n, left = lanes.get(lane, (0, 0, 0.0))
    lanes[lane] = (d + (box == 'x'), n + 1, left + (0 if box == 'x' else est.get(w, 10)))
print()
for lane, (d, n, left) in sorted(lanes.items()):
    print(f'wave {wave} lane {lane}: tasks {d}/{n} done, eta {round(left)} min')
print()
print(f'| W{wave} task | worker | state | ETA |')
print('|---|---|---|---|')
t = now; first_open = True; done = 0
for box, tid, worker, text in lines:
    w = next((k for k in ('luna', 'terra', 'sonnet', 'haiku', 'claude') if k in worker), 'claude')
    if box == 'x':
        done += 1; print(f'| {tid} {text[:48]} | {w} | done | |'); continue
    state = 'running' if first_open and running else ('waiting on user' if 'user decision' in worker else 'open')
    first_open = False
    t += datetime.timedelta(minutes=est.get(w, 10))
    print(f'| {tid} {text[:48]} | {w} | {state} | {t:%H:%M} |')
print()
print(f'SUMMARY W{wave} {done}/{len(lines)} done, finish ~{t:%H:%M}')
PY
)
echo "$out"
if [ "$notify" = 1 ]; then
  status_dir="$HOME/Library/Application Support/org.anthorum.app/dev/status"; mkdir -p "$status_dir" && echo "$out" > "$status_dir/status.md"
  summary="$(grep '^SUMMARY' <<<"$out" | cut -c9-); $(grep '^wave .* lane' <<<"$out" | sed 's/^wave [0-9]* //' | tr '\n' ';')"
  osascript -e "display notification \"$summary\" with title \"Anthorum status\" subtitle \"dev/status/status.md\"" 2>/dev/null
fi
