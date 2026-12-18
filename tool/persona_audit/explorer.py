#!/usr/bin/env python3
"""Explorer (test/personas/team/explorer.yaml): press every button, menu entry and list item the
app shows, long-press what can be long-pressed, and in every text field type, select and apply
each formatting button, until nothing reachable is left untried. Coverage is kept between runs,
so a night of rounds goes on where the last one stopped.

  uv run --no-project python tool/persona_audit/explorer.py <adb-serial> <out-dir> \
      [--minutes 45] [--features devices,notes] [--max-depth 6] [--settle 0.6] [--fast-dump]

Windows desktop (--desktop, tool/app_audit/desktop.py): serial is the word `desktop` and the
app is a test copy of Anthorum beside the real one, with its own app folder and made-up vault:

  uv run --no-project --with pywinauto --with pillow python tool/persona_audit/explorer.py \
      desktop <out-dir> --exe <Anthorum.exe> --home <test app folder> --vault <test vault> [--minutes 30]

Every relaunch is a reset point: the app starts on the seed vault again (desktop: --vault; phone:
--phone-vault /sdcard/.../TyLogPersonaVault), so routes found earlier still lead to the same screens.

Long-press is a right-click there, Back is Escape, and a crash is the test copy's process ending.

Only the .profiletest app is touched (crawl.py's guard): when a tap leaves the app the explorer
presses Back, then relaunches it. Run it on the made-up seed vault (night.py --vault resets it
before and after: the explorer deletes and edits whatever it finds). Writes in <out-dir>:
  coverage.json   every screen state and every element on it: tried or not, and what happened
  states/         screenshot + element tree of each new state (fed to the lens reviewers)
  explore.md      coverage %, crashes, dead buttons, taps that left the app, skipped elements
A state is the set of clickable elements' class and label (clock text and counters ignored).

Speed (owner, 2026-12-16: the first 3-hour run managed about 4 presses a minute): animations are
off while it runs (restored at the end), after a press that opened another screen it presses
Back and goes on with the same screen when Back brings it there (a relaunch and path replay only
when it doesn't), the app in front is read from the screen dump instead of dumpsys, and a press
waits --settle seconds (default 0.6) instead of 1.5.
"""
import hashlib, json, os, re, subprocess, sys, time
from pathlib import Path

serial, out = sys.argv[1], Path(sys.argv[2]).resolve()
opt = lambda n, d: sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d  # noqa: E731
minutes, max_depth = float(opt("--minutes", "45")), int(opt("--max-depth", "6"))
settle = float(opt("--settle", "0.6"))
if "--fast-dump" in sys.argv:  # screen dumps through the uiautomator2 helper on the phone (crawl.u2_device)
    os.environ["ANTHORUM_U2"] = "1"
os.environ.update(ANDROID_SERIAL=serial, RUN_DIR=str(out))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tool/app_audit"))
import crawl  # noqa: E402

DESK = serial == "desktop"
if DESK:  # the same dump and front-app checks, from the Windows desktop test copy
    import desktop  # noqa: E402
    desktop.configure(opt("--exe", None) or sys.exit("--desktop needs --exe <Anthorum.exe>"),
                      opt("--home", None) or sys.exit("--desktop needs --home <test app folder>"),
                      opt("--vault", None) or sys.exit("--desktop needs --vault <test vault>"),
                      tuple(int(v) for v in opt("--size", "1280x800").split("x")))
    crawl.dump, crawl.front, crawl.PKG = desktop.dump, desktop.front, desktop.PKG

# what it types: real words, a different line each time. One fixed test string made the reviewers
# report "duplicate entries" and took "äé Ж" for broken encoding (desktop round 2026-12-17).
LINES = ["Tea with Lena at five", "Café notes for Monday", "Привет из лаборатории", "Buy paper and ink",
         "Read chapter two again", "Ideias para o fim de semana", "Call the printer shop", "Plan the garden beds"]
typed = 0


def text():
    global typed
    typed += 1
    return f"{LINES[typed % len(LINES)]} ({typed})"
# never pressed: they end the test or touch things outside the made-up vault
SKIP = re.compile(r"uninstall|sign out|log ?out|disconnect|delete (this )?vault|remove vault|"
                  r"forget (this )?device|reset app|clear all data|factory|^quit|^exit\b|quit anthorum", re.I)
VOLATILE = re.compile(r"\d")
SAME_KIND = int(opt("--same-kind", "2"))  # rows of a list pressed per kind; the others count as alike  # times, dates, counts change between visits of the same screen

(out / "states").mkdir(parents=True, exist_ok=True)
cov_file = out / "coverage.json"
cov = json.loads(cov_file.read_text(encoding="utf-8")) if cov_file.is_file() else {
    "states": {}, "crashes": [], "left_app": [], "runs": 0}
cov["runs"] += 1
deadline = time.time() + minutes * 60  # a safety cap: the run stops when its goal is met


def _norm(t):
    return re.sub(r"\s+", " ", re.sub(r"\d+", "#", t.lower())).strip(" .·:")


# --features devices,notes: press those features' screens first and stop once every flow's
# expected label (test/features/<id>.yaml) has been seen; without it, stop when nothing is left
FEATURES = [f for f in opt("--features", "").split(",") if f]
targets, keywords = {}, set()
if FEATURES:
    import yaml
    for fid in FEATURES:
        fmap = yaml.safe_load((Path(__file__).resolve().parents[2] / f"test/features/{fid}.yaml").read_text(encoding="utf-8"))
        keywords |= set(re.findall(r"[a-z]{4,}", fmap["title"].lower()))
        for flow in fmap.get("flows", []):
            if flow.get("expect"):
                targets[flow["id"]] = _norm(str(flow["expect"]))
                keywords |= set(re.findall(r"[a-z]{4,}", str(flow["expect"]).lower()))
seen_labels = set(cov.get("seen_labels", []))


def flows_left():
    return [fid for fid, want in targets.items()
            if not any(want == l or (len(want) > 3 and want in l) for l in seen_labels)]


def relevance(state):
    """How many untried elements of a state name something of the chosen features."""
    return sum(1 for k in todo(state) if set(re.findall(r"[a-z]{4,}", state["elements"][k].lower())) & keywords)


def save():
    cov["seen_labels"] = sorted(seen_labels)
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
                      "click": click, "long": long_, "edit": edit, "shape": f"{cls}|{x1 // 30}|{(x2 - x1) // 30}|{(y2 - y1) // 30}"})
    return found


def signature(els):
    return hashlib.sha1("\n".join(sorted({e["key"].rsplit("|", 1)[0] for e in els})).encode()).hexdigest()[:12]


content = ""  # everything the last screen said, also what does not make a new state (typed text, a month name)


front_pkg = ""  # the app whose screen the last dump showed


def look():
    global content, front_pkg
    root = crawl.dump()
    front_pkg = next((n.get("package") for n in root.iter("node") if n.get("package")), "")
    content = "\n".join("|".join(n.get(k, "") for k in ("text", "content-desc", "selected", "checked", "bounds"))
                        for n in root.iter("node"))
    for n in root.iter("node"):
        for k in ("text", "content-desc"):
            if n.get(k):
                seen_labels.update(_norm(part) for part in [n.get(k), *n.get(k).split("\n")] if part.strip())
    els = elements(root)
    sig = signature(els)
    if sig not in cov["states"]:
        name = f"s{len(cov['states']):03d}_{sig}"
        (out / "states" / f"{name}.png").write_bytes(
            desktop.screenshot() if DESK else crawl.adb("exec-out", "screencap", "-p", binary=True))
        (out / "states" / f"{name}.json").write_text(json.dumps(crawl.to_json(root), ensure_ascii=False))
        cov["states"][sig] = {"name": name, "path": None, "tried": {}, "elements": {}}
    state = cov["states"][sig]
    # rows of a list (same class, column and size) whose first SAME_KIND presses opened the same
    # kind of screen (a note, a person): the other rows are alike and skipped. A settings list,
    # where each row opens a different page, is pressed row by row.
    kinds = {}
    for e in els:
        kinds.setdefault(e["shape"], []).append(e["key"])
    similar = set(state.get("similar", []))
    for keys in kinds.values():
        results = [state["tried"][k] for k in keys if k in state["tried"]]
        if (len(keys) > SAME_KIND + 1 and len(results) >= SAME_KIND
                and len(set(results)) == 1 and results[0].startswith("->")):
            similar.update(k for k in keys if k not in state["tried"])
    state["similar"] = sorted(similar)
    for e in els:
        state["elements"].setdefault(e["key"], e["label"])
        if e["long"]:
            state["elements"].setdefault(e["key"] + "|long", e["label"] + " (long-press)")
        if e["edit"]:
            state["elements"].setdefault(e["key"] + "|edit", e["label"] + " (type, select, format)")
    return sig, els


def crashed():
    if DESK:
        return desktop.crash_lines()
    log = crawl.adb("logcat", "-d", "-b", "crash", "*:E")
    lines = [l for l in log.splitlines() if "FATAL EXCEPTION" in l or "ANR in " + crawl.PKG in l]
    if lines:
        crawl.adb("logcat", "-c")
    return lines


def launch():
    if DESK:
        desktop.launch()
    else:
        crawl.launch()


SEED = Path(__file__).resolve().parents[2] / "test/personas/seed"
EXTENSIONS = ["olt", "scan", "news", "family", "research", "ai", "dev"]  # extension_settings.dart
PHONE_VAULT = opt("--phone-vault", None)  # night.py --vault: the phone's test vault folder


def reset_vault():
    """Reset point: the made-up seed vault again, every extension on, while the app is stopped.
    Without it the text the explorer typed changed Today, so the saved routes stopped matching
    and it relaunched over and over (P30 2026-12-17: 13 of 30 min, relaunches 53%)."""
    import json as _json, shutil as _shutil, tempfile as _tempfile
    choices = _json.dumps({"enabled": {e: True for e in EXTENSIONS}, "inferred": 1})
    if DESK:
        vault = Path(opt("--vault", ""))
        if vault.is_dir():
            _shutil.rmtree(vault, ignore_errors=True)
            _shutil.copytree(SEED, vault)
            (vault / "_system/settings").mkdir(parents=True, exist_ok=True)
            (vault / "_system/settings/extensions.json").write_text(choices, encoding="utf-8")
        return
    if not PHONE_VAULT or not PHONE_VAULT.endswith("/TyLogPersonaVault"):
        return  # never empty a folder that is not the test vault
    crawl.adb("shell", f"find {PHONE_VAULT} -mindepth 1 -delete")
    crawl.adb("push", str(SEED) + "/.", PHONE_VAULT + "/")
    with _tempfile.TemporaryDirectory() as tmp:
        f = Path(tmp) / "extensions.json"
        f.write_text(choices)
        crawl.adb("shell", "mkdir", "-p", f"{PHONE_VAULT}/_system/settings")
        crawl.adb("push", str(f), f"{PHONE_VAULT}/_system/settings/extensions.json")


reset_at = -1  # value of `typed` at the last vault reset


def relaunch():
    if DESK:
        desktop.stop()
    else:
        crawl.adb("shell", "am", "force-stop", crawl.PKG)
    time.sleep(1)
    global reset_at
    if typed != reset_at:  # only after typing: a reset makes the app index the vault again (slow on the P30)
        reset_vault()
        reset_at = typed
    launch()
    unreadable = 0
    for _ in range(30):  # until the app is in front and the vault is open ("Opening vault..." gone)
        time.sleep(1)
        try:
            nodes = list(crawl.dump().iter("node"))
        except SystemExit:
            unreadable += 1
            if unreadable > 4:
                raise
            if DESK:
                continue
            crawl.adb("shell", "input", "keyevent", "3")  # home, then open the app again
            time.sleep(1)
            launch()
            continue
        said = " ".join((n.get("content-desc") or n.get("text") or "") for n in nodes)
        if (any(n.get("package") == crawl.PKG for n in nodes)
                and "Choose a vault" not in said and "Opening vault" not in said):
            return


def animations(scale):
    """Android's animation scales; Flutter skips its animations too when they are 0. On the desktop
    the Windows setting is the owner's: left alone (--settle covers the animations)."""
    if DESK:
        return None
    old = [crawl.adb("shell", "settings", "get", "global", k).strip() or "1"
           for k in ("window_animation_scale", "transition_animation_scale", "animator_duration_scale")]
    for k, v in zip(("window_animation_scale", "transition_animation_scale", "animator_duration_scale"),
                    scale if isinstance(scale, list) else [scale] * 3):
        crawl.adb("shell", "settings", "put", "global", k, str(v))
    return old


def leaves_app(label):
    """A button that opened an Android screen (share sheet, file picker, permission dialog) once is
    not pressed again on other screens: on the P30 such presses and the relaunches after them took
    half of a 30 min run (2026-12-17 full round: 71 of 145 presses left the app)."""
    if label and label not in cov.setdefault("leaves_app", []):
        cov["leaves_app"].append(label)


def back():
    if DESK:
        desktop.back()
    else:
        crawl.adb("shell", "input", "keyevent", "4")
    time.sleep(settle)


def back_in_app():
    for _ in range(3):
        if crawl.front() == crawl.PKG:
            return True
        back()
    relaunch()
    return crawl.front() == crawl.PKG


def press(e, how):
    if DESK:
        if how == "long":
            desktop.right_click(e["x"], e["y"])
        elif how == "edit":
            desktop.tap(e["x"], e["y"])
            time.sleep(settle)
            desktop.type_text(text())
            time.sleep(0.3)
            desktop.double_click(e["x"], e["y"])  # select a word for the formatting buttons
        else:
            desktop.tap(e["x"], e["y"])
        time.sleep(settle)
        return
    if how == "long":
        crawl.adb("shell", "input", "swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "900")
    elif how == "edit":
        crawl.adb("shell", "input", "tap", str(e["x"]), str(e["y"]))
        time.sleep(settle)
        crawl.adb("shell", "input", "text", text().encode("ascii", "ignore").decode().replace(" ", "%s"))
        time.sleep(0.5)
        # long-press the field to select a word, so the formatting buttons that appear next act on it
        crawl.adb("shell", "input", "swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "800")
    else:
        crawl.adb("shell", "input", "tap", str(e["x"]), str(e["y"]))
    time.sleep(settle)


timing = {"dump_s": 0.0, "dumps": 0, "relaunch_s": 0.0, "relaunches": 0, "presses": 0, "started": time.time()}
_dump = crawl.dump


def _timed_dump():
    t = time.time()
    try:
        return _dump()
    finally:
        timing["dump_s"] += time.time() - t
        timing["dumps"] += 1


crawl.dump = _timed_dump
_relaunch = relaunch


def relaunch():  # noqa: F811  timed, for "where the time went" in explore.md
    t = time.time()
    timing["relaunches"] += 1
    try:
        _relaunch()
    finally:
        timing["relaunch_s"] += time.time() - t


def go(path, target, here):
    """Get to `target` along `path` of (state, element key, how); True when it got there. From the
    screen it is on (`here`) when that is the target or a step of the path, else from a relaunch."""
    if here == target:
        return True
    on_path = {sig for sig, _, _ in path} | {target}
    for _ in range(2 if here else 0):  # Back is cheaper than a relaunch when it lands on the path
        if here in on_path:
            break
        back()
        here, _ = look()
        if front_pkg != crawl.PKG:
            here = None
            break
    if here == target:
        return True
    starts = [i for i, (sig, _, _) in enumerate(path) if sig == here]
    if starts:
        path = path[starts[-1]:]
    else:
        relaunch()
    for sig, key, how in path:
        now, els = look()
        if now != sig:
            return False
        e = next((x for x in els if x["key"] == key), None)
        if e is None:
            return False
        press(e, how)
    return True


def alike(state, k):
    return k.removesuffix("|long").removesuffix("|edit") in state.get("similar", ())


def todo(state):
    return [k for k in state["elements"] if k not in state["tried"] and not SKIP.search(state["elements"][k])
            and state["elements"][k] not in cov.setdefault("leaves_app", [])
            and not alike(state, k)]


if not DESK:
    crawl.adb("logcat", "-c")
scales = animations(0)
relaunch()
root_sig, _ = look()
here = root_sig  # the state on screen now, so the next visit can skip the relaunch
cov["states"][root_sig]["path"] = cov["states"][root_sig]["path"] or []
save()
while time.time() < deadline:
    try:
        # the next state with untried elements, nearest to the start first
        if targets and not flows_left():
            print(f"explorer: every flow of {', '.join(FEATURES)} seen", flush=True)
            break
        open_states = sorted((s for s in cov["states"].items() if s[1]["path"] is not None and todo(s[1])),
                             key=lambda s: (-relevance(s[1]) if keywords else 0, len(s[1]["path"])))
        if not open_states:
            break
        sig, state = open_states[0]
        arrived = go(state["path"], sig, here)
        here = look()[0]
        if arrived and here != sig:
            arrived = False
            if not state["path"]:  # the start screen itself changed: start from the new one
                state["path"] = None
                cov["states"][here]["path"] = []
        if not arrived:
            # the way there no longer works (the vault changed): forget it, find it again later
            state["misses"] = state.get("misses", 0) + 1
            if state["path"] and state["misses"] >= 2:
                state["path"] = None
            save()
            continue
        now, els = here, look()[1]
        for full in todo(state):  # every untried element; Back brings it here again after a new screen
            if time.time() >= deadline:
                break
            if alike(state, full):
                continue  # its row kind was settled while this visit went on
            key, how = (full.rsplit("|", 1) + ["tap"])[:2] if full.endswith(("|long", "|edit")) else (full, "tap")
            e = next((x for x in els if x["key"] == key), None)
            if e is None:
                state["tried"][full] = "gone"
                continue
            before = content
            timing["presses"] += 1
            press(e, how)
            result = "ok"
            crash = crashed()
            if crash:
                result = "crash"
                cov["crashes"].append({"state": state["name"], "element": state["elements"][full], "log": crash[:5]})
            try:
                after, after_els = look()
            except SystemExit:
                # a screen that cannot be dumped (the system file picker on the P30): note the press,
                # or the explorer would come back and press it for ever
                front = crawl.front()
                if result != "crash":
                    result = "left app" if front != crawl.PKG else "unreadable"
                if front != crawl.PKG:
                    cov["left_app"].append({"state": state["name"], "element": state["elements"][full], "front": front})
                state["tried"][full] = result
                leaves_app(state["elements"][full])
                save()
                if front == crawl.PKG or not back_in_app():
                    raise
                here, els = look()
                if here != sig:
                    break
                continue
            if front_pkg != crawl.PKG:
                result = result if result == "crash" else "left app"
                cov["left_app"].append({"state": state["name"], "element": state["elements"][full],
                                        "front": front_pkg or crawl.front()})
                leaves_app(state["elements"][full])
                back_in_app()
                state["tried"][full] = result
                save()
                here, els = look()
                if here != sig:
                    break
                continue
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
            here, els = after, after_els
            if after != sig:
                back()  # usually closes the menu or page the press opened
                here, els = look()
                if here != sig or front_pkg != crawl.PKG:
                    break  # Back went elsewhere: the loop picks the next state and finds its way there

    except (SystemExit, subprocess.TimeoutExpired, *((Exception,) if DESK else ())) as error:
        # adb hung or no screen dump (on the desktop also a UI Automation error): start over
        print(f"explorer: {error}; relaunching", file=sys.stderr)
        here = None  # not known any more: the next visit relaunches
        try:
            relaunch()
        except (SystemExit, subprocess.TimeoutExpired):
            time.sleep(10)

if DESK:
    desktop.stop()
else:
    animations(scales)
    crawl.u2_stop()
spent = time.time() - timing["started"]
timing_line = (f"Where the time went this run: {spent / 60:.0f} min, {timing['presses']} presses "
               f"({60 * timing['presses'] / max(spent, 1):.1f}/min); screen dumps {timing['dumps']} x "
               f"{timing['dump_s'] / max(timing['dumps'], 1):.1f} s = {100 * timing['dump_s'] / max(spent, 1):.0f}%; "
               f"relaunches {timing['relaunches']} = {100 * timing['relaunch_s'] / max(spent, 1):.0f}% "
               "(a relaunch's own dumps count in both).\n")
cov.setdefault("timings", []).append({k: round(v, 1) for k, v in timing.items()})
found = sum(len(s["elements"]) for s in cov["states"].values())
skipped = sum(1 for s in cov["states"].values() for k, v in s["elements"].items()
              if k not in s["tried"] and (SKIP.search(v) or alike(s, k)))
tried = sum(len(s["tried"]) for s in cov["states"].values())
unreached = sum(1 for s in cov["states"].values() if s["path"] is None)
pct = 100 * tried / max(found - skipped, 1)
cov["coverage_pct"] = round(pct, 1)
save()
dead = [(s["name"], s["elements"][k]) for s in cov["states"].values()
        for k, v in s["tried"].items() if v == "no change"]
lines = [f"# Explorer: {pct:.0f}% pressed\n",
         f"{len(cov['states'])} screen states, {found} pressable elements, {tried} tried, "
         f"{skipped} skipped on purpose (risky, or list rows like the first {SAME_KIND}), {unreached} states not reachable again, {cov['runs']} runs.\n",
         timing_line,
         f"## Crashes ({len(cov['crashes'])})\n", "| State | Element | Log |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['element']} | {c['log'][0][:120]} |" for c in cov["crashes"]]
if targets:
    left = flows_left()
    lines += [f"\n## Features {', '.join(FEATURES)}: {len(targets) - len(left)} of {len(targets)} flows seen\n"]
    lines += [f"- not seen: {fid} \"{targets[fid]}\"" for fid in left]
lines += [f"\n## Left the app ({len(cov['left_app'])})\n", "| State | Element | Now in front |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['element']} | {c['front']} |" for c in cov["left_app"][:50]]
lines += [f"\n## Pressed, nothing changed ({len(dead)})\n",
          "A toggle or a copy action can be fine; a button that does nothing is a finding.\n",
          "| State | Element |", "|---|---|"]
lines += [f"| {n} | {l} |" for n, l in dead[:150]]
(out / "explore.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
print(f"explorer: {pct:.0f}% of {found - skipped} elements over {len(cov['states'])} states")
