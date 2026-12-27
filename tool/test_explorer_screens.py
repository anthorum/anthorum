"""The explorer's idea of "the same screen" and "the same button": without it the night of 2026-12-21
counted one day page and one search page as 40 screens and pressed 10% of the app."""
import importlib
import json
import os
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent / "persona_audit"))
PKG = "org.anthorum.app.profiletest"
PARTS = ("run", "pages", "device", "ways", "report")


def fresh(monkeypatch, argv):
    """The explorer as a new process has it: each part keeps what it learned in its module."""
    for name in ("explorer", *(f"explorer_{part}" for part in PARTS)):
        monkeypatch.delitem(sys.modules, name, raising=False)
    monkeypatch.setattr(sys, "path", list(sys.path))
    script = importlib.import_module("explorer")
    return script, ["explorer.py", *map(str, argv)]


@pytest.fixture
def explorer(tmp_path, monkeypatch):
    """The parts of the explorer, started, with nothing pressed."""
    for name, value in {"ANDROID_SERIAL": "x", "RUN_DIR": str(tmp_path), "SCREEN_W": "1080", "SCREEN_H": "2340"}.items():
        monkeypatch.setenv(name, value)
    monkeypatch.delitem(sys.modules, "crawl", raising=False)
    script, argv = fresh(monkeypatch, ["x", tmp_path])
    script.run.start(argv)
    script.pages.start()
    yield script
    sys.modules.pop("crawl", None)
    os.environ.pop("ANTHORUM_U2", None)


def screen(*items, pkg=PKG):
    root = ET.Element("hierarchy")
    for label, box, *flags in items:
        x1, y1, x2, y2 = box
        ET.SubElement(root, "node", {
            "content-desc": label, "bounds": f"[{x1},{y1}][{x2},{y2}]", "class": "android.widget.Button",
            "package": pkg, "clickable": str("text" not in flags).lower(), "selected": str("selected" in flags).lower()})
    return root


def tabs(selected):
    return [(f"{t}\nTab {i + 1} of 4", (i * 270, 2100, i * 270 + 270, 2300), *(["selected"] if t == selected else []))
            for i, t in enumerate(["Today", "Journal", "Library", "More"])]


DAY = [("Mon 21 Dec", (100, 100, 400, 200)), ("Read or edit", (500, 100, 600, 200)), ("Sync", (650, 100, 750, 200)),
       ("Search", (800, 100, 900, 200))]


def learn(x, root):
    els = x.pages.elements(root)
    ident = x.pages.identity(root, els)
    sig = x.pages.match(ident)
    if sig is None:
        sig = f"s{len(x.run.cov['states'])}"
        x.run.cov["states"][sig] = {"ident": ident, "name": sig, "tried": {}, "elements": {}, "gids": {}}
    return sig


def test_typed_text_and_the_selection_menu_are_the_same_screen(explorer):
    first = learn(explorer, screen(*DAY, *tabs("Today")))
    later = screen(*DAY, ("Paste", (100, 500, 200, 560)), ("Undo", (300, 500, 400, 560)),
                   ("Tea with Lena at five", (40, 700, 1040, 800)), *tabs("Today"))
    assert learn(explorer, later) == first


def test_another_tab_a_sheet_and_another_heading_are_other_screens(explorer):
    found = [learn(explorer, s) for s in (
        screen(*DAY, *tabs("Today")),
        screen(*DAY, *tabs("Journal")),
        screen(("Edit", (600, 200, 900, 300)), ("Read", (600, 300, 900, 400)), ("Dismiss menu", (0, 0, 1080, 2340))),
        screen(("Sync", (200, 100, 400, 180), "text"), ("Back", (0, 100, 100, 200))),
        screen(("Vaults", (200, 100, 400, 180), "text"), ("Back", (0, 100, 100, 200))))]
    assert len(set(found)) == 5


def test_only_the_app_is_pressed_and_another_app_is_not_a_screen(explorer):
    root = screen(*DAY)
    root.extend(screen(("Wifi", (0, 0, 50, 50)), pkg="com.android.systemui"))
    assert explorer.pages.front_of(root) == PKG
    assert "Wifi" not in [e["label"] for e in explorer.pages.elements(root)]
    root.extend(screen(("Allow", (0, 0, 50, 50)), pkg="com.android.permissioncontroller"))
    assert explorer.pages.front_of(root) == "com.android.permissioncontroller"


def test_what_is_inserted_in_a_page_is_not_another_screen(explorer):
    first = learn(explorer, screen(*DAY, *tabs("Today")))
    inserted = [(f"{t}, in the note\n{t}", (100, 400 + 100 * i, 400, 480 + 100 * i))
                for i, t in enumerate(["2026-12-21", "Page break", "Design history class", "Heading"])]
    assert learn(explorer, screen(*DAY, *inserted, *tabs("Today"))) == first


def test_every_month_of_a_calendar_is_one_page(explorer):
    def month(name, day):
        return screen((f"{name} 2026", (100, 100, 500, 200), "text"), ("Next month", (900, 100, 1000, 200)),
                      (f"1, {day}, {name} 1, 2026", (100, 400, 200, 500)), ("Done", (100, 900, 300, 1000)))
    first = learn(explorer, month("December", "Tuesday"))
    assert learn(explorer, month("September", "Friday")) == first
    assert learn(explorer, screen(("You may go", (100, 100, 500, 200), "text"), ("Done", (100, 900, 300, 1000)))) != first


def test_the_way_to_a_screen_uses_known_presses(explorer):
    explorer.ways.add_edge("a", "Button|More|1", "tap", "b")
    explorer.ways.add_edge("b", "Button|Settings|2", "tap", "c")
    explorer.ways.add_edge("c", explorer.ways.BACK, "tap", "b")
    assert explorer.ways.route("a", "c") == [("Button|More|1", "tap"), ("Button|Settings|2", "tap")]
    assert explorer.ways.route("c", "b") == [("BACK", "tap")]
    assert explorer.ways.route("c", "a") is None


def test_a_press_that_leads_elsewhere_keeps_both_ways(explorer):
    for to in ("library", "search", "search", "library"):
        explorer.ways.add_edge("today", "Button|Library|1", "tap", to)
    explorer.ways.add_edge("search", "Button|Library|2", "tap", "library")
    assert explorer.ways.route("today", "library") == [("Button|Library|1", "tap")]
    assert explorer.ways.route("today", "search") == [("Button|Library|1", "tap", "1")]
    avoid = {("today", "Button|Library|1\ttap")}  # it did not work this time: another way, nothing is forgotten
    assert len(explorer.ways.route("today", "library", avoid)) == 2
    assert explorer.ways.route("today", "library") == [("Button|Library|1", "tap")]


def test_a_new_screen_without_ways_of_its_own_uses_the_tabs(explorer):
    x = explorer
    library = learn(x, screen(("Search the library", (100, 100, 900, 200)), *tabs("Library")))
    x.ways.add_edge(library, "Button|Tree|1", "tap", "tree")
    here = screen(("Something new", (100, 100, 900, 200)), *tabs("Today"))
    lost = learn(x, here)
    els = x.pages.elements(here)
    assert x.ways.route(lost, "tree") is None and x.ways.borrowed(els, "tree") is None
    tab = next(e for e in els if e["label"].startswith("Library"))
    x.run.cov["shared"] = {f"{tab['gid']}\ttap": [f"-> {library}"] * 2}
    assert x.ways.borrowed(els, "tree") == (tab, library)


def test_the_same_button_with_the_same_result_twice_is_not_pressed_again(explorer):
    state = {"elements": {"k": "Search", "row": "Settings"}, "gids": {"k": "Button|Search", "row": "row|x"}, "tried": {}}
    shared = explorer.run.cov.setdefault("shared", {})
    shared["Button|Search\ttap"] = ["-> s1"]
    assert explorer.pages.todo(state) == ["k", "row"]
    shared["Button|Search\ttap"] = ["-> s1", "-> s1"]
    shared["row|x\ttap"] = ["-> s1", "-> s1"]  # rows of a settings list open different pages
    assert explorer.pages.todo(state) == ["row"]
    shared["Button|Search\ttap"] = ["-> s1", "-> s2"]
    assert explorer.pages.todo(state) == ["k", "row"]


def test_android_17_front_app_line(explorer, monkeypatch):
    crawl = explorer.run.crawl
    for line in ("    mResumedActivity: ActivityRecord{1 u0 org.x/.Main t1}", "  ResumedActivity: ActivityRecord{1 u0 org.x/.Main t1}"):
        monkeypatch.setattr(crawl, "adb", lambda *a, **k: line)
        assert crawl.front() == "org.x"


def touched(args):
    """A tap or swipe without the check for a notification in front of it: ("shell", "input", "tap", x, y)."""
    return ("shell", *args[-1].split("|| ")[-1].split()) if "|| input" in str(args[-1]) else args


class FakeApp:
    """A small app behind crawl.py's functions, with its own clock. Search is the trap of 2026-12-21:
    its List and Tree buttons leave when the page scrolls, so it then looks like another screen."""
    PKG, W, H = PKG, 1080, 2340
    uses_folder, unplugged = True, False

    def __init__(self):
        self.settings = {"window_animation_scale": "0.5", "accelerometer_rotation": "1"}
        self.now, self.at, self.scrolled, self.presses, self.written = 1000.0, "today", False, [], False

    def page(self):
        rows = {
            "today": [*DAY, *tabs("Today"), *([] if not self.written else [
                (f"Block {c}", (100, 400 + 200 * i, 400, 500 + 200 * i)) for i, c in enumerate("abcdef")])],
            "journal": [("Pick a date", (100, 100, 400, 200)), *tabs("Journal")],
            "search": [("Library", (200, 100, 500, 180), "text"), ("Back", (0, 100, 100, 200)),
                       ("Results, 9 notes", (0, 400, 1080, 2300), "text", "scroll"),
                       *([] if self.scrolled else [("List", (100, 300, 200, 380), "long"), ("Tree", (250, 300, 350, 380)),
                                                   ("Clear the search", (600, 300, 900, 380))])],
        }[self.at]
        root = screen(*rows)
        for node, row in zip(root, rows):
            if "scroll" in row:
                node.set("scrollable", "true")
            if "long" in row:
                node.set("long-clickable", "true")
        return root

    def dump(self):
        self.now += 0.05
        return self.page()

    def adb(self, *args, **kwargs):
        args = touched(args)
        if args[:2] == ("exec-out", "screencap"):
            return b"png"
        if args[:3] == ("shell", "input", "swipe") and args[-1] == "500":
            self.scrolled = self.at == "search"
        elif args[:3] == ("shell", "input", "tap"):
            x, y = int(args[3]), int(args[4])
            for node in reversed(list(self.page())):
                x1, y1, x2, y2 = map(int, node.get("bounds")[1:-1].replace("][", ",").split(","))
                if node.get("clickable") == "true" and x1 <= x < x2 and y1 <= y < y2:
                    label = node.get("content-desc").split("\n")[0]
                    self.presses.append(label)
                    goes = {"Search": "search", "Journal": "journal", "Today": "today", "Back": "today"}
                    self.written = self.written or label == "Pick a date"  # Today is another page from now on
                    if label in goes:
                        self.at, self.scrolled = goes[label], False
                    break
        elif args[:4] == ("shell", "input", "keyevent", "4") or "force-stop" in args:
            self.at, self.scrolled = "today", False
        elif "-mindepth 1 -delete" in args[-1]:  # the seed vault is copied in again
            self.written = False
        elif "/_system 2>" in args[-1]:
            return "settings tylog.typ" if self.uses_folder else "settings"
        elif args[:2] == ("shell", "settings"):
            if self.unplugged:
                return ""
            if args[2] == "get":
                return self.settings.get(args[4], "null") + "\n"
            self.settings[args[4]] = args[5]
        return ""


def run_on(app, tmp_path, monkeypatch, *options):
    import time
    import types
    fake = types.ModuleType("crawl")
    for name, value in {"PKG": PKG, "W": app.W, "H": app.H, "dump": app.dump, "adb": app.adb, "fast": lambda: False,
                        "front": lambda: PKG, "launch": lambda: None, "u2_stop": lambda: None,
                        "to_json": lambda root: {}}.items():
        setattr(fake, name, value)
    monkeypatch.setitem(sys.modules, "crawl", fake)
    for name in ("ANDROID_SERIAL", "RUN_DIR"):
        monkeypatch.setenv(name, "x")
    monkeypatch.setattr(time, "time", lambda: app.now)
    monkeypatch.setattr(time, "sleep", lambda s: setattr(app, "now", app.now + s))
    script, argv = fresh(monkeypatch, ["x", tmp_path, "--phone-vault", "/sdcard/TyLogPersonaVault", *options])
    script.main(argv)
    return (tmp_path / "explore.md").read_text(encoding="utf-8")


@pytest.mark.parametrize("minutes", ["45", "full", "full --repeats"])
def test_a_run_on_a_fake_app_ends_and_presses_everything(tmp_path, monkeypatch, minutes):
    app = FakeApp()
    report = run_on(app, tmp_path, monkeypatch, "--minutes", *minutes.split())
    assert "Ended because nothing reachable was left" in report and "## Not pressed" in report
    if "--repeats" in minutes:  # the tabs too, on every page that has them
        pressed = {(r["from"], r["label"]) for r in map(json.loads, (tmp_path / "steps.jsonl").read_text().splitlines())
                   if r["kind"] == "press"}
        states = json.loads((tmp_path / "coverage.json").read_text())["states"].values()
        assert {(s["name"], label) for s in states for label in s["elements"].values() if "Tab" in label} <= pressed
        assert "the same button" not in report
    assert app.now < 1000 + 10 * 60, "it went on walking with nothing left to press"
    kinds = [json.loads(line)["how"] for line in (tmp_path / "steps.jsonl").read_text().splitlines() if '"press"' in line]
    assert {"tap", "long"} <= set(kinds)
    assert {"Search", "Journal", "Pick a date", "Read or edit", "List", "Tree", "Clear the search"} <= set(app.presses)


def test_the_phones_own_settings_come_back(tmp_path, monkeypatch, capsys):
    import atexit
    app, ends = FakeApp(), []
    app.settings["user_rotation"] = "0"
    before = dict(app.settings)
    monkeypatch.setattr(atexit, "register", lambda run, *args: ends.append(lambda: run(*args)))
    app.uses_folder = False  # it stops halfway
    with pytest.raises(SystemExit):
        run_on(app, tmp_path, monkeypatch, "--minutes", "full")
    assert app.settings["window_animation_scale"] == "0"
    app.unplugged = True
    ends[0]()
    assert "settings put global window_animation_scale 0.5" in capsys.readouterr().err
    app.unplugged = False
    ends[0]()
    assert {k: app.settings[k] for k in before} == before and capsys.readouterr().err == ""


def test_a_phone_that_does_not_answer_is_left_as_it_is(tmp_path, monkeypatch):
    app = FakeApp()
    app.unplugged, before = True, dict(app.settings)
    with pytest.raises(SystemExit, match="nothing was changed"):
        run_on(app, tmp_path, monkeypatch, "--minutes", "full")
    assert app.settings == before


def test_a_run_does_not_start_when_the_app_uses_another_vault(tmp_path, monkeypatch):
    app = FakeApp()
    app.uses_folder = False
    with pytest.raises(SystemExit, match="does not have"):
        run_on(app, tmp_path, monkeypatch, "--minutes", "full")
    assert app.presses == []


def test_buttons_that_take_the_test_vault_away_are_never_pressed(explorer):
    for label in ("Move to app storage", "Delete permanently…", "Disconnect (keep files)", "Publish posts at once Off", "Publish", "Save and publish",
                  "TyLogPersonaVault\nApp storage"):
        assert explorer.pages.SKIP.search(label), label
    for label in ("Delete", "Vaults", "TyLogPersonaVault\nPaused", "Add or create vault\nApp storage or external folder"):
        assert not explorer.pages.SKIP.search(label), label


def test_a_full_run_that_finds_nothing_new_stops_with_an_alarm(tmp_path, monkeypatch):
    app = FakeApp()
    good, app.dump = app.dump, lambda: good() if app.now < 1030 else sys.exit("no screen dump")
    with pytest.raises(SystemExit) as stop:
        run_on(app, tmp_path, monkeypatch, "--minutes", "full")
    assert stop.value.code == 3 and "STALLED" in (tmp_path / "explore.md").read_text(encoding="utf-8")


def test_a_page_that_swallows_time_is_left_and_the_run_goes_on(tmp_path, monkeypatch):
    app = FakeApp()
    good = app.adb

    def slow(*args, **kwargs):  # every press on Search hangs until adb gives up
        args = touched(args)
        if app.at == "search" and args[:3] == ("shell", "input", "tap"):
            app.now += 200
            return ""
        return good(*args, **kwargs)
    app.adb = slow
    report = run_on(app, tmp_path, monkeypatch, "--minutes", "full")
    assert "STUCK" in (tmp_path / "progress.log").read_text(encoding="utf-8")
    assert {"Journal", "Pick a date", "Read or edit"} <= set(app.presses)
    assert "Ended because nothing reachable was left" in report


def test_a_button_that_vanished_is_not_counted_as_pressed_and_is_tried_again(tmp_path, monkeypatch):
    class Vanishing(FakeApp):
        """Today has a button that is only there on a fresh seed vault, until something is written."""
        def page(self):
            root = super().page()
            if self.at == "today" and not self.written:
                root.extend(screen(("Seed only", (40, 1500, 400, 1600))))
            return root
    app = Vanishing()
    run_on(app, tmp_path, monkeypatch, "--minutes", "full")
    cov = json.loads((tmp_path / "coverage.json").read_text())
    key = next(k for s in cov["states"].values() for k, v in s["elements"].items() if v == "Seed only")
    assert "Seed only" in app.presses
    app.presses.clear()
    for s in cov["states"].values():  # as it was left on 2026-12-21: vanished, and counted as done
        if key in s["tried"]:
            s["tried"][key] = "gone"
    cov["shared"] = {k: v for k, v in cov["shared"].items() if "Seed only" not in k}
    (tmp_path / "coverage.json").write_text(json.dumps(cov))
    app.at, app.written = "today", False
    report = run_on(app, tmp_path, monkeypatch, "--minutes", "full", "--unpressed")
    assert app.presses.count("Seed only") == 1 and len(app.presses) < 15, app.presses
    assert "# Explorer: 100% of the different buttons pressed" in report


def test_a_local_test_vault_is_pushed_and_the_run_is_marked_private(tmp_path, monkeypatch):
    seed, out = tmp_path / "sample", tmp_path / "run"
    (seed / "_system").mkdir(parents=True)
    out.mkdir()
    monkeypatch.setenv("ANTHORUM_SEED_VAULT", str(seed))
    app, pushed = FakeApp(), []
    monkeypatch.setattr(app, "adb", lambda *a, **k: (pushed.append(a[1]) if a[0] == "push" else None)
                        or FakeApp.adb(app, *a, **k))
    with pytest.raises(SystemExit, match="is not a vault"):  # never empty the phone's vault for a wrong folder
        run_on(app, out, monkeypatch, "--minutes", "full")
    assert not pushed
    (seed / "_system/tylog.typ").write_text("")
    run_on(app, out, monkeypatch, "--minutes", "full")
    assert f"{seed.resolve()}/." in pushed
    assert (out / "PRIVATE").is_file()


def test_links_and_play_buttons_are_never_pressed_but_links_between_notes_are(explorer, tmp_path):
    long = 'Blender Tutorial: Connect The Dots with Geometry Nodes, The "Plexus" Effect'
    (tmp_path / "day.typ").write_text(
        f'- #link("https://www.youtube.com/watch?v=x")[{long}]\n#link("mailto:a@b.pt")[Lab \\[mail\\]]\n'
        '#link("https://x.pt")[Tasks] #tylog.ref-note("n1")[Roadmap]\n', encoding="utf-8")
    explorer.pages.LINK_NAMES |= explorer.pages.link_names(tmp_path)

    def label(name):
        root = screen((f"{name}, in the note\n{name}", (0, 0, 500, 100)))
        return explorer.pages.elements(root)[0]["label"]
    for name in (label(long), label(long) + " (long-press)", label("Lab [mail]"), label("Tasks"), label("https://x.pt/a"),
                 label("ana@uni.pt"), "Open link", "Play", "www.x.pt", "Sign in with browser"):
        assert explorer.pages.skipped(name), name
    for name in (label("Roadmap"), "Tasks", "Display", "Playlist", "Audio 20261028-092922 00:48", "Replay", "Link note"):
        assert not explorer.pages.skipped(name), name


def test_an_app_that_a_press_opened_is_silenced_and_closed(explorer, monkeypatch):
    sent, front = [], ["com.google.android.youtube"]
    crawl = explorer.run.crawl
    monkeypatch.setattr(crawl, "adb", lambda *a: sent.append(" ".join(a)) or "")
    monkeypatch.setattr(crawl, "front", lambda: PKG)  # the floating window is only in the dump
    monkeypatch.setattr(crawl, "dump", lambda: screen(("Video", (0, 0, 500, 100)), pkg=front[0]))
    monkeypatch.setattr(explorer.run, "settle", 0)
    explorer.device.close_other(front[0])
    assert "shell input keyevent 127" in sent and f"shell am force-stop {front[0]}" in sent
    sent.clear()
    for pkg in ("android", "com.google.android.documentsui", "com.nothing.launcher", PKG, ""):
        explorer.device.close_other(pkg)
    assert not sent
    front[0] = PKG  # Back was enough: the other app is left alone
    explorer.device.close_other("com.brave.browser")
    assert not any("force-stop" in s for s in sent)


def test_a_notification_over_the_app_is_not_tapped(explorer, monkeypatch):
    said, sent = ["covered", "covered", ""], []
    monkeypatch.setattr(explorer.run.crawl, "adb", lambda *a: sent.append(a[-1]) or (said.pop(0) if said else "covered"))
    monkeypatch.setattr(explorer.device.time, "sleep", lambda s: None)
    explorer.device.touch("tap", 5, 6)
    assert len(sent) == 3 and "isVisible=true && echo covered || input tap 5 6" in sent[0]
    with pytest.raises(SystemExit, match="notification"):
        explorer.device.touch("tap", 5, 6)


def test_note_content_is_grouped_and_app_controls_are_not(explorer, tmp_path):
    (tmp_path / "lib").mkdir()
    (tmp_path / "lib/a.dart").write_text(
        """Text('Sync'); Text("Task options"); Text('Citation'); Text('cited source'); Text('Open $title'); Text('$a · $b');""",
        encoding="utf-8")
    x = explorer
    x.pages.app_text(tmp_path)
    for label in ("Sync", "Task options (long-press)", "Citation cited source", "Open Roadmap", ""):
        assert not x.pages.is_content(label), label
    for label in ("Roadmap", "Sync, in the note Sync", "Return the camera", "Tea · Lena"):
        assert x.pages.is_content(label), label
    monday = [("Sync", (650, 100, 750, 200)), *[(f"Note {c}", (0, 400 + 200 * i, 1080, 500 + 200 * i)) for i, c in enumerate("abcde")]]
    root = screen(*monday, *tabs("Today"))
    sig = learn(x, root)
    state = x.run.cov["states"][sig]
    state["name"] = f"s000_{sig}"
    for e in x.pages.elements(root):
        state["elements"][e["key"]], state["gids"][e["key"]] = e["label"], e["gid"]
    x.run.GROUP = True
    notes = [k for k, v in state["elements"].items() if v.startswith("Note")]
    x.run.content_turn = False
    assert not set(notes) & set(x.pages.todo(state)) and "Sync" in [state["elements"][k] for k in x.pages.todo(state)]
    x.run.content_turn = True
    assert set(notes) <= set(x.pages.todo(state))
    for k in notes[:3]:
        state["tried"][k] = "changed in place"
        x.pages.note_example(sig, k, "changed in place")
    assert not set(notes) & set(x.pages.todo(state))  # three examples with nothing new: the other two are grouped
