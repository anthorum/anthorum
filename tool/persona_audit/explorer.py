#!/usr/bin/env python3
"""Explorer (test/personas/team/explorer.yaml): press every button, menu entry and list item the
app shows, long-press what can be long-pressed, and in every text field type, select and apply
each formatting button, until nothing reachable is left untried. Coverage is kept between runs,
so a night of rounds goes on where the last one stopped.

  uv run --no-project python tool/persona_audit/explorer.py <adb-serial> <out-dir> \
      [--minutes 45] [--max-depth 6]

Only the .profiletest app is touched (crawl.py's guard): when a tap leaves the app the explorer
presses Back, then relaunches it. Run it on the made-up seed vault (night.py --vault resets it
before and after: the explorer deletes and edits whatever it finds). Writes in <out-dir>:
  coverage.json   every screen state and every element on it: tried or not, and what happened
  states/         screenshot + element tree of each new state (fed to the lens reviewers)
  explore.md      coverage %, crashes, dead buttons, taps that left the app, skipped elements
A state is the set of clickable elements' class and label (clock text and counters ignored).
"""
import hashlib, json, os, re, subprocess, sys, time
from pathlib import Path

serial, out = sys.argv[1], Path(sys.argv[2]).resolve()
opt = lambda n, d: sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d  # noqa: E731
minutes, max_depth = float(opt("--minutes", "45")), int(opt("--max-depth", "6"))
os.environ.update(ANDROID_SERIAL=serial, RUN_DIR=str(out))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tool/app_audit"))
import crawl  # noqa: E402

TEXT = "Explorer äé Ж 1"
# never pressed: they end the test or touch things outside the made-up vault
SKIP = re.compile(r"uninstall|sign out|log ?out|disconnect|delete (this )?vault|remove vault|"
                  r"forget (this )?device|reset app|clear all data|factory", re.I)
VOLATILE = re.compile(r"\d")  # times, dates, counts change between visits of the same screen

(out / "states").mkdir(parents=True, exist_ok=True)
cov_file = out / "coverage.json"
cov = json.loads(cov_file.read_text(encoding="utf-8")) if cov_file.is_file() else {
    "states": {}, "crashes": [], "left_app": [], "runs": 0}
cov["runs"] += 1
deadline = time.time() + minutes * 60


def save():
    tmp = cov_file.with_suffix(".tmp")
    tmp.write_text(json.dumps(cov, indent=1, ensure_ascii=False), encoding="utf-8")
    tmp.replace(cov_file)


def elements(root):
    """Pressable elements of a screen: (key, x, y, long, edit)."""
    found = []
    for n in root.iter("node"):
        a = n.attrib
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", a.get("bounds", ""))
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        click, long_ = a.get("clickable") == "true", a.get("long-clickable") == "true"
        edit = a.get("class", "").endswith("EditText")
        if not (click or long_ or edit) or x2 <= x1 or y2 <= y1 or a.get("enabled") == "false":
            continue
        label = (a.get("content-desc") or a.get("text") or "").strip().replace("\n", " ")[:60]
        cls = a.get("class", "").split(".")[-1]
        # a field's text is what was typed into it, not its name: it must not make a new state
        name = "field" if edit else VOLATILE.sub("#", label)
        key = f"{cls}|{name}|{(x1 + x2) // 2 // 60}"
        found.append({"key": key, "label": label, "x": (x1 + x2) // 2, "y": (y1 + y2) // 2,
                      "click": click, "long": long_, "edit": edit})
    return found


def signature(els):
    return hashlib.sha1("\n".join(sorted({e["key"].rsplit("|", 1)[0] for e in els})).encode()).hexdigest()[:12]


content = ""  # everything the last screen said, also what does not make a new state (typed text, a month name)


def look():
    global content
    root = crawl.dump()
    content = "\n".join("|".join(n.get(k, "") for k in ("text", "content-desc", "selected", "checked", "bounds"))
                        for n in root.iter("node"))
    els = elements(root)
    sig = signature(els)
    if sig not in cov["states"]:
        name = f"s{len(cov['states']):03d}_{sig}"
        (out / "states" / f"{name}.png").write_bytes(crawl.adb("exec-out", "screencap", "-p", binary=True))
        (out / "states" / f"{name}.json").write_text(json.dumps(crawl.to_json(root), ensure_ascii=False))
        cov["states"][sig] = {"name": name, "path": None, "tried": {}, "elements": {}}
    state = cov["states"][sig]
    for e in els:
        state["elements"].setdefault(e["key"], e["label"])
        if e["long"]:
            state["elements"].setdefault(e["key"] + "|long", e["label"] + " (long-press)")
        if e["edit"]:
            state["elements"].setdefault(e["key"] + "|edit", e["label"] + " (type, select, format)")
    return sig, els


def crashed():
    log = crawl.adb("logcat", "-d", "-b", "crash", "*:E")
    lines = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or "ANR in " + crawl.PKG in l]
    if lines:
        crawl.adb("logcat", "-c")
    return lines


def relaunch():
    crawl.adb("shell", "am", "force-stop", crawl.PKG)
    time.sleep(2)
    crawl.adb("shell", "monkey", "-p", crawl.PKG, "-c", "android.intent.category.LAUNCHER", "1")
    for _ in range(10):  # a cold start shows "Choose a vault" until the vault is open
        time.sleep(3)
        if not any("Choose a vault" in (n.get("content-desc") or n.get("text") or "")
                   for n in crawl.dump().iter("node")):
            return


def back_in_app():
    for _ in range(3):
        if crawl.front() == crawl.PKG:
            return True
        crawl.adb("shell", "input", "keyevent", "4")
        time.sleep(1.5)
    relaunch()
    return crawl.front() == crawl.PKG


def press(e, how):
    if how == "long":
        crawl.adb("shell", "input", "swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "900")
    elif how == "edit":
        crawl.adb("shell", "input", "tap", str(e["x"]), str(e["y"]))
        time.sleep(0.8)
        crawl.adb("shell", "input", "text", TEXT.encode("ascii", "ignore").decode().replace(" ", "%s"))
        time.sleep(0.5)
        # long-press the field to select a word, so the formatting buttons that appear next act on it
        crawl.adb("shell", "input", "swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "800")
    else:
        crawl.adb("shell", "input", "tap", str(e["x"]), str(e["y"]))
    time.sleep(1.5)


def go(path):
    """Replay a path of (state, element key, how) from a fresh launch; True when it got there."""
    relaunch()
    for sig, key, how in path:
        now, els = look()
        if now != sig:
            return False
        e = next((x for x in els if x["key"] == key), None)
        if e is None:
            return False
        press(e, how)
        if crawl.front() != crawl.PKG:
            return False
    return True


def todo(state):
    return [k for k in state["elements"] if k not in state["tried"] and not SKIP.search(state["elements"][k])]


crawl.adb("logcat", "-c")
relaunch()
root_sig, _ = look()
cov["states"][root_sig]["path"] = cov["states"][root_sig]["path"] or []
save()
while time.time() < deadline:
    try:
        # the next state with untried elements, nearest to the start first
        open_states = sorted((s for s in cov["states"].items() if s[1]["path"] is not None and todo(s[1])),
                             key=lambda s: len(s[1]["path"]))
        if not open_states:
            break
        sig, state = open_states[0]
        arrived = go(state["path"])
        if arrived and look()[0] != sig:
            arrived = False
            if not state["path"]:  # the start screen itself changed: start from the new one
                state["path"] = None
                cov["states"][look()[0]]["path"] = []
        if not arrived:
            # the way there no longer works (the vault changed): forget it, find it again later
            state["misses"] = state.get("misses", 0) + 1
            if state["path"] and state["misses"] >= 2:
                state["path"] = None
            save()
            continue
        for full in todo(state)[:8]:  # a few per visit, then replay: menus close after a tap
            if time.time() >= deadline:
                break
            key, how = (full.rsplit("|", 1) + ["tap"])[:2] if full.endswith(("|long", "|edit")) else (full, "tap")
            now, els = look()
            if now != sig:
                break
            e = next((x for x in els if x["key"] == key), None)
            if e is None:
                state["tried"][full] = "gone"
                continue
            before = content
            press(e, how)
            result = "ok"
            crash = crashed()
            if crash:
                result = "crash"
                cov["crashes"].append({"state": state["name"], "element": state["elements"][full], "log": crash[:5]})
            if crawl.front() != crawl.PKG:
                result = result if result == "crash" else "left app"
                cov["left_app"].append({"state": state["name"], "element": state["elements"][full],
                                        "front": crawl.front()})
                back_in_app()
                state["tried"][full] = result
                save()
                break
            after, _ = look()
            if after == sig and result == "ok":
                # may be fine (a tab already open), listed for a person to check
                result = "no change" if content == before else "changed in place"
            elif result == "ok":
                target = cov["states"][after]
                path = state["path"] + [(sig, key, how)]
                if target["path"] is None or len(path) < len(target["path"]):
                    target["path"] = path if len(path) <= max_depth else target["path"]
                result = f"-> {target['name']}"
            state["tried"][full] = result
            save()
            if after != sig:
                break  # elsewhere now: the loop picks the next state and replays its path

    except (SystemExit, subprocess.TimeoutExpired) as error:  # adb hung or no screen dump: start over
        print(f"explorer: {error}; relaunching", file=sys.stderr)
        try:
            relaunch()
        except (SystemExit, subprocess.TimeoutExpired):
            time.sleep(10)

found = sum(len(s["elements"]) for s in cov["states"].values())
skipped = sum(1 for s in cov["states"].values() for k, v in s["elements"].items() if SKIP.search(v))
tried = sum(len(s["tried"]) for s in cov["states"].values())
unreached = sum(1 for s in cov["states"].values() if s["path"] is None)
pct = 100 * tried / max(found - skipped, 1)
cov["coverage_pct"] = round(pct, 1)
save()
dead = [(s["name"], s["elements"][k]) for s in cov["states"].values()
        for k, v in s["tried"].items() if v == "no change"]
lines = [f"# Explorer: {pct:.0f}% pressed\n",
         f"{len(cov['states'])} screen states, {found} pressable elements, {tried} tried, "
         f"{skipped} skipped on purpose, {unreached} states not reachable again, {cov['runs']} runs.\n",
         f"## Crashes ({len(cov['crashes'])})\n", "| State | Element | Log |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['element']} | {c['log'][0][:120]} |" for c in cov["crashes"]]
lines += [f"\n## Left the app ({len(cov['left_app'])})\n", "| State | Element | Now in front |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['element']} | {c['front']} |" for c in cov["left_app"][:50]]
lines += [f"\n## Pressed, nothing changed ({len(dead)})\n",
          "A toggle or a copy action can be fine; a button that does nothing is a finding.\n",
          "| State | Element |", "|---|---|"]
lines += [f"| {n} | {l} |" for n, l in dead[:150]]
(out / "explore.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
print(f"explorer: {pct:.0f}% of {found - skipped} elements over {len(cov['states'])} states")
