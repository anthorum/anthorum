"""What the explorer writes about a run: progress.log while it goes on, explore.md and routes.json at its end."""
import json
import math
import time

import explorer_pages as pages
import explorer_run as run
import explorer_ways as ways


def pressed_now():
    """Really pressed; "gone" (twice not on the page any more) is not a press, though it was counted as one
    until 2026-12-22."""
    return sum(r != "gone" for s in run.cov["states"].values() for r in s["tried"].values())


def gained():
    return len(run.cov["states"]) + sum(len(s["tried"]) for s in run.cov["states"].values())


def step_line(sig, pressed, took, expected, note=""):
    """progress.log: one line per step, for whoever watches the run."""
    now = time.time()
    counts = [len(pages.todo(s)) for s in run.cov["states"].values()]
    if run.GROUP and not run.content_turn:  # content still to come: up to EXAMPLES of each kind
        ahead_of = {}
        for sig_, s in run.cov["states"].items():
            for k in s["elements"]:
                if k not in s["tried"] and pages.how_of(k) != "edit" and pages.is_content(s["elements"][k]) and not pages.skipped(s["elements"][k]):
                    ahead_of[pages.content_kind(sig_, k)] = ahead_of.get(pages.content_kind(sig_, k), 0) + 1
        counts.append(sum(min(n, max(1, pages.EXAMPLES - len(pages.examples.get(kind, [])))) for kind, n in ahead_of.items() if not pages.enough(kind)))
    ahead = sum(math.ceil(c / run.STEP_PRESSES) for c in counts)
    pace = (now - run.steps["began"]) / max(run.timing["presses"], 1)
    eta = time.strftime("%H:%M", time.localtime(now + sum(counts) * pace))
    with (run.out / "progress.log").open("a", encoding="utf-8") as f:
        f.write(f"{time.strftime('%H:%M:%S', time.localtime(now))} step {run.steps['n']}/{run.steps['n'] + ahead} "
                f"{run.cov['states'][sig]['name'][:4]} {pressed} presses in {took:.0f} s (expected {expected:.0f}); total "
                f"{run.timing['presses']} presses, {len(counts)} screens, {sum(counts)} left, ETA {eta} for what is known now{note}\n")


def write(ended):
    """The report of the whole run; `ended` says why it stopped."""
    spent = time.time() - run.timing["started"]
    timing_line = (f"Where the time went this run: {spent / 60:.0f} min, {run.timing['presses']} presses "
                   f"({60 * run.timing['presses'] / max(spent, 1):.1f}/min); screen dumps {run.timing['dumps']} x "
                   f"{run.timing['dump_s'] / max(run.timing['dumps'], 1):.1f} s = {100 * run.timing['dump_s'] / max(spent, 1):.0f}%; "
                   f"relaunches {run.timing['relaunches']} = {100 * run.timing['relaunch_s'] / max(spent, 1):.0f}% "
                   "(a relaunch's own dumps count in both).\n")
    run.cov.setdefault("timings", []).append({k: round(v, 1) for k, v in run.timing.items()})
    found = sum(len(s["elements"]) for s in run.cov["states"].values())
    tried = pressed_now()
    # The number that counts: different buttons, one that is on many pages (a tab, Back) once. Everything not
    # pressed counts as not pressed, also what was skipped on purpose (owner, 2026-12-22).
    buttons = {}
    for s in run.cov["states"].values():
        for k in s["elements"]:
            b = (s["gids"].get(pages.base(k)), pages.how_of(k))
            buttons[b] = buttons.get(b, False) or s["tried"].get(k, "gone") != "gone"
    different, done_different = len(buttons), sum(buttons.values())
    unreached = sum(1 for s in run.cov["states"].values() if any(n >= 3 for n in s.get("missed", {}).values()))
    pct = 100 * done_different / max(different, 1)
    run.cov["coverage_pct"] = round(pct, 1)
    run.save()
    start = next(iter(run.cov["states"]), None)
    left = []  # everything not pressed, with the reason
    for sig, st in run.cov["states"].items():
        for k, v in st["elements"].items():
            if k in st["tried"]:
                why = "no longer on the page" if st["tried"][k] == "gone" else None
            elif pages.skipped(v):
                why = "risky: it could end the test, open another app or play sound, or reach outside the test vault"
            elif not run.REPEATS and v in run.cov.get("leaves_app", []):
                why = "opens another Android app, tried once elsewhere"
            elif run.GROUP and pages.how_of(k) != "edit" and pages.is_content(v) and pages.enough(pages.content_kind(sig, k)):
                why = "note content: enough examples of this kind were pressed on this kind of page"
            elif not run.REPEATS and pages.alike(st, k):
                why = "the same button or kind of row gave the same result twice"
            else:
                why = "no known way to the page" if ways.route(start, sig) is None else "the page could not be reached again" \
                    if any(n >= 3 for n in st.get("missed", {}).values()) else ended
                if run.cov.get("shared", {}).get(f"{st['gids'].get(pages.base(k))}\t{pages.how_of(k)}"):
                    why += ", but the same button was pressed on another page"
            if why:
                left.append((why, st["name"], v))
    dead = [(s["name"], s["elements"][k]) for s in run.cov["states"].values()
            for k, v in s["tried"].items() if v == "no change"]
    lines = [f"# Explorer: {pct:.0f}% of the different buttons pressed\n",
             f"{done_different} of {different} different buttons (one that is on many pages counts once); "
             f"{tried} of {found} when every button on every page counts. {len(run.cov['states'])} screen states, "
             f"{unreached} given up, {run.cov['runs']} runs.\n",
             f"Ended because {ended}.\n",
             timing_line,
             f"## Crashes ({len(run.cov['crashes'])})\n", "| State | Element | Log |", "|---|---|---|"]
    lines += [f"| {c['state']} | {c['element']} | {c['log'][0][:120]} |" for c in run.cov["crashes"]]
    if run.targets:
        unseen = run.flows_left()
        lines += [f"\n## Features {', '.join(run.FEATURES)}: {len(run.targets) - len(unseen)} of {len(run.targets)} flows seen\n"]
        lines += [f"- not seen: {fid} \"{run.targets[fid]}\"" for fid in unseen]
    lines += [f"\n## Stuck ({len(run.cov.get('stuck', []))})\n", "| State | Why | After |", "|---|---|---|"]
    lines += [f"| {c['state']} | {c['why']} | {c['at'] // 60} min |" for c in run.cov.get("stuck", [])]
    lines += [f"\n## Left the app ({len(run.cov['left_app'])})\n", "| State | Element | Now in front |", "|---|---|---|"]
    lines += [f"| {c['state']} | {c['element']} | {c['front']} |" for c in run.cov["left_app"][:50]]
    lines += [f"\n## Pressed, nothing changed ({len(dead)})\n",
              "A toggle or a copy action can be fine; a button that does nothing is a finding.\n",
              "| State | Element |", "|---|---|"]
    lines += [f"| {n} | {l} |" for n, l in dead[:150]]
    reasons = {}
    for why, name, label in left:
        reasons.setdefault(why, []).append((name, label))
    lines += [f"\n## Not pressed ({len(left)})\n", "| Reason | Count |", "|---|---|"]
    lines += [f"| {why} | {len(v)} |" for why, v in sorted(reasons.items(), key=lambda r: -len(r[1]))]
    for why, items in reasons.items():
        if not why.startswith("the same"):
            lines += [f"\n### {why}\n", *(f"- {n}: {l or '(no name)'}" for n, l in items)]
    # how to get to every screen from the start: the presses of the shortest known way, in words
    routes = {}
    for sig, st in run.cov["states"].items():
        way, at, run.steps = ways.route(start, sig), start, []
        for key, how, *more in way or []:
            run.steps.append({"screen": run.cov["states"][at]["name"], "press": "Back" if key == ways.BACK else "Scroll down" if key == ways.SCROLL else run.cov["states"][at]["elements"].get(key, key), "how": how, "key": key})
            at = run.cov["edges"][at]["\t".join((key, how, *more))]
        routes[st["name"]] = {"heading": st["ident"]["heading"] or st["ident"]["selected"], "steps": run.steps if way is not None else None}
    (run.out / "routes.json").write_text(json.dumps(routes, indent=1, ensure_ascii=False), encoding="utf-8")
    (run.out / "explore.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"explorer: {pct:.0f}% of {different} different buttons over {len(run.cov['states'])} states")
