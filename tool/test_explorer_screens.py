"""The explorer's idea of "the same screen" and "the same button": without it the night of 2026-12-21
counted one day page and one search page as 40 screens and pressed 10% of the app."""
import os
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parent / "persona_audit/explorer.py"
PKG = "org.anthorum.app.profiletest"


@pytest.fixture
def explorer(tmp_path, monkeypatch):
    """explorer.py's functions without its run (the script starts pressing when it is imported)."""
    for name, value in {"ANDROID_SERIAL": "x", "RUN_DIR": str(tmp_path), "SCREEN_W": "1080", "SCREEN_H": "2340"}.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setattr(sys, "argv", ["explorer.py", "x", str(tmp_path)])
    monkeypatch.setattr(sys, "path", list(sys.path))
    monkeypatch.delitem(sys.modules, "crawl", raising=False)
    source = SCRIPT.read_text(encoding="utf-8")
    scope = {"__file__": str(SCRIPT), "__name__": "explorer"}
    exec(compile(source[:source.index('if not DESK:\n    crawl.adb("logcat", "-c")')], str(SCRIPT), "exec"), scope)
    yield scope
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
    els = x["elements"](root)
    ident = x["identity"](root, els)
    sig = x["match"](ident)
    if sig is None:
        sig = f"s{len(x['cov']['states'])}"
        x["cov"]["states"][sig] = {"ident": ident, "name": sig, "tried": {}, "elements": {}, "gids": {}}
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
    assert explorer["front_of"](root) == PKG
    assert "Wifi" not in [e["label"] for e in explorer["elements"](root)]
    root.extend(screen(("Allow", (0, 0, 50, 50)), pkg="com.android.permissioncontroller"))
    assert explorer["front_of"](root) == "com.android.permissioncontroller"


def test_the_way_to_a_screen_uses_known_presses(explorer):
    explorer["add_edge"]("a", "Button|More|1", "tap", "b")
    explorer["add_edge"]("b", "Button|Settings|2", "tap", "c")
    explorer["add_edge"]("c", explorer["BACK"], "tap", "b")
    assert explorer["route"]("a", "c") == [("Button|More|1", "tap"), ("Button|Settings|2", "tap")]
    assert explorer["route"]("c", "b") == [("BACK", "tap")]
    assert explorer["route"]("c", "a") is None


def test_the_same_button_with_the_same_result_twice_is_not_pressed_again(explorer):
    state = {"elements": {"k": "Search", "row": "Settings"}, "gids": {"k": "Button|Search", "row": "row|x"}, "tried": {}}
    shared = explorer["cov"].setdefault("shared", {})
    shared["Button|Search\ttap"] = ["-> s1"]
    assert explorer["todo"](state) == ["k", "row"]
    shared["Button|Search\ttap"] = ["-> s1", "-> s1"]
    shared["row|x\ttap"] = ["-> s1", "-> s1"]  # rows of a settings list open different pages
    assert explorer["todo"](state) == ["row"]
    shared["Button|Search\ttap"] = ["-> s1", "-> s2"]
    assert explorer["todo"](state) == ["k", "row"]


def test_android_17_front_app_line(explorer, monkeypatch):
    crawl = explorer["crawl"]
    for line in ("    mResumedActivity: ActivityRecord{1 u0 org.x/.Main t1}", "  ResumedActivity: ActivityRecord{1 u0 org.x/.Main t1}"):
        monkeypatch.setattr(crawl, "adb", lambda *a, **k: line)
        assert crawl.front() == "org.x"
