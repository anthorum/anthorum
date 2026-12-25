#!/usr/bin/env python3
"""Explorer (test/personas/team/explorer.yaml): press every button, menu entry and list item the
app shows, long-press what can be long-pressed, and in every text field type, select and apply
each formatting button, until nothing reachable is left untried. Coverage is kept between runs,
so a night of rounds goes on where the last one stopped.

  uv run --no-project python tool/persona_audit/explorer.py <adb-serial> <out-dir> \
      [--minutes 45 | full] [--repeats | --unpressed] [--stall 10] [--features devices,notes] [--max-depth 6] [--settle 0.6] [--fast-dump]

Windows desktop (--desktop, tool/app_audit/desktop.py): serial is the word `desktop` and the
app is a test copy of Anthorum beside the real one, with its own app folder and made-up vault:

  uv run --no-project --with pywinauto --with pillow python tool/persona_audit/explorer.py \
      desktop <out-dir> --exe <Anthorum.exe> --home <test app folder> --vault <test vault> [--minutes 30]

The app is reopened only when the explorer is lost or the app is gone; it then starts on the seed
vault again (desktop: --vault; phone: --phone-vault /sdcard/.../TyLogPersonaVault).

Long-press is a right-click there, Back is Escape, and a crash is the test copy's process ending.

Only the .profiletest app is touched (crawl.py's guard): when a tap leaves the app the explorer
presses Back, then relaunches it. Run it on the made-up seed vault (night.py --vault resets it
before and after: the explorer deletes and edits whatever it finds). Writes in <out-dir>:
  coverage.json   every screen state and every element on it: tried or not, and what happened
  states/         screenshot + element tree of each new state (fed to the lens reviewers)
  steps.jsonl     every press in order: from, button, to, how, where
  progress.log    one line per step (a page, up to 30 presses): expected and real time, what is left, ETA
  routes.json     the presses that lead from the start to every screen
  explore.md      coverage %, crashes, dead buttons, taps that left the app, skipped elements
A state is a page: its heading, selected tabs and fixed controls. List rows, typed text and the text
selection menu are its content, not another state (identity()). A button that gave the same result
on two screens (a tab, Search) is not pressed on every other one (alike()).

--minutes full (a full round, owner 2026-12-21): no time limit. With --repeats known buttons (a tab, a row
like the others) are pressed on every page too, after everything new. It ends when every reachable element
was tried and one more try of the given-up screens finds nothing; after --stall minutes with
nothing new it stops with exit code 3. explore.md lists everything not pressed with the reason.

Order: a page is finished while it is open, then the nearest one. Taps first, each page scrolled to
its end; the last third of the time is for long presses and typing, which changes the pages. The way to a screen is the shortest known row of presses, Back or tabs (route()).

Speed: use --fast-dump. Nothing Phone 3, 2026-12-21: a screen read took 2.2 s with `uiautomator dump`
(71% of the run, 2.3 presses a minute) and 0.04 s with it. Animations are off and the phone is held
upright while it runs; both are restored at the end, but not when the run is killed.
"""
import atexit, collections, functools, hashlib, json, math, os, re, shlex, subprocess, sys, time
import xml.etree.ElementTree as ET
from pathlib import Path

serial, out = sys.argv[1], Path(sys.argv[2]).resolve()
opt = lambda n, d: sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d  # noqa: E731
minutes, max_depth = float(opt("--minutes", "45").replace("full", "inf")), int(opt("--max-depth", "6"))
settle = float(opt("--settle", "0.6"))
if "--fast-dump" in sys.argv:  # screen dumps through the uiautomator2 helper on the phone (crawl.u2_device)
    os.environ["ANTHORUM_U2"] = "1"
os.environ.update(ANDROID_SERIAL=serial, RUN_DIR=str(out))
sys.path[:0] = [str(Path(__file__).resolve().parents[2] / "tool/app_audit"), str(Path(__file__).resolve().parent)]
import crawl  # noqa: E402
import phone_vault  # noqa: E402
from extensions import app_extensions  # noqa: E402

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
                  r"forget (this )?device|reset app|new vault|update now|install update|download (and|update|model)|clear all data|factory|publish posts at once|^(save and )?publish\b|"
                  r"delete permanently|move to app storage|personavault\s+app storage|^quit|^exit\b|quit anthorum", re.I)
# never pressed either: they open a browser, YouTube, a mail app, or play sound on a phone somebody is near
# (a link in a note started a YouTube video on the owner's phone, 2026-12-22)
OUTSIDE = re.compile(r"^(https?://|www\.|mailto:|tel:|[\w.+-]+@[\w-]+\.\w)|^open link\b|^play\b|^sign in with browser", re.I)
LINK_NAMES = set()  # filled from the test vault: the label of a named link does not show that it leaves the app
MONTH, DAY = "jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec", "mon|tue|wed|thu|fri|sat|sun"
VOLATILE = re.compile(  # digits and the words of a date: every month of a calendar is one page
    r"\b(?:january|february|march|april|june|july|august|september|october|november|december"
    r"|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"
    rf"|\b(?:{MONTH}|{DAY})\b(?=,? \d)|(?<=\d )(?:{MONTH})\b|\d", re.I)
SAME_KIND = int(opt("--same-kind", "12" if opt("--minutes", "45") == "full" else "2"))  # rows of a list pressed per kind; the others count as alike

(out / "states").mkdir(parents=True, exist_ok=True)
cov_file = out / "coverage.json"
cov = json.loads(cov_file.read_text(encoding="utf-8")) if cov_file.is_file() else {
    "states": {}, "crashes": [], "left_app": [], "runs": 0}
if any("ident" not in s for s in cov["states"].values()):  # written before screens had an identity: start over
    cov_file.rename(cov_file.with_name("coverage-old.json"))
    cov = {"states": {}, "crashes": [], "left_app": [], "runs": 0}
cov["runs"] += 1
for _state in cov["states"].values():
    _state.pop("missed", None)  # given up in an earlier run: a new run tries again
    _state.pop("similar", None)  # found again, with this run's --same-kind
    _state.pop("absent", None)
    _state["tried"] = {k: r for k, r in _state["tried"].items() if r != "gone"}  # a new run looks again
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


LABEL = 60  # a label is cut to this many characters


def link_names(vault):
    """Labels of the web, mail and phone links with a name in the vault's notes, as the app says them:
    'Name, protected Typst Name'. Links between notes have the same form and are pressed."""
    names = set()
    for note in Path(vault).rglob("*.typ"):
        for name in re.findall(r'#link\("(?:https?|mailto|tel):[^"]*"\)\[((?:\\.|[^\]\\])+)\]',
                               note.read_text(encoding="utf-8", errors="replace")):
            name = re.sub(r"\\(.)", r"\1", name).strip().replace("\n", " ")
            names.add(f"{name}, protected Typst {name}"[:LABEL].strip())
    return names


def skipped(label):
    """Never pressed, in any way."""
    plain = re.sub(r" \((long-press|type, select, format)\)$", "", label)
    return bool(SKIP.search(label) or OUTSIDE.search(plain) or plain.strip() in LINK_NAMES)


def elements(root):
    """Pressable elements of a screen: (key, x, y, long, edit)."""
    found = []
    for n in root.iter("node"):
        a = n.attrib
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", a.get("bounds", ""))
        if not m or (not DESK and a.get("package", crawl.PKG) != crawl.PKG):
            continue  # the status bar, the keyboard and other apps are never pressed
        x1, y1, x2, y2 = map(int, m.groups())
        click, long_ = a.get("clickable") == "true", a.get("long-clickable") == "true"
        edit = a.get("class", "").endswith("EditText")
        if not (click or long_ or edit) or x2 <= x1 or y2 <= y1 or a.get("enabled") == "false":
            continue
        label = (a.get("content-desc") or a.get("text") or "").strip().replace("\n", " ")[:LABEL]
        cls = a.get("class", "").split(".")[-1]
        # a field's text is what was typed into it, not its name: it must not make a new state
        name = "field" if edit else VOLATILE.sub("#", label)
        key = f"{cls}|{name}|{(x1 + x2) // 2 // 60}"
        found.append({"key": key, "label": label, "x": (x1 + x2) // 2, "y": (y1 + y2) // 2,
                      "click": click, "long": long_, "edit": edit, "box": (x1, y1, x2, y2),
                      "name": name, "cls": cls, "sel": a.get("selected") == "true", "shape": f"{cls}|{x1 // 30}|{(x2 - x1) // 30}|{(y2 - y1) // 30}"})
    rows = [e for e in found if not e["edit"] and e["box"][2] - e["box"][0] > 0.85 * crawl.W
            and e["box"][3] - e["box"][1] < 0.3 * crawl.H]
    for e in found:
        b = e["box"]
        e["row"] = e in rows
        e["inrow"] = not e["row"] and any(r["box"][0] <= b[0] and r["box"][1] <= b[1] and r["box"][2] >= b[2]
                                          and r["box"][3] >= b[3] for r in rows)
        # the same control on another screen: a tab, Search, the checkbox of a task row
        # a row with the app's own text is a button of its own: AI, Maintenance and About were taken for one row
        own = e["row"] and GROUP and not is_content(e["label"])
        e["gid"] = (f"{e['cls']}|{e['name']}" if own else f"row|{e['shape']}" if e["row"] else f"inrow|{e['shape']}" if e["inrow"] else f"{e['cls']}|{e['name']}")
    return found


# a text selection, an undo or a filled search field does not make another screen
PASSING = {"copy", "cut", "paste", "select all", "make table", "undo", "redo", "clear search", "save search"}
OVERLAY = {"scrim", "dismiss", "dismiss menu"}


def identity(root, els):
    """What makes a screen that screen: its heading, the selected tabs and its fixed controls. Rows of a
    list and what is written on the page are content (2026-12-21: the day page and search made 40
    of 43 "screens", one per typed text)."""
    overlay = any(e["name"].lower() in OVERLAY for e in els)
    controls = {f"{e['cls']}|{e['name']}" for e in els if not e["inrow"] and e["name"].lower() not in PASSING
                and "protected typst" not in e["name"].lower()  # a link, a date, a page break in the text
                and (overlay or not e["row"]) and " tab # of #" not in e["name"].lower()}
    selected = sorted(e["name"] for e in els if e["sel"] and " tab # of #" in e["name"].lower())
    heading = []
    for n in root.iter("node"):
        a = n.attrib
        m = re.match(r"\[(-?\d+),(-?\d+)\]", a.get("bounds", ""))
        label = (a.get("content-desc") or a.get("text") or "").strip()
        if m and label and a.get("clickable") != "true" and int(m.group(2)) < 0.12 * crawl.H \
                and (DESK or a.get("package", crawl.PKG) == crawl.PKG):
            heading.append(VOLATILE.sub("#", label.split("\n")[0])[:40])
    # a page with many controls of its own (a note, a person) is one kind whatever its title
    return {"heading": heading[:1] if len(controls) < 6 or overlay else [], "selected": selected,
            "controls": sorted(controls), "overlay": overlay}


def field_gid(ident, key):
    page = " / ".join([*ident["heading"], *ident["selected"]]) or hashlib.sha1("|".join(ident["controls"]).encode()).hexdigest()[:6]
    return f"{key.rsplit('|', 1)[0]}|{page}"


def match(ident):
    """The known screen this is, or None: same heading, tabs and overlay, and mostly the same controls."""
    best, score = None, 0.65
    for sig, st in cov["states"].items():
        o = st.get("ident")
        if not o or any(o[k] != ident[k] for k in ("heading", "selected", "overlay")):
            continue
        a, b = set(o["controls"]), set(ident["controls"])
        j = len(a & b) / len(a | b) if a | b else 1.0
        if j >= score:
            best, score = sig, j
    return best


content = ""  # everything the last screen said, also what does not make a new state (typed text, a month name)


front_pkg = ""  # the app whose screen the last dump showed


def front_of(root):
    """The app in front, from the dump: any window besides the system bars and the keyboard counts."""
    # Huawei's strips for the back and home gestures are empty windows of the package "android"
    pkgs = {n.get("package") for window in root if len(window) or window.get("package") != "android"
            for n in window.iter("node") if n.get("package")}
    other = {p for p in pkgs if p not in (crawl.PKG, "com.android.systemui") and "inputmethod" not in p}
    return sorted(other)[0] if other else crawl.PKG if crawl.PKG in pkgs else "com.android.systemui"


def searching(root):
    return any((n.get("content-desc") or n.get("text") or "").strip() == "Searching…" for n in root.iter("node"))


def look():
    global content, front_pkg
    root = crawl.dump()
    if crawl.fast():  # reads take 0.04 s: read again until the screen has stopped changing
        for _ in range(8):
            time.sleep(0.15)
            again = crawl.dump()
            if ET.tostring(again) == ET.tostring(root):
                break
            root = again
    began = time.time()  # a list that is still loading has no rows to find: read it when they are there
    while searching(root) and time.time() - began < 60:
        time.sleep(1)
        root = crawl.dump()
    if time.time() - began > 5:
        print(f"explorer: \"Searching…\" for {time.time() - began:.0f} s", flush=True)
    front_pkg = crawl.PKG if DESK else front_of(root)
    if front_pkg != crawl.PKG:  # another app, the home screen, a system dialog: not a screen of the app
        content = ""
        return None, []
    content = "\n".join("|".join(n.get(k, "") for k in ("text", "content-desc", "selected", "checked", "bounds"))
                        for n in root.iter("node"))
    for n in root.iter("node"):
        for k in ("text", "content-desc"):
            if n.get(k):
                seen_labels.update(_norm(part) for part in [n.get(k), *n.get(k).split("\n")] if part.strip())
    els = elements(root)
    ident = identity(root, els)
    sig = match(ident)
    if sig is None:
        sig = hashlib.sha1(json.dumps(ident, sort_keys=True).encode()).hexdigest()[:12]
        name = f"s{len(cov['states']):03d}_{sig}"
        (out / "states" / f"{name}.png").write_bytes(
            desktop.screenshot() if DESK else crawl.adb("exec-out", "screencap", "-p", binary=True))
        (out / "states" / f"{name}.json").write_text(json.dumps(crawl.to_json(root), ensure_ascii=False))
        cov["states"][sig] = {"name": name, "path": None, "tried": {}, "elements": {}, "gids": {}, "ident": ident}
        save()
    state = cov["states"][sig]
    for e in els:  # a field is known by its page: all fields were one button, so two tries ended them (2026-12-23)
        if e["edit"]:
            e["gid"] = field_gid(ident, e["key"])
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
        state["gids"][e["key"]] = e["gid"]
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
    # killed because the phone had no memory left: nothing in the crash log, taken for "left the app" (2026-12-23)
    lines += [l for l in crawl.adb("logcat", "-d", "-b", "events", "am_proc_died:I", "*:S").splitlines() if crawl.PKG + "," in l]
    if lines:
        global died
        died = True
        crawl.adb("logcat", "-c")
    return lines


died = False


def ungroup():
    """A list grouped by a field with thousands of values closes the app, and the app opens that view again: only the
    saved grouping of the lists is taken out, so the run can go on (2026-12-23)."""
    raw = crawl.adb("shell", f"run-as {crawl.PKG} cat app_flutter/vaults.json")
    try:
        data = json.loads(raw)
    except ValueError:
        return print("explorer: cannot read the saved views", flush=True)

    def walk(o):
        for k, v in list(o.items() if isinstance(o, dict) else enumerate(o) if isinstance(o, list) else ()):
            if isinstance(k, str) and re.fullmatch(r"list\..+\.view", k):
                view = json.loads(v) if isinstance(v, str) else v
                view.pop("group", None)
                o[k] = json.dumps(view, separators=(",", ":")) if isinstance(v, str) else view
            else:
                walk(v)

    walk(data)
    (out / "views.json").write_text(json.dumps(data))
    crawl.adb("push", str(out / "views.json"), "/data/local/tmp/views.json")
    crawl.adb("shell", f"run-as {crawl.PKG} sh -c 'cat /data/local/tmp/views.json > app_flutter/vaults.json'; rm /data/local/tmp/views.json")
    print("explorer: the app closed by itself; saved grouping taken out", flush=True)


def launch():
    if DESK:
        desktop.launch()
    else:
        crawl.launch()


SEED = Path(__file__).resolve().parents[2] / "test/personas/seed"
if os.environ.get("ANTHORUM_SEED_VAULT"):  # a private local test vault, for example a sample of a real one
    SEED = Path(os.environ["ANTHORUM_SEED_VAULT"]).expanduser().resolve()
    made_up = (SEED / ".made-up").is_file()  # from make_vault.py
    if not made_up and not (SEED / "_system/tylog.typ").is_file():
        sys.exit(f"ANTHORUM_SEED_VAULT={SEED} is not a vault")
    if not made_up:
        (out / "PRIVATE").write_text("real notes on these screens: local reviewers only\n", encoding="utf-8")
LINK_NAMES |= link_names(SEED)
EXTENSIONS = app_extensions()
PHONE_VAULT = opt("--phone-vault", None)  # night.py --vault: the phone's test vault folder


def reset_vault():
    """Reset point: the made-up seed vault again, every extension on, while the app is stopped.
    Without it the text the explorer typed changed Today, so the saved routes stopped matching
    and it relaunched over and over (P30 2026-12-17: 13 of 30 min, relaunches 53%)."""
    import json as _json, shlex as _shlex, shutil as _shutil, tempfile as _tempfile
    choices = _json.dumps({"enabled": {e: True for e in EXTENSIONS}, "inferred": 1})
    if DESK:
        vault = Path(opt("--vault", ""))
        if vault.is_dir():
            if any(vault.iterdir()) and not any((vault / mark).is_file() for mark in (".test-copy", ".made-up")):
                sys.exit(f"{vault} is not a test vault (no .test-copy in it): it was not emptied")
            _shutil.rmtree(vault)
            _shutil.copytree(SEED, vault)
            (vault / ".test-copy").touch()
            (vault / "_system/settings").mkdir(parents=True, exist_ok=True)
            (vault / "_system/settings/extensions.json").write_text(choices, encoding="utf-8")
        return
    if not PHONE_VAULT or not PHONE_VAULT.endswith("/TyLogPersonaVault"):
        return  # never empty a folder that is not the test vault
    if opt("--phone-seed", None):
        phone_vault.reset(crawl.ADB, PHONE_VAULT, opt("--phone-seed", None))
    else:
        crawl.adb("shell", f"find {_shlex.quote(PHONE_VAULT)} -mindepth 1 -delete")
        crawl.adb("push", str(SEED) + "/.", PHONE_VAULT + "/")
    with _tempfile.TemporaryDirectory() as tmp:
        f = Path(tmp) / "extensions.json"
        f.write_text(choices)
        crawl.adb("shell", "mkdir", "-p", _shlex.quote(f"{PHONE_VAULT}/_system/settings"))
        crawl.adb("push", str(f), f"{PHONE_VAULT}/_system/settings/extensions.json")


reset_at = -1  # value of `typed` at the last vault reset


def relaunch():
    if DESK:
        desktop.stop()
    else:
        crawl.adb("shell", "am", "force-stop", crawl.PKG)
    time.sleep(1)
    global reset_at, died
    if not DESK and (crashed() or died):
        ungroup()
        died = False
    if reset_at < 0 or typed != reset_at and (not ONE_VISIT or typed - reset_at >= 15):  # only after typing: a reset makes the app index the vault again (slow on the P30)
        reset_vault()
        reset_at = typed
    launch()
    unreadable = 0
    for _ in range(30):  # until the app is in front and the vault is open ("Opening your notes..." gone)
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
                and "No notes are open" not in said and "Opening your notes" not in said):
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


def auto_rotate():
    """The phone's own setting, read before the run touches the phone, to put it back at the end."""
    return None if DESK else crawl.adb("shell", "settings", "get", "system", "accelerometer_rotation").strip()


def upright(auto="0"):
    """Hold the screen upright (lying on a charger it turned sideways, and the whole layout with it,
    2026-12-21). At the end `auto` is the phone's own setting from before the run."""
    if not DESK:
        crawl.adb("shell", "settings", "put", "system", "user_rotation", "0")
        crawl.adb("shell", "settings", "put", "system", "accelerometer_rotation", "1" if auto == "1" else "0")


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


# Android's own screens over the app; Back closes them
SYSTEM = re.compile(r"^android$|^com\.android\.|launcher|permissioncontroller|documentsui|intentresolver|^com\.google\.android\.gms$")


def close_other(pkg):
    """Another app that a press opened: stop its sound and close it. YouTube went on playing in a small
    floating window, which Back does not close, and the run took it for the app in front for 6 minutes."""
    if DESK or not pkg or pkg == crawl.PKG or SYSTEM.search(pkg):
        return
    crawl.adb("shell", "input", "keyevent", "127")  # KEYCODE_MEDIA_PAUSE
    back()
    if crawl.front() == pkg or front_of(crawl.dump()) == pkg:
        crawl.adb("shell", "am", "force-stop", pkg)
        time.sleep(settle)


def touch(*args):
    """A tap or swipe, never while a pop-up notification or the pulled-down shade is over the app: a tap on
    one opened a chat in the owner's Telegram (2026-12-22). Checked and sent in one command, so that hardly
    any time is left for one to appear in between."""
    for _ in range(120):
        # Android 10 has no NotificationShade: there the status bar's own window grows over the whole screen
        said = crawl.adb("shell", r"dumpsys window StatusBar | grep -qE 'mFrame=\[0,0\]\[[0-9]+,[0-9]{4}\]' || "
                                  "dumpsys window NotificationShade | grep -q isVisible=true && echo covered || "
                                  f"input {' '.join(map(str, args))}")
        if "covered" not in said:
            return
        time.sleep(1)
    raise SystemExit("a notification covered the app for 2 minutes")  # the main loop starts over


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
        touch("swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "900")
    elif how == "edit":
        touch("tap", str(e["x"]), str(e["y"]))
        time.sleep(settle)
        crawl.adb("shell", "input", "text", text().encode("ascii", "ignore").decode().replace(" ", "%s"))
        time.sleep(0.5)
        # long-press the field to select a word, so the formatting buttons that appear next act on it
        touch("swipe", str(e["x"]), str(e["y"]), str(e["x"]), str(e["y"]), "800")
    else:
        touch("tap", str(e["x"]), str(e["y"]))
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


def log_step(kind, frm, to, e=None, how="", label=""):
    """steps.jsonl: every press in order, so a flow can be read back and played again."""
    name = lambda sig: cov["states"][sig]["name"] if sig in cov["states"] else front_pkg  # noqa: E731
    if "steps" in globals():
        steps["actions"] += 1
    with (out / "steps.jsonl").open("a", encoding="utf-8") as f:
        f.write(json.dumps({"t": round(time.time() - timing["started"], 1), "run": cov["runs"], "kind": kind,
                            "from": name(frm), "to": name(to), "how": how, "label": e["label"] if e else label,
                            "key": e["key"] if e else "", "at": [e["x"], e["y"]] if e else None},
                           ensure_ascii=False) + "\n")


BACK = "BACK"
SCROLL = "SCROLL"  # a page that shows other buttons further down can look like another screen


def add_edge(frm, key, how, to):
    """A press that leads to different pages (a row, a tab with memory) keeps every one of them: when ways
    were forgotten after two surprises, 67 of 194 pages could not be reached any more (2026-12-22)."""
    if frm and to and frm != to:
        ways, step = cov.setdefault("edges", {}).setdefault(frm, {}), f"{key}\t{how}"
        if key == BACK:
            ways[step] = to
        elif to not in [t for w, t in ways.items() if w.split("\t")[:2] == [key, how]]:
            n = sum(w.split("\t")[:2] == [key, how] for w in ways)
            ways[f"{step}\t{n}" if n else step] = to


def learn_back(frm, to):
    """Where Back led from this screen; one that closes the app is not left that way again."""
    cov.setdefault("edges", {}).setdefault(frm, {}).pop(f"{BACK}\ttap", None)
    if to is None:
        cov["states"][frm]["quits"] = True
    else:
        add_edge(frm, BACK, "tap", to)


def ways_from(here, avoid=()):
    """Every screen that known presses lead to: {screen: the shortest way, [(key, how)]}. `avoid` holds the
    (screen, step) pairs that just did not work."""
    ways, queue = {here: []}, [here]
    for at in queue:
        for step, to in cov.get("edges", {}).get(at, {}).items():
            if to not in ways and (at, step) not in avoid:
                ways[to] = ways[at] + [tuple(step.split("\t"))]
                queue.append(to)
    return ways


def route(here, target, avoid=()):
    """The shortest way without the presses that failed the last two times; only if there is none, with them."""
    bad = {tuple(k.split("\t", 1)) for k, n in cov.get("lost", {}).items() if n >= 2}
    way = ways_from(here, bad.union(avoid)).get(target)
    return ways_from(here, avoid).get(target) if way is None else way


def borrowed(els, target, used=()):
    """The press on this screen that led towards `target` from other screens (a tab, Search): a screen
    whose own buttons were all skipped as known has no ways of its own, and the explorer reopened
    the app there 50 times (2026-12-21)."""
    names, best = {st["name"]: sig for sig, st in cov["states"].items()}, None
    for e in els:
        if e["key"] in used:
            continue
        results = cov.get("shared", {}).get(f"{e['gid']}\ttap", [])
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
            expected = cov["edges"][here][step]
            e = next((x for x in els if x["key"] == key), None)
            if key not in (BACK, SCROLL) and e is None:
                avoid.add((here, step))  # not on the screen now
                cov.setdefault("lost", {})[f"{here}\t{step}"] = cov.get("lost", {}).get(f"{here}\t{step}", 0) + 1
                continue
            back() if key == BACK else scroll() if key == SCROLL else press(e, how)
            here, els = look()
            log_step("back" if key == BACK else "scroll" if key == SCROLL else "go", frm, here, e, how)
            if key == BACK and here != expected:
                learn_back(frm, here)
            elif here != expected:
                avoid.add((frm, step))
                add_edge(frm, key, how, here)
                cov.setdefault("lost", {})[f"{frm}\t{step}"] = cov.get("lost", {}).get(f"{frm}\t{step}", 0) + 1
            else:
                cov.get("lost", {}).pop(f"{frm}\t{step}", None)
        elif here and lent < 5 and (hop := borrowed(els, target, used.get(here, ()))):
            lent += 1
            used.setdefault(here, set()).add(hop[0]["key"])
            press(hop[0], "tap")
            here, els = look()
            log_step("go", frm, here, hop[0], "tap")
            if here == hop[1]:
                add_edge(frm, hop[0]["key"], "tap", here)
        elif here is None and not DESK:  # the app is behind another one: bring it to the front as it is
            if backs >= 4:
                break
            backs = 4
            launch()
            here, els = look()
            log_step("front", None, here)
        elif backs < 4 and not quits(here):
            backs += 1
            before = content
            back()
            here, els = look()
            log_step("back", frm, here)
            if here == frm and content == before:
                backs = 4  # Back does nothing here
            learn_back(frm, here)
        else:
            break
    if here == target:
        return here, els
    if here != next(iter(cov["states"])) or typed != reset_at:  # on the start page already: the same walk without 24 s
        relaunch()
        here, els = look()
        log_step("reopen", None, here)
    for _ in range(max_depth):
        way = route(here, target, avoid) if here else None
        e = next((x for x in els if way and x["key"] == way[0][0]), None)
        scrolls = bool(way) and way[0][0] == SCROLL
        if not e and not scrolls:
            break
        frm = here
        scroll() if scrolls else press(e, way[0][1])
        here, els = look()
        log_step("scroll" if scrolls else "go", frm, here, e, way[0][1])
    return here, els


def quits(sig):
    """Back on this screen closes the app (seen once), so it is not pressed there again."""
    return bool(sig and cov["states"][sig].get("quits"))


def how_of(k):
    return "long" if k.endswith("|long") else "edit" if k.endswith("|edit") else "tap"


def base(k):
    return k.removesuffix("|long").removesuffix("|edit")


# --by-page-kind: a button counts as pressed only where one with its name was pressed on this kind of page. "Delete"
# or "Add" does something else on another page (311 such buttons left, 2026-12-23); the frame around a page is shared.
BY_KIND = "--by-page-kind" in sys.argv
FRAME = re.compile(r"(back|.* tab \d+ of \d+|scrim|dismiss|dismiss menu|close|cancel|only on this device.*|page actions)$", re.I)
kind_done = {}


def kind_key(state, k):
    kind = [h for h in state["ident"]["heading"] if not is_content(h)] or state["ident"]["selected"]
    name = re.sub(r" \((long-press|type, select, format)\)$", "", state["elements"][k])
    return json.dumps([kind, bool(state["ident"]["overlay"]), re.sub(r"\d+", "#", name).strip().lower(), how_of(k)], ensure_ascii=False)


def elsewhere_only(state, k):
    """An app control pressed on other kinds of pages, not on this one."""
    if not BY_KIND or how_of(k) != "edit" and is_content(state["elements"][k]) or FRAME.match(state["elements"][k]):
        return False
    if not kind_done:
        for s in cov["states"].values():
            kind_done.update({kind_key(s, t): 1 for t, res in s["tried"].items() if t in s["elements"] and res != "gone"})
    return kind_key(state, k) not in kind_done


def alike(state, k):
    """Pressed on two other screens (or two rows) with the same result: the same control."""
    if base(k) in state.get("similar", ()) and how_of(k) == "tap":
        return True
    if elsewhere_only(state, k):
        return False
    results = cov.setdefault("shared", {}).get(f"{state['gids'].get(base(k))}\t{how_of(k)}", [])
    name = state["elements"][k].lower()
    same = len(results) >= 2 and results[-1] == results[-2]
    return len(results) >= 2 and (name == "back" or (same and not state["gids"][base(k)].startswith("row|"))
                                  or (how_of(k) == "long" and same))


# --group-content: with real notes on the pages the run found buttons faster than it pressed them (36 pressed,
# 61 found in 16 minutes, 2026-12-22): note titles, links, task rows, transcript lines. An app control is a label
# the app's own source has; anything else is content, and of each kind on a kind of page a few are pressed.
GROUP, EXAMPLES = "--group-content" in sys.argv, 3
APP_TEXT, APP_TEMPLATES = {"", "cut", "scrim"}, []  # no label, and what Flutter itself says
# shortcut: the controls that tell kinds of pages apart are counted when the run starts, so a first run (no
# coverage yet) knows a page only by heading and tabs; count again during the run when first runs use this.
COMMON = {c for c, n in collections.Counter(c.split("|", 1)[1] for s in cov["states"].values() for c in s["ident"]["controls"]).items()
          if n >= 20}
content_turn = True  # False while app controls are left: they go first


def app_text(root):
    """The texts in the app's source: whole ones, and patterns for those with a value in them."""
    for f in [*Path(root, "lib").rglob("*.dart"), *Path(root).glob("packages/*/lib/**/*.dart")]:
        for a, b in re.findall(r"""'((?:\\.|[^'\\\n])*)'|"((?:\\.|[^"\\\n])*)\"""", f.read_text(encoding="utf-8", errors="replace")):
            t = re.sub(r"\\(.)", r"\1", a or b).strip()
            if "$" not in t:
                APP_TEXT.add(t.lower())
            elif re.search(r"[A-Za-z]{4}", "".join(parts := re.split(r"\$\{[^}]*\}|\$\w+", t))):
                APP_TEMPLATES.append(re.compile(".+".join(map(re.escape, parts)), re.I))


def is_app_text(t, depth=0):
    """A label is a text of the app, two of them (title and description), or one cut at LABEL characters."""
    if t in APP_TEXT or len(t) > 6 and depth and any(a.startswith(t) for a in APP_TEXT):
        return True
    if depth < 3 and any(c == " " and t[:i] in APP_TEXT and is_app_text(t[i + 1:], depth + 1) for i, c in enumerate(t) if i > 1):
        return True
    return any(p.fullmatch(t) for p in APP_TEMPLATES)


@functools.lru_cache(None)
def is_content(label):
    plain = re.sub(r" \((long-press|type, select, format)\)$", "", label).strip()
    # "More Tab 4 of 4", "Unread · 1492": taken for note content, the More tab was never pressed (2026-12-23)
    plain = re.sub(r"( Tab \d+ of \d+| · \d+)$", "", plain)
    if re.match(r"Page \d{5}\b", plain):  # titles in the made-up vault; the app's own "Page $n" matches them all
        return True
    if re.match(r"(General|Extensions) .+ · ", plain):  # rows of Settings that end in a value
        return False
    return ", protected" in plain or not (is_app_text(plain.lower()) or len(plain) > LABEL - 3 and any(
        a.startswith(plain.lower()) for a in APP_TEXT))


@functools.lru_cache(None)
def page_kind(sig):
    """The page without its content: its app heading, tabs and the app controls that many pages share."""
    ident = cov["states"][sig]["ident"]
    controls = {c.split("|", 1)[1] for c in ident["controls"]}
    return json.dumps([[h for h in ident["heading"] if not is_content(h)], ident["selected"], ident["overlay"],
                       sorted(controls & COMMON)], ensure_ascii=False)


def content_kind(sig, k):
    state = cov["states"][sig]
    gid = str(state["gids"].get(base(k)))
    what = "link" if ", protected" in state["elements"][k] else "|".join([k.split("|")[0], gid.split("|")[0] if gid.startswith(("row|", "inrow|")) else ""])
    return f"{page_kind(sig)}\t{what}\t{how_of(k)}"


examples = {}  # kind of content -> what its presses opened


def note_example(sig, k, result):
    if GROUP and how_of(k) != "edit" and result != "gone" and is_content(cov["states"][sig]["elements"][k]):
        to = next((page_kind(s) for s, st in cov["states"].items() if result == f"-> {st['name']}"), result)
        examples.setdefault(content_kind(sig, k), []).append(to)


def enough(kind):
    """EXAMPLES presses, and the last ones opened no new kind of page."""
    seen = examples.get(kind, [])
    return len(seen) >= EXAMPLES and set(seen[-EXAMPLES:]) <= set(seen[:-EXAMPLES] or seen[:1])


if GROUP:
    app_text(Path(__file__).resolve().parents[2])
    if len(APP_TEXT) < 100:
        sys.exit("--group-content: no app source next to this script")
    for _sig, _state in cov["states"].items():
        for _k, _result in _state["tried"].items():
            if _k in _state["elements"]:
                note_example(_sig, _k, _result)


PHASES = ["tap", "long", "edit"]  # typing comes last: it changes the pages
ONE_VISIT = "--one-visit" in sys.argv  # taps, long presses and note rows of a page in one visit, no walk to a page
if ONE_VISIT:  # where every button is known from another page (143 such walks for 13 pages with new ones, 2026-12-23)
    PHASES = ["new", "edit"]


def phases():
    """The last third of the time belongs to long presses and typing: the taps alone filled 50 minutes."""
    return PHASES if FULL or deadline - time.time() > minutes * 60 / 3 else ["long", "edit", "tap"]


FULL = minutes == math.inf
REPEATS = "--repeats" in sys.argv
UNPRESSED = ONE_VISIT or "--unpressed" in sys.argv  # only buttons not pressed on any page yet; the last pass works that way too
if REPEATS:  # known buttons (a tab, a row like the others) on every page too, after everything new
    PHASES.append("again")


def todo(state, phase=None):
    keys = [k for k in state["elements"] if k not in state["tried"] and not skipped(state["elements"][k])]
    keys.sort(key=lambda k: "Tab #" not in k)  # the bottom bar first: it is the short way to everything else
    if UNPRESSED:
        keys = [k for k in keys if not cov.setdefault("shared", {}).get(f"{state['gids'].get(base(k))}\t{how_of(k)}") or elsewhere_only(state, k)]
    if GROUP:
        sig = state["name"].split("_", 1)[1]
        keys = [k for k in keys if how_of(k) == "edit" or not is_content(state["elements"][k])
                or content_turn and not enough(content_kind(sig, k))]
    known = {k for k in keys if state["elements"][k] in cov.setdefault("leaves_app", []) or alike(state, k)}
    if phase == "again":
        return [k for k in keys if k in known]
    if phase == "new":  # app controls first; a row of notes opens another page: last
        keys = sorted((k for k in keys if how_of(k) != "edit"), key=lambda k: (is_content(state["elements"][k]), how_of(k) == "tap") if is_content(state["elements"][k]) else (False, how_of(k) == "long"))
        phase = None
    return [k for k in keys if (phase is None or how_of(k) == phase) and (k not in known or REPEATS and phase is None)]


def new_buttons(state, phase):
    """How many different buttons wait on this page that were pressed on no page yet."""
    keys = {(state["gids"].get(base(k)), how_of(k)): k for k in todo(state, phase)}
    return sum(not cov.get("shared", {}).get(f"{g}\t{how}") or elsewhere_only(state, k) for (g, how), k in keys.items())


def misses(state, phase):
    """Visits in a row that got nothing done, per phase: after three the screen is left alone."""
    return state.get("missed", {}).get(phase, 0)


def scroll():
    """One page down in the largest scrolling area; True when the screen changed."""
    area = None
    for n in crawl.dump().iter("node"):
        m = re.match(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]", n.get("bounds", ""))
        if m and n.get("scrollable") == "true" and n.get("package", crawl.PKG) == crawl.PKG:
            x1, y1, x2, y2 = map(int, m.groups())
            if y2 - y1 > 0.25 * crawl.H and (area is None or (x2 - x1) * (y2 - y1) > area[0]):
                area = ((x2 - x1) * (y2 - y1), (x1 + x2) // 2, y1, y2)
    if not area or DESK:
        return False
    _, x, y1, y2 = area
    touch("swipe", str(x), str(int(y2 - 0.15 * (y2 - y1))), str(x), str(int(y1 + 0.2 * (y2 - y1))), "500")
    time.sleep(settle)
    return True


if not DESK:
    crawl.adb("logcat", "-c")
rotate = auto_rotate()
scales = animations(0)


@atexit.register
def put_back():
    """The phone's own settings, also after an error or Ctrl-C."""
    if not DESK:
        animations(scales)
        upright(rotate)


relaunch()
if PHONE_VAULT and not DESK:
    # The explorer once moved the vault to app storage and then refreshed a folder the app no longer used, for
    # two hours (2026-12-21). An open vault gets its _system/tylog.typ back within seconds.
    for _ in range(20):
        if "tylog.typ" in crawl.adb("shell", f"ls {shlex.quote(PHONE_VAULT)}/_system 2>/dev/null"):
            break
        time.sleep(1)
    else:
        sys.exit(f"the app does not have {PHONE_VAULT} open: choose it in More, Vaults, then start again")
upright()  # after the app is open and the first dump is done, so nothing at the start can undo it
here, els = look()
cov["states"][here]["quits"] = True
log_step("reopen", None, here)
save()
MAX_PAGES = 6
STALL = float(opt("--stall", "10")) * 60


def pressed_now():
    """Really pressed; "gone" (twice not on the page any more) is not a press, though it was counted as one
    until 2026-12-22."""
    return sum(r != "gone" for s in cov["states"].values() for r in s["tried"].values())


def gained():
    return len(cov["states"]) + sum(len(s["tried"]) for s in cov["states"].values())


# A run is a row of steps: go to one page and press up to STEP_PRESSES buttons there. Each has an
# expected time from the pace so far; a step that takes twice as long, or PROBE seconds with nothing
# new, is stuck: the explorer notes the page, leaves it alone and goes on from the start screen.
STEP_PRESSES, PROBE = 30, 120
steps = {"n": 0, "actions": 0, "began": time.time()}


def step_line(sig, pressed, took, expected, note=""):
    """progress.log: one line per step, for whoever watches the run."""
    now = time.time()
    counts = [len(todo(s)) for s in cov["states"].values()]
    if GROUP and not content_turn:  # content still to come: up to EXAMPLES of each kind
        ahead_of = {}
        for sig_, s in cov["states"].items():
            for k in s["elements"]:
                if k not in s["tried"] and how_of(k) != "edit" and is_content(s["elements"][k]) and not skipped(s["elements"][k]):
                    ahead_of[content_kind(sig_, k)] = ahead_of.get(content_kind(sig_, k), 0) + 1
        counts.append(sum(min(n, max(1, EXAMPLES - len(examples.get(kind, [])))) for kind, n in ahead_of.items() if not enough(kind)))
    ahead = sum(math.ceil(c / STEP_PRESSES) for c in counts)
    pace = (now - steps["began"]) / max(timing["presses"], 1)
    eta = time.strftime("%H:%M", time.localtime(now + sum(counts) * pace))
    with (out / "progress.log").open("a", encoding="utf-8") as f:
        f.write(f"{time.strftime('%H:%M:%S', time.localtime(now))} step {steps['n']}/{steps['n'] + ahead} "
                f"{cov['states'][sig]['name'][:4]} {pressed} presses in {took:.0f} s (expected {expected:.0f}); total "
                f"{timing['presses']} presses, {len(counts)} screens, {sum(counts)} left, ETA {eta} for what is known now{note}\n")


def escape(sig, phase, why, here, els):
    name = cov["states"][sig]["name"]
    cov.setdefault("stuck", []).append({"state": name, "why": why, "at": round(time.time() - timing["started"])})
    # the start page gets three tries: given up after one slow step, its More tab and with it all settings
    # stayed unpressed for 90 minutes (2026-12-23)
    first = sig == next(iter(cov["states"]))
    cov["states"][sig].setdefault("missed", {})[phase] = misses(cov["states"][sig], phase) + 1 if first else 3
    print(f"explorer: stuck on {name}: {why}; going on from the start screen", flush=True)
    return go(next(iter(cov["states"])), here, els)


# --ways FILE: hand-written ways, [{"name", "steps"}]. The Library and Search keep their last view and search, so a way
# recorded earlier ends on another look of the page (100 pages not reached, 2026-12-23). A step is a regex for a
# label, "section:X", "view:X" (Library) or "?regex" (only if it is there). Read again before every way.
WAYS, sweep = opt("--ways", None), {"root": None, "again": 0, "turns": 0}
SECTIONS = r"Notes|Articles|Screenshots|Tasks|Calendar|Audio|Boards"


def walk_way(steps):
    here, els = look()
    for _ in range(5):  # a page with the tabs first
        if any(re.match(r"Journal Tab", e["label"]) for e in els):
            break
        back()
        here, els = look()
        log_step("back", None, here)
        if here is None:
            break
    if not any(re.match(r"Journal Tab", e["label"]) for e in els):
        relaunch()
        here, els = look()
        log_step("reopen", None, here)
    for step in steps:
        if step == "scroll":
            scroll()
            here, els = look()
            continue
        if step.startswith("type:"):  # into the first field of the page, over what is there
            field = next((e for e in els if e["edit"]), None)
            if not field:
                return here, els, step
            touch("tap", str(field["x"]), str(field["y"]))
            time.sleep(1)
            touch("keyevent", "KEYCODE_MOVE_END", *["67"] * 40)
            touch("text", step[5:].replace(" ", "%s"))
            time.sleep(3)
            here, els = look()
            continue
        kind, _, what = step.partition(":") if step.startswith(("section:", "view:")) else ("", "", step.lstrip("?"))
        if kind:  # the button that shows the one in use opens the list; the choice is lowest on the screen
            now = r"(%s)$" % SECTIONS if kind == "section" else r"View: "
            opener = min((e for e in els if re.match(now, e["label"])), key=lambda e: e["y"], default=None)
            for _ in range(3):  # the Library can open on a page inside it: Back to its list
                if opener or here is None or quits(here):
                    break
                back()
                here, els = look()
                log_step("back", None, here)
                opener = min((e for e in els if re.match(now, e["label"])), key=lambda e: e["y"], default=None)
            if not opener:
                return here, els, step
            press(opener, "tap")
            frm, (here, els) = here, look()
            log_step("go", frm, here, opener, "tap")
        # the page may be scrolled: up to 4 pages down for a label that is not there
        for down in range(5):
            found = [e for e in els if re.match(what + "$" if kind else what, e["label"])]
            if found or step.startswith("?") or kind or not scroll():
                break
            here, els = look()
        if not found:
            if step.startswith("?"):
                continue
            return here, els, step
        e = max(found, key=lambda e: e["y"]) if kind else found[0]
        press(e, "tap")
        frm, (here, els) = here, look()
        log_step("go", frm, here, e, "tap")
        if here is None:
            back_in_app()
            here, els = look()
            return here, els, step
    return here, els, None


def way_phase(sig, tries=3):
    """What is left on an open page: the buttons first, then its fields, None when nothing is."""
    state = cov["states"][sig]
    if misses(state, "new") < tries and (new_buttons(state, "new") or not state.get("scrolled")):
        return "new"
    return "edit" if misses(state, "edit") < tries and new_buttons(state, "edit") else None


def next_way(here):
    """The page to visit now while a hand-written way is open, else opens the next way: (here, els) or None at the end."""
    def left(sig, tries=3):
        return sig and way_phase(sig, tries)
    if sweep["root"] and sweep["turns"] < 12 and left(here):
        sweep["turns"] += 1
        return look()
    ways = json.loads(Path(WAYS).read_text(encoding="utf-8"))
    done = cov.setdefault("ways", {})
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
            cov["states"][here].pop(k, None)
        if not sweep["again"]:
            cov["states"][here].pop("scrolled", None)
    print(f"explorer: way {way['name']}: {done[way['name']]} {cov['states'][here]['name'][:4] if here else '?'}", flush=True)
    save()
    return (here, els)


ended, last_pass, target_sig, target_phase = "the time was up", None, None, "tap"
progress = {"n": gained(), "at": time.time(), "probe": time.time()}
while time.time() < deadline:
    now = time.time()
    if gained() != progress["n"]:
        progress.update(n=gained(), at=now, probe=now)
    elif now - progress["at"] > STALL:
        ended = f"STALLED: nothing new for {STALL / 60:.0f} minutes"
        break
    try:
        if now - progress["probe"] > PROBE and target_sig:
            progress["probe"] = now
            here, els = escape(target_sig, target_phase, f"nothing new for {now - progress['at']:.0f} s", here, els)
            continue
        if targets and not flows_left():
            print(f"explorer: every flow of {', '.join(FEATURES)} seen", flush=True)
            ended = "every expected flow was seen"
            break
        content_turn = ONE_VISIT  # app controls first, wherever they are; note content after them
        # taps everywhere first, then long presses, then typing; nearest screen first
        near = ways_from(here) if here else {}
        known = {**ways_from(next(iter(cov["states"]), None)), **near}  # a page nobody knows the way to is not tried
        # not reached twice: left for the hand-written ways, listed as not reached in explore.md
        can = {k: s for k, s in cov["states"].items() if k in known and not (ONE_VISIT and s.get("fails", 0) >= 2)}
        phase = next((p for p in phases() if any(todo(s, p) and misses(s, p) < 3 for s in can.values())), None)
        unscrolled = [k for k, s in can.items() if not s.get("scrolled") and misses(s, PHASES[0]) < 3]
        if ONE_VISIT and phase == "new" and not any(new_buttons(s, "new") and misses(s, "new") < 3 for s in can.values()):
            phase = "edit" if any(todo(s, "edit") and misses(s, "edit") < 3 for s in can.values()) else "new"
        if (phase is None or phase == "edit" and phases() is PHASES and not ONE_VISIT) and unscrolled:
            phase = PHASES[0]
        if phase is None and GROUP:
            content_turn = True
            phase = next((p for p in phases() if any(todo(s, p) and misses(s, p) < 3 for s in can.values())), None)
        if phase is None:
            if FULL and pressed_now() != last_pass and any(
                    s.get("missed") or todo(s) or "gone" in s["tried"].values() for s in cov["states"].values()):
                last_pass = pressed_now()  # a full round tries what it gave up again until that presses nothing
                for s in cov["states"].values():
                    s.pop("missed", None)
                    s.pop("absent", None)
                    s["tried"] = {k: r for k, r in s["tried"].items() if r != "gone"}
                UNPRESSED = not REPEATS
                reset_at = -1  # on the seed vault again: pages the explorer's own edits replaced come back
                relaunch()
                here, els = look()
                log_step("reopen", None, here)
                continue
            if ONE_VISIT:
                print("explorer: not reached twice:", ", ".join(s["name"][:4] for s in cov["states"].values() if s.get("fails", 0) >= 2), flush=True)
            ended = "nothing reachable was left"
            break
        best = None
        for k, st in can.items():
            if misses(st, phase) >= 3 or not (todo(st, phase) or (phase == PHASES[0] and not st.get("scrolled"))):
                continue
            # pages whose last visit pressed nothing hold what is no longer on the screen: they come last. First where
            # the most buttons wait that were pressed nowhere yet, per step to get there: nearest first went round
            # the Library's many layouts while most of Settings was never opened (2026-12-23)
            steps_to = len(near[k]) if k in near else 15 + len(known[k])
            rank = (-relevance(st) if keywords else 0, st.get("fails", 0), not new_buttons(st, phase), misses(st, phase), -new_buttons(st, phase) / (steps_to + 2),
                    bool(st.get("scrolled")), steps_to)
            if ONE_VISIT:  # the open page first, then the most left per step of walking (a part never scrolled to: one)
                value = new_buttons(st, phase) + (0.05 if not st.get("scrolled") else 0)  # only to scroll: last
                rank = (k != here, st.get("fails", 0), misses(st, phase), -value / (steps_to + 2), steps_to)
            if best is None or rank < best[0]:
                best = (rank, k)
        if WAYS:
            opened = next_way(here)
            if opened:  # else none is open: the page picked above. The file is read again before the next page
                here, els = opened
                progress.update(at=time.time(), probe=time.time())
                if not here or not sweep["root"] or not way_phase(here):
                    continue
                phase, best = way_phase(here), ((0,), here)
        sig = best[1]
        state = cov["states"][sig]
        target_sig, target_phase = sig, phase
        steps["n"] += 1
        began, pressed = time.time(), 0
        planned = min(STEP_PRESSES, len(todo(state, phase)))
        expected = (planned + min(best[0][-1], 5) + 1) * max((began - steps["began"]) / max(steps["actions"], 1) if steps["actions"] > 20 else 1.5, 0.5)
        here, els = go(sig, here, els)
        if here != sig:
            step_line(sig, 0, time.time() - began, expected, "; page not reached")
            # go() tried several ways and reopened the app; often it is an older version of a page that
            # the explorer's own edits changed. The last pass tries it once more on a fresh seed vault.
            state.setdefault("missed", {})[phase] = 3
            state["fails"] = state.get("fails", 0) + 1  # kept over restarts: such pages come after all others
            progress.update(at=time.time(), probe=time.time())  # one page less to look for: not stuck
            save()
            continue
        state.pop("fails", None)
        done = (len(state["tried"]), state.get("scrolled"))
        pages = 0
        stuck = None
        while time.time() < deadline and here == sig and pressed < STEP_PRESSES:
            if time.time() - began > max(2 * expected, 30):
                stuck = f"step took {time.time() - began:.0f} s, expected {expected:.0f}"
                break
            on_screen = {x["key"]: x for x in els}
            full = next((k for k in todo(state, phase) if base(k) in on_screen), None)
            if full is None:  # nothing left in view: one page down
                before = content
                if pages >= MAX_PAGES or not scroll():
                    pages = None
                else:
                    pages += 1
                    here, els = look()
                    if content == before:
                        pages = None
                    elif here and here != sig:
                        add_edge(sig, SCROLL, "tap", here)
                if pages is None:
                    state["scrolled"] = True
                    break
                continue
            how, e = how_of(full), on_screen[base(full)]
            before = content
            timing["presses"] += 1
            pressed += 1
            press(e, how)
            crash = crashed()
            after, after_els = look()
            result = "changed in place" if content != before else "no change"
            if crash:
                result = "crash"
                cov["crashes"].append({"state": state["name"], "element": state["elements"][full], "log": crash[:5]})
            elif after is None:
                result = "left app"
                cov["left_app"].append({"state": state["name"], "element": state["elements"][full], "front": front_pkg})
                if front_pkg != "com.android.systemui" and "launcher" not in front_pkg:  # a person at the phone
                    leaves_app(state["elements"][full])
                    close_other(front_pkg)
            elif after != sig:
                result = f"-> {cov['states'][after]['name']}"
                add_edge(sig, base(full), how, after)
            state["tried"][full] = result
            kind_done[kind_key(state, full)] = 1
            note_example(sig, full, result)
            cov.setdefault("shared", {}).setdefault(f"{e['gid']}\t{how}", []).append(result)
            log_step("press", sig, after, e, how)
            save()
            here, els = after, after_els
            if here is None:
                back_in_app()
                here, els = look()
                log_step("back", None, here)
            elif here != sig and not quits(here):
                if not cov["edges"].get(here, {}).get(f"{BACK}\ttap"):
                    add_edge(here, BACK, "tap", sig)  # likely; learn_back() corrects it
                if not (todo(cov["states"][here], phase) and misses(cov["states"][here], phase) < 3):
                    back()  # nothing left to press there: close the menu or page the press opened
                    here, els = look()
                    log_step("back", after, here)
                    learn_back(after, here)
                # otherwise it is finished first, while it is open (going back after every press and
                # finding the way there again took 69% of the time, 2026-12-21)
        if here == sig:  # what is still untried was on the screen before and is not now
            for k in todo(state, phase):
                state.setdefault("absent", {})[k] = state.setdefault("absent", {}).get(k, 0) + 1
                if state["absent"][k] >= 2:
                    state["tried"][k] = "gone"
        # Only a visit that got something done counts: a page that turns into another one when it scrolls was
        # reached and left 600 times in 36 minutes (2026-12-21).
        moved = (len(state["tried"]), state.get("scrolled")) != done
        state.setdefault("missed", {})[phase] = 0 if moved else misses(state, phase) + 1
        step_line(sig, pressed, time.time() - began, expected, f"; STUCK: {stuck}" if stuck else "")
        if stuck and not moved:
            here, els = escape(sig, phase, stuck, here, els)
        save()

    except (SystemExit, subprocess.TimeoutExpired, *((Exception,) if DESK else ())) as error:
        # adb hung or no screen dump (on the desktop also a UI Automation error): start over
        print(f"explorer: {error}; relaunching", file=sys.stderr)
        here, els = None, []
        try:
            relaunch()
            here, els = look()
        except (SystemExit, subprocess.TimeoutExpired):
            time.sleep(10)

if DESK:
    desktop.stop()
else:
    put_back()
    crawl.u2_stop()
spent = time.time() - timing["started"]
timing_line = (f"Where the time went this run: {spent / 60:.0f} min, {timing['presses']} presses "
               f"({60 * timing['presses'] / max(spent, 1):.1f}/min); screen dumps {timing['dumps']} x "
               f"{timing['dump_s'] / max(timing['dumps'], 1):.1f} s = {100 * timing['dump_s'] / max(spent, 1):.0f}%; "
               f"relaunches {timing['relaunches']} = {100 * timing['relaunch_s'] / max(spent, 1):.0f}% "
               "(a relaunch's own dumps count in both).\n")
cov.setdefault("timings", []).append({k: round(v, 1) for k, v in timing.items()})
found = sum(len(s["elements"]) for s in cov["states"].values())
tried = pressed_now()
# The number that counts: different buttons, one that is on many pages (a tab, Back) once. Everything not
# pressed counts as not pressed, also what was skipped on purpose (owner, 2026-12-22).
buttons = {}
for s in cov["states"].values():
    for k in s["elements"]:
        b = (s["gids"].get(base(k)), how_of(k))
        buttons[b] = buttons.get(b, False) or s["tried"].get(k, "gone") != "gone"
different, done_different = len(buttons), sum(buttons.values())
unreached = sum(1 for s in cov["states"].values() if any(n >= 3 for n in s.get("missed", {}).values()))
pct = 100 * done_different / max(different, 1)
cov["coverage_pct"] = round(pct, 1)
save()
start = next(iter(cov["states"]), None)
left = []  # everything not pressed, with the reason
for sig, st in cov["states"].items():
    for k, v in st["elements"].items():
        if k in st["tried"]:
            why = "no longer on the page" if st["tried"][k] == "gone" else None
        elif skipped(v):
            why = "risky: it could end the test, open another app or play sound, or reach outside the test vault"
        elif not REPEATS and v in cov.get("leaves_app", []):
            why = "opens another Android app, tried once elsewhere"
        elif GROUP and how_of(k) != "edit" and is_content(v) and enough(content_kind(sig, k)):
            why = "note content: enough examples of this kind were pressed on this kind of page"
        elif not REPEATS and alike(st, k):
            why = "the same button or kind of row gave the same result twice"
        else:
            why = "no known way to the page" if route(start, sig) is None else "the page could not be reached again" \
                if any(n >= 3 for n in st.get("missed", {}).values()) else ended
            if cov.get("shared", {}).get(f"{st['gids'].get(base(k))}\t{how_of(k)}"):
                why += ", but the same button was pressed on another page"
        if why:
            left.append((why, st["name"], v))
dead = [(s["name"], s["elements"][k]) for s in cov["states"].values()
        for k, v in s["tried"].items() if v == "no change"]
lines = [f"# Explorer: {pct:.0f}% of the different buttons pressed\n",
         f"{done_different} of {different} different buttons (one that is on many pages counts once); "
         f"{tried} of {found} when every button on every page counts. {len(cov['states'])} screen states, "
         f"{unreached} given up, {cov['runs']} runs.\n",
         f"Ended because {ended}.\n",
         timing_line,
         f"## Crashes ({len(cov['crashes'])})\n", "| State | Element | Log |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['element']} | {c['log'][0][:120]} |" for c in cov["crashes"]]
if targets:
    unseen = flows_left()
    lines += [f"\n## Features {', '.join(FEATURES)}: {len(targets) - len(unseen)} of {len(targets)} flows seen\n"]
    lines += [f"- not seen: {fid} \"{targets[fid]}\"" for fid in unseen]
lines += [f"\n## Stuck ({len(cov.get('stuck', []))})\n", "| State | Why | After |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['why']} | {c['at'] // 60} min |" for c in cov.get("stuck", [])]
lines += [f"\n## Left the app ({len(cov['left_app'])})\n", "| State | Element | Now in front |", "|---|---|---|"]
lines += [f"| {c['state']} | {c['element']} | {c['front']} |" for c in cov["left_app"][:50]]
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
for sig, st in cov["states"].items():
    way, at, steps = route(start, sig), start, []
    for key, how, *more in way or []:
        steps.append({"screen": cov["states"][at]["name"], "press": "Back" if key == BACK else "Scroll down" if key == SCROLL else cov["states"][at]["elements"].get(key, key), "how": how, "key": key})
        at = cov["edges"][at]["\t".join((key, how, *more))]
    routes[st["name"]] = {"heading": st["ident"]["heading"] or st["ident"]["selected"], "steps": steps if way is not None else None}
(out / "routes.json").write_text(json.dumps(routes, indent=1, ensure_ascii=False), encoding="utf-8")
(out / "explore.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
print(f"explorer: {pct:.0f}% of {different} different buttons over {len(cov['states'])} states")
if ended.startswith("STALLED"):
    print(f"explorer: {ended}", file=sys.stderr)
    sys.exit(3)
