"""How the explorer gets from one screen of the app to another: the presses it knows, and hand-written ways."""
import json
import re
import time
from pathlib import Path

import explorer_device as device
import explorer_pages as pages
import explorer_run as run

BACK = "BACK"
SCROLL = "SCROLL"  # a page that shows other buttons further down can look like another screen


def add_edge(frm, key, how, to):
    """A press that leads to different pages (a row, a tab with memory) keeps every one of them: when ways
    were forgotten after two surprises, 67 of 194 pages could not be reached any more (2026-12-22)."""
    if frm and to and frm != to:
        ways, step = run.cov.setdefault("edges", {}).setdefault(frm, {}), f"{key}\t{how}"
        if key == BACK:
            ways[step] = to
        elif to not in [t for w, t in ways.items() if w.split("\t")[:2] == [key, how]]:
            n = sum(w.split("\t")[:2] == [key, how] for w in ways)
            ways[f"{step}\t{n}" if n else step] = to


def learn_back(frm, to):
    """Where Back led from this screen; one that closes the app is not left that way again."""
    run.cov.setdefault("edges", {}).setdefault(frm, {}).pop(f"{BACK}\ttap", None)
    if to is None:
        run.cov["states"][frm]["quits"] = True
    else:
        add_edge(frm, BACK, "tap", to)


def ways_from(here, avoid=()):
    """Every screen that known presses lead to: {screen: the shortest way, [(key, how)]}. `avoid` holds the
    (screen, step) pairs that just did not work."""
    ways, queue = {here: []}, [here]
    for at in queue:
        for step, to in run.cov.get("edges", {}).get(at, {}).items():
            if to not in ways and (at, step) not in avoid:
                ways[to] = ways[at] + [tuple(step.split("\t"))]
                queue.append(to)
    return ways


def route(here, target, avoid=()):
    """The shortest way without the presses that failed the last two times; only if there is none, with them."""
    bad = {tuple(k.split("\t", 1)) for k, n in run.cov.get("lost", {}).items() if n >= 2}
    way = ways_from(here, bad.union(avoid)).get(target)
    return ways_from(here, avoid).get(target) if way is None else way


def borrowed(els, target, used=()):
    """The press on this screen that led towards `target` from other screens (a tab, Search): a screen
    whose own buttons were all skipped as known has no ways of its own, and the explorer reopened
    the app there 50 times (2026-12-21)."""
    names, best = {st["name"]: sig for sig, st in run.cov["states"].items()}, None
    for e in els:
        if e["key"] in used:
            continue
        results = run.cov.get("shared", {}).get(f"{e['gid']}\ttap", [])
        to = names.get(results[-1][3:]) if len(results) >= 2 and results[-1] == results[-2] else None
        way = route(to, target) if to else None
        if way is not None and (best is None or len(way) < best[0]):
            best = (len(way), e, to)
    return best and best[1:]


def go(target, here, els):
    """Get to `target` by known presses, Back and the tabs; the app is reopened only when lost.
    Returns (screen it is on, its elements)."""
    backs, lent, avoid, used, been = 0, 0, set(), {}, []
    for _ in range(14):
        if here == target:
            return here, els
        way = route(here, target, avoid) if here else None
        if been.count(here) >= 3:
            break  # going in a circle
        frm = here
        # only Back is known here (the Library keeps its last view, and went start page, Library, Back in a circle,
        # 2026-12-23): first a button that led nearer from another screen, each once
        if way and way[0][0] == BACK and lent < 5 and (hop := borrowed(els, target, used.get(here, ()))) \
                and (been.count(here) or len(route(hop[1], target)) + 1 < len(way)):
            way = None
        been.append(here)
        if way:
            (key, how), step = way[0][:2], "\t".join(way[0])
            expected = run.cov["edges"][here][step]
            e = next((x for x in els if x["key"] == key), None)
            if key not in (BACK, SCROLL) and e is None:
                avoid.add((here, step))  # not on the screen now
                run.cov.setdefault("lost", {})[f"{here}\t{step}"] = run.cov.get("lost", {}).get(f"{here}\t{step}", 0) + 1
                continue
            device.back() if key == BACK else device.scroll() if key == SCROLL else device.press(e, how)
            here, els = device.look()
            run.log_step("back" if key == BACK else "scroll" if key == SCROLL else "go", frm, here, e, how)
            if key == BACK and here != expected:
                learn_back(frm, here)
            elif here != expected:
                avoid.add((frm, step))
                add_edge(frm, key, how, here)
                run.cov.setdefault("lost", {})[f"{frm}\t{step}"] = run.cov.get("lost", {}).get(f"{frm}\t{step}", 0) + 1
            else:
                run.cov.get("lost", {}).pop(f"{frm}\t{step}", None)
        elif here and lent < 5 and (hop := borrowed(els, target, used.get(here, ()))):
            lent += 1
            used.setdefault(here, set()).add(hop[0]["key"])
            device.press(hop[0], "tap")
            here, els = device.look()
            run.log_step("go", frm, here, hop[0], "tap")
            if here == hop[1]:
                add_edge(frm, hop[0]["key"], "tap", here)
        elif here is None and not run.DESK:  # the app is behind another one: bring it to the front as it is
            if backs >= 4:
                break
            backs = 4
            device.launch()
            here, els = device.look()
            run.log_step("front", None, here)
        elif backs < 4 and not quits(here):
            backs += 1
            before = run.content
            device.back()
            here, els = device.look()
            run.log_step("back", frm, here)
            if here == frm and run.content == before:
                backs = 4  # Back does nothing here
            learn_back(frm, here)
        else:
            break
    if here == target:
        return here, els
    if here != next(iter(run.cov["states"])) or run.typed != run.reset_at:  # on the start page already: the same walk without 24 s
        device.relaunch()
        here, els = device.look()
        run.log_step("reopen", None, here)
    for _ in range(run.max_depth):
        way = route(here, target, avoid) if here else None
        e = next((x for x in els if way and x["key"] == way[0][0]), None)
        scrolls = bool(way) and way[0][0] == SCROLL
        if not e and not scrolls:
            break
        frm = here
        device.scroll() if scrolls else device.press(e, way[0][1])
        here, els = device.look()
        run.log_step("scroll" if scrolls else "go", frm, here, e, way[0][1])
    return here, els


def quits(sig):
    """Back on this screen closes the app (seen once), so it is not pressed there again."""
    return bool(sig and run.cov["states"][sig].get("quits"))


# --ways FILE: hand-written ways, [{"name", "steps"}]. The Library and Search keep their last view and search, so a way
# recorded earlier ends on another look of the page (100 pages not reached, 2026-12-23). A step is a regex for a
# label, "section:X", "view:X" (Library) or "?regex" (only if it is there). Read again before every way.
sweep = {"root": None, "again": 0, "turns": 0}
SECTIONS = r"Notes|Articles|Screenshots|Tasks|Calendar|Audio|Boards"


def walk_way(steps):
    here, els = device.look()
    for _ in range(5):  # a page with the tabs first
        if any(re.match(r"Journal Tab", e["label"]) for e in els):
            break
        device.back()
        here, els = device.look()
        run.log_step("back", None, here)
        if here is None:
            break
    if not any(re.match(r"Journal Tab", e["label"]) for e in els):
        device.relaunch()
        here, els = device.look()
        run.log_step("reopen", None, here)
    for step in steps:
        if step == "scroll":
            device.scroll()
            here, els = device.look()
            continue
        if step.startswith("type:"):  # into the first field of the page, over what is there
            field = next((e for e in els if e["edit"]), None)
            if not field:
                return here, els, step
            device.touch("tap", str(field["x"]), str(field["y"]))
            time.sleep(1)
            device.touch("keyevent", "KEYCODE_MOVE_END", *["67"] * 40)
            device.touch("text", step[5:].replace(" ", "%s"))
            time.sleep(3)
            here, els = device.look()
            continue
        kind, _, what = step.partition(":") if step.startswith(("section:", "view:")) else ("", "", step.lstrip("?"))
        if kind:  # the button that shows the one in use opens the list; the choice is lowest on the screen
            now = r"(%s)$" % SECTIONS if kind == "section" else r"View: "
            opener = min((e for e in els if re.match(now, e["label"])), key=lambda e: e["y"], default=None)
            for _ in range(3):  # the Library can open on a page inside it: Back to its list
                if opener or here is None or quits(here):
                    break
                device.back()
                here, els = device.look()
                run.log_step("back", None, here)
                opener = min((e for e in els if re.match(now, e["label"])), key=lambda e: e["y"], default=None)
            if not opener:
                return here, els, step
            device.press(opener, "tap")
            frm, (here, els) = here, device.look()
            run.log_step("go", frm, here, opener, "tap")
        # the page may be scrolled: up to 4 pages down for a label that is not there
        for down in range(5):
            found = [e for e in els if re.match(what + "$" if kind else what, e["label"])]
            if found or step.startswith("?") or kind or not device.scroll():
                break
            here, els = device.look()
        if not found:
            if step.startswith("?"):
                continue
            return here, els, step
        e = max(found, key=lambda e: e["y"]) if kind else found[0]
        device.press(e, "tap")
        frm, (here, els) = here, device.look()
        run.log_step("go", frm, here, e, "tap")
        if here is None:
            device.back_in_app()
            here, els = device.look()
            return here, els, step
    return here, els, None


def way_phase(sig, tries=3):
    """What is left on an open page: the buttons first, then its fields, None when nothing is."""
    state = run.cov["states"][sig]
    if pages.misses(state, "new") < tries and (pages.new_buttons(state, "new") or not state.get("scrolled")):
        return "new"
    return "edit" if pages.misses(state, "edit") < tries and pages.new_buttons(state, "edit") else None


def next_way(here):
    """The page to visit now while a hand-written way is open, else opens the next way: (here, els) or None at the end."""
    def left(sig, tries=3):
        return sig and way_phase(sig, tries)
    if sweep["root"] and sweep["turns"] < 12 and left(here):
        sweep["turns"] += 1
        return device.look()
    ways = json.loads(Path(run.WAYS_FILE).read_text(encoding="utf-8"))
    done = run.cov.setdefault("ways", {})
    todo_ways = [w for w in ways if w["name"] not in done]
    if sweep["root"] and sweep["again"] < 3 and left(sweep["root"][0], 1):
        way = sweep["root"][1]
        sweep["again"] += 1
    elif todo_ways:
        way, sweep["again"] = todo_ways[0], 0
    else:
        return None
    here, els, missing = walk_way(way["steps"])
    sweep.update(turns=0, root=(here, way) if here and not missing else None)
    done[way["name"]] = f"stopped at {missing}" if missing else "reached"
    if here and not missing:
        for k in ("missed", "fails"):
            run.cov["states"][here].pop(k, None)
        if not sweep["again"]:
            run.cov["states"][here].pop("scrolled", None)
    print(f"explorer: way {way['name']}: {done[way['name']]} {run.cov['states'][here]['name'][:4] if here else '?'}", flush=True)
    run.save()
    return (here, els)
