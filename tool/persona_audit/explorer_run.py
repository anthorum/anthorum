"""What one run of the explorer (explorer.py) shares: its options, what is known of the app (`cov`, kept in
coverage.json) and where the run is now. Nothing is touched before start()."""
import json
import math
import os
import re
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "tool/app_audit"), str(Path(__file__).resolve().parent)]

argv = []


def opt(name, default):
    return argv[argv.index(name) + 1] if name in argv else default


typed = 0  # how many lines the run typed
reset_at = -1  # value of `typed` at the last vault reset
died = False
content = ""  # everything the last screen said, also what does not make a new state (typed text, a month name)
front_pkg = ""  # the app whose screen the last dump showed
STEP_PRESSES = 30  # up to so many buttons of a page in one step
content_turn = True  # False while app controls are left: they go first


def start(words):
    """Reads the options and the coverage of earlier runs; `words` is sys.argv."""
    global serial, out, argv, minutes, max_depth, settle, crawl, phone_vault, desktop, DESK, SAME_KIND, cov_file, cov
    global deadline, FEATURES, targets, keywords, seen_labels, SEED, EXTENSIONS, PHONE_VAULT, WAYS_FILE, STALL, timing
    global steps, BY_KIND, GROUP, PHASES, ONE_VISIT, FULL, REPEATS, UNPRESSED
    argv = words
    serial, out = argv[1], Path(argv[2]).resolve()
    minutes, max_depth = float(opt("--minutes", "45").replace("full", "inf")), int(opt("--max-depth", "6"))
    settle = float(opt("--settle", "0.6"))
    if "--fast-dump" in argv:  # screen dumps through the uiautomator2 helper on the phone (crawl.u2_device)
        os.environ["ANTHORUM_U2"] = "1"
    os.environ.update(ANDROID_SERIAL=serial, RUN_DIR=str(out))
    import crawl as _crawl  # reads the serial and the folder when it is imported
    import phone_vault as _phone_vault
    from extensions import app_extensions
    crawl, phone_vault = _crawl, _phone_vault
    DESK = serial == "desktop"
    if DESK:  # the same dump and front-app checks, from the Windows desktop test copy
        import desktop as _desktop
        desktop = _desktop
        desktop.configure(opt("--exe", None) or sys.exit("--desktop needs --exe <Anthorum.exe>"),
                          opt("--home", None) or sys.exit("--desktop needs --home <test app folder>"),
                          opt("--vault", None) or sys.exit("--desktop needs --vault <test vault>"),
                          tuple(int(v) for v in opt("--size", "1280x800").split("x")))
        crawl.dump, crawl.front, crawl.PKG = desktop.dump, desktop.front, desktop.PKG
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

    # --features devices,notes: press those features' screens first and stop once every flow's
    # expected label (test/features/<id>.yaml) has been seen; without it, stop when nothing is left
    FEATURES = [f for f in opt("--features", "").split(",") if f]
    targets, keywords = {}, set()
    if FEATURES:
        import yaml
        for fid in FEATURES:
            fmap = yaml.safe_load((ROOT / f"test/features/{fid}.yaml").read_text(encoding="utf-8"))
            keywords |= set(re.findall(r"[a-z]{4,}", fmap["title"].lower()))
            for flow in fmap.get("flows", []):
                if flow.get("expect"):
                    targets[flow["id"]] = _norm(str(flow["expect"]))
                    keywords |= set(re.findall(r"[a-z]{4,}", str(flow["expect"]).lower()))
    seen_labels = set(cov.get("seen_labels", []))

    SEED = ROOT / "test/personas/seed"
    if os.environ.get("ANTHORUM_SEED_VAULT"):  # a private local test vault, for example a sample of a real one
        SEED = Path(os.environ["ANTHORUM_SEED_VAULT"]).expanduser().resolve()
        made_up = (SEED / ".made-up").is_file()  # from make_vault.py
        if not made_up and not (SEED / "_system/tylog.typ").is_file():
            sys.exit(f"ANTHORUM_SEED_VAULT={SEED} is not a vault")
        if not made_up:
            (out / "PRIVATE").write_text("real notes on these screens: local reviewers only\n", encoding="utf-8")
    EXTENSIONS = app_extensions()
    PHONE_VAULT = opt("--phone-vault", None)  # night.py --vault: the phone's test vault folder

    # --by-page-kind: a button counts as pressed only where one with its name was pressed on this kind of page. "Delete"
    # or "Add" does something else on another page (311 such buttons left, 2026-12-23); the frame around a page is shared.
    BY_KIND = "--by-page-kind" in argv
    GROUP = "--group-content" in argv
    PHASES = ["tap", "long", "edit"]  # typing comes last: it changes the pages
    ONE_VISIT = "--one-visit" in argv  # taps, long presses and note rows of a page in one visit, no walk to a page
    if ONE_VISIT:  # where every button is known from another page (143 such walks for 13 pages with new ones, 2026-12-23)
        PHASES = ["new", "edit"]
    FULL = minutes == math.inf
    REPEATS = "--repeats" in argv
    UNPRESSED = ONE_VISIT or "--unpressed" in argv  # only buttons not pressed on any page yet; the last pass works that way too
    if REPEATS:  # known buttons (a tab, a row like the others) on every page too, after everything new
        PHASES.append("again")
    STALL = float(opt("--stall", "10")) * 60
    WAYS_FILE = opt("--ways", None)

    timing = {"dump_s": 0.0, "dumps": 0, "relaunch_s": 0.0, "relaunches": 0, "presses": 0, "started": time.time()}
    steps = {"n": 0, "actions": 0, "began": time.time()}
    dump = crawl.dump

    def timed_dump():
        t = time.time()
        try:
            return dump()
        finally:
            timing["dump_s"] += time.time() - t
            timing["dumps"] += 1

    crawl.dump = timed_dump


def _norm(t):
    return re.sub(r"\s+", " ", re.sub(r"\d+", "#", t.lower())).strip(" .·:")


def flows_left():
    return [fid for fid, want in targets.items()
            if not any(want == l or (len(want) > 3 and want in l) for l in seen_labels)]


def save():
    cov["seen_labels"] = sorted(seen_labels)
    tmp = cov_file.with_suffix(".tmp")
    tmp.write_text(json.dumps(cov, indent=1, ensure_ascii=False), encoding="utf-8")
    tmp.replace(cov_file)


def phases():
    """The last third of the time belongs to long presses and typing: the taps alone filled 50 minutes."""
    return PHASES if FULL or deadline - time.time() > minutes * 60 / 3 else ["long", "edit", "tap"]


def log_step(kind, frm, to, e=None, how="", label=""):
    """steps.jsonl: every press in order, so a flow can be read back and played again."""
    name = lambda sig: cov["states"][sig]["name"] if sig in cov["states"] else front_pkg  # noqa: E731
    steps["actions"] += 1
    with (out / "steps.jsonl").open("a", encoding="utf-8") as f:
        f.write(json.dumps({"t": round(time.time() - timing["started"], 1), "run": cov["runs"], "kind": kind,
                            "from": name(frm), "to": name(to), "how": how, "label": e["label"] if e else label,
                            "key": e["key"] if e else "", "at": [e["x"], e["y"]] if e else None},
                           ensure_ascii=False) + "\n")
