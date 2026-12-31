import sys, re, time, json
sys.path.insert(0, "tool")
import plan_check as p, roadmap as r, worker
t = r.TRACKER.read_text()
DONE = "FAST.77 SIM.12 OV.2 ID.62 RC.91 SIM.3 NU.18".split(); PART = "LV.6 GR.6 LSP.9 SH.21 WEB.4 UD.9 SH.16".split()
bare = lambda w: re.sub(r"\s*\((?:done )?20\d\d-\d\d-\d\d\b(?:[^()]|\([^()]*\))*\)\s*$", "", w)
tasks = {i: bare(w) for i, _, _, w in r.tracker_items(t).values() if i in DONE + PART}
commits = list(r.history()); folder = worker.HOME / time.strftime("plan-trial-%H%M%S")
work = p.work_for(tasks, commits)
# 1: first readers, 2: the other program tries to disprove, for all; 3: match by titles, ids taken out
ids = list(tasks); by = {i: "claude" if n % 2 else "codex" for n, i in enumerate(ids)}
one, who = p.read(p.READ, tasks, work, folder / "a", 2)
two, _ = p.read(p.DISPROVE + p.READ, tasks, work, folder / "b", 2, by)
print("task truth first second")
for i in ids:
    print(i, "done" if i in DONE else "partly", *(f"{x[i]['state']} ({x[i]['left'][:90]})" if i in x else "-" for x in (one, two)))
new = [c for c in commits if any(map(r.is_work, c[3])) and c[2].startswith("Merge pull")][:60]
strip = lambda m: re.sub(r"\(?\b[A-Z][\w-]*\.\w+\b\)?", "", r.title_of(m))
name, text = p.ask(p.MATCH + "\nMerged changes:\n" + "\n".join(f"{c} {strip(m)}: {', '.join(f[:6])}" for c, _, m, f in new)
  + "\n\nOpen tasks:\n" + "\n".join(f"{i}: {r.short(w)}" for i, w in {**p.open_tasks(t), **tasks}.items()), "claude", folder / "match")
titles = {c[0]: r.title_of(c[2]) for c in new}
print("match", name); [print(x.get("id"), x.get("commit"), titles.get(x.get("commit"))) for x in worker.rows(text)]
