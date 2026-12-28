"""What the explorer sees: the buttons of a screen dump, which screen it is, which buttons are the same one,
and what is left to press."""
import collections
import functools
import hashlib
import json
import re
import sys
from pathlib import Path

import explorer_run as run

# never pressed: they end the test or touch things outside the made-up vault
SKIP = re.compile(r"uninstall|sign out|log ?out|disconnect|delete (this )?vault|remove vault|"
                  r"forget (this )?device|reset app|new vault(?!\nkept)|update now|install update|download (and|update|model)|clear all data|factory|publish posts at once|^(save and )?publish\b|"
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
LABEL = 60  # a label is cut to this many characters


def link_names(vault):
    """Labels of the web, mail and phone links with a name in the vault's notes, as the app says them:
    'Name, in the note Name'. Links between notes have the same form and are pressed."""
    names = set()
    for note in Path(vault).rglob("*.typ"):
        for name in re.findall(r'#link\("(?:https?|mailto|tel):[^"]*"\)\[((?:\\.|[^\]\\])+)\]',
                               note.read_text(encoding="utf-8", errors="replace")):
            name = re.sub(r"\\(.)", r"\1", name).strip().replace("\n", " ")
            names.add(f"{name}, in the note {name}"[:LABEL].strip())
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
        if not m or (not run.DESK and a.get("package", run.crawl.PKG) != run.crawl.PKG):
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
    rows = [e for e in found if not e["edit"] and e["box"][2] - e["box"][0] > 0.85 * run.crawl.W
            and e["box"][3] - e["box"][1] < 0.3 * run.crawl.H]
    for e in found:
        b = e["box"]
        e["row"] = e in rows
        e["inrow"] = not e["row"] and any(r["box"][0] <= b[0] and r["box"][1] <= b[1] and r["box"][2] >= b[2]
                                          and r["box"][3] >= b[3] for r in rows)
        # the same control on another screen: a tab, Search, the checkbox of a task row
        # a row with the app's own text is a button of its own: AI, Maintenance and About were taken for one row
        own = e["row"] and run.GROUP and not is_content(e["label"])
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
                and ", in the note" not in e["name"].lower()  # a link, a date, a page break in the text
                and (overlay or not e["row"]) and " tab # of #" not in e["name"].lower()}
    selected = sorted(e["name"] for e in els if e["sel"] and " tab # of #" in e["name"].lower())
    heading = []
    for n in root.iter("node"):
        a = n.attrib
        m = re.match(r"\[(-?\d+),(-?\d+)\]", a.get("bounds", ""))
        label = (a.get("content-desc") or a.get("text") or "").strip()
        if m and label and a.get("clickable") != "true" and int(m.group(2)) < 0.12 * run.crawl.H \
                and (run.DESK or a.get("package", run.crawl.PKG) == run.crawl.PKG):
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
    for sig, st in run.cov["states"].items():
        o = st.get("ident")
        if not o or any(o[k] != ident[k] for k in ("heading", "selected", "overlay")):
            continue
        a, b = set(o["controls"]), set(ident["controls"])
        j = len(a & b) / len(a | b) if a | b else 1.0
        if j >= score:
            best, score = sig, j
    return best


def front_of(root):
    """The app in front, from the dump: any window besides the system bars and the keyboard counts."""
    # Huawei's strips for the back and home gestures are empty windows of the package "android"
    pkgs = {n.get("package") for window in root if len(window) or window.get("package") != "android"
            for n in window.iter("node") if n.get("package")}
    other = {p for p in pkgs if p not in (run.crawl.PKG, "com.android.systemui") and "inputmethod" not in p}
    return sorted(other)[0] if other else run.crawl.PKG if run.crawl.PKG in pkgs else "com.android.systemui"


def searching(root):
    return any((n.get("content-desc") or n.get("text") or "").strip() == "Searching…" for n in root.iter("node"))


def how_of(k):
    return "long" if k.endswith("|long") else "edit" if k.endswith("|edit") else "tap"


def base(k):
    return k.removesuffix("|long").removesuffix("|edit")


FRAME = re.compile(r"(back|.* tab \d+ of \d+|scrim|dismiss|dismiss menu|close|cancel|only on this device.*|page actions)$", re.I)
kind_done = {}


def kind_key(state, k):
    kind = [h for h in state["ident"]["heading"] if not is_content(h)] or state["ident"]["selected"]
    name = re.sub(r" \((long-press|type, select, format)\)$", "", state["elements"][k])
    return json.dumps([kind, bool(state["ident"]["overlay"]), re.sub(r"\d+", "#", name).strip().lower(), how_of(k)], ensure_ascii=False)


def elsewhere_only(state, k):
    """An app control pressed on other kinds of pages, not on this one."""
    if not run.BY_KIND or how_of(k) != "edit" and is_content(state["elements"][k]) or FRAME.match(state["elements"][k]):
        return False
    if not kind_done:
        for s in run.cov["states"].values():
            kind_done.update({kind_key(s, t): 1 for t, res in s["tried"].items() if t in s["elements"] and res != "gone"})
    return kind_key(state, k) not in kind_done


def alike(state, k):
    """Pressed on two other screens (or two rows) with the same result: the same control."""
    if base(k) in state.get("similar", ()) and how_of(k) == "tap":
        return True
    if elsewhere_only(state, k):
        return False
    results = run.cov.setdefault("shared", {}).get(f"{state['gids'].get(base(k))}\t{how_of(k)}", [])
    name = state["elements"][k].lower()
    same = len(results) >= 2 and results[-1] == results[-2]
    return len(results) >= 2 and (name == "back" or (same and not state["gids"][base(k)].startswith("row|"))
                                  or (how_of(k) == "long" and same))


# --group-content: with real notes on the pages the run found buttons faster than it pressed them (36 pressed,
# 61 found in 16 minutes, 2026-12-22): note titles, links, task rows, transcript lines. An app control is a label
# the app's own source has; anything else is content, and of each kind on a kind of page a few are pressed.
EXAMPLES = 3
APP_TEXT, APP_TEMPLATES = {"", "cut", "scrim"}, []  # no label, and what Flutter itself says
COMMON = set()  # filled by start(): the controls that many pages share


def start():
    """What the pages of this run are compared with: the vault's links, the app's texts, the coverage so far."""
    global COMMON
    LINK_NAMES.update(link_names(run.SEED))
    # shortcut: the controls that tell kinds of pages apart are counted when the run starts, so a first run (no
    # coverage yet) knows a page only by heading and tabs; count again during the run when first runs use this.
    shared = collections.Counter(c.split("|", 1)[1] for s in run.cov["states"].values() for c in s["ident"]["controls"])
    COMMON = {c for c, n in shared.items() if n >= 20}
    if run.GROUP:
        app_text(run.ROOT)
        if len(APP_TEXT) < 100:
            sys.exit("--group-content: no app source next to this script")
        for sig, state in run.cov["states"].items():
            for k, result in state["tried"].items():
                if k in state["elements"]:
                    note_example(sig, k, result)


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
    ident = run.cov["states"][sig]["ident"]
    controls = {c.split("|", 1)[1] for c in ident["controls"]}
    return json.dumps([[h for h in ident["heading"] if not is_content(h)], ident["selected"], ident["overlay"],
                       sorted(controls & COMMON)], ensure_ascii=False)


def content_kind(sig, k):
    state = run.cov["states"][sig]
    gid = str(state["gids"].get(base(k)))
    what = "link" if ", protected" in state["elements"][k] else "|".join([k.split("|")[0], gid.split("|")[0] if gid.startswith(("row|", "inrow|")) else ""])
    return f"{page_kind(sig)}\t{what}\t{how_of(k)}"


examples = {}  # kind of content -> what its presses opened


def note_example(sig, k, result):
    if run.GROUP and how_of(k) != "edit" and result != "gone" and is_content(run.cov["states"][sig]["elements"][k]):
        to = next((page_kind(s) for s, st in run.cov["states"].items() if result == f"-> {st['name']}"), result)
        examples.setdefault(content_kind(sig, k), []).append(to)


def enough(kind):
    """EXAMPLES presses, and the last ones opened no new kind of page."""
    seen = examples.get(kind, [])
    return len(seen) >= EXAMPLES and set(seen[-EXAMPLES:]) <= set(seen[:-EXAMPLES] or seen[:1])


def todo(state, phase=None):
    keys = [k for k in state["elements"] if k not in state["tried"] and not skipped(state["elements"][k])]
    keys.sort(key=lambda k: "Tab #" not in k)  # the bottom bar first: it is the short way to everything else
    if run.UNPRESSED:
        keys = [k for k in keys if not run.cov.setdefault("shared", {}).get(f"{state['gids'].get(base(k))}\t{how_of(k)}") or elsewhere_only(state, k)]
    if run.GROUP:
        sig = state["name"].split("_", 1)[1]
        keys = [k for k in keys if how_of(k) == "edit" or not is_content(state["elements"][k])
                or run.content_turn and not enough(content_kind(sig, k))]
    known = {k for k in keys if state["elements"][k] in run.cov.setdefault("leaves_app", []) or alike(state, k)}
    if phase == "again":
        return [k for k in keys if k in known]
    if phase == "new":  # app controls first; a row of notes opens another page: last
        keys = sorted((k for k in keys if how_of(k) != "edit"), key=lambda k: (is_content(state["elements"][k]), how_of(k) == "tap") if is_content(state["elements"][k]) else (False, how_of(k) == "long"))
        phase = None
    return [k for k in keys if (phase is None or how_of(k) == phase) and (k not in known or run.REPEATS and phase is None)]


def new_buttons(state, phase):
    """How many different buttons wait on this page that were pressed on no page yet."""
    keys = {(state["gids"].get(base(k)), how_of(k)): k for k in todo(state, phase)}
    return sum(not run.cov.get("shared", {}).get(f"{g}\t{how}") or elsewhere_only(state, k) for (g, how), k in keys.items())


def misses(state, phase):
    """Visits in a row that got nothing done, per phase: after three the screen is left alone."""
    return state.get("missed", {}).get(phase, 0)


def relevance(state):
    """How many untried elements of a state name something of the chosen features."""
    return sum(1 for k in todo(state) if set(re.findall(r"[a-z]{4,}", state["elements"][k].lower())) & run.keywords)
