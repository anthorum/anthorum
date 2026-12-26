"""Family tree view frames (FV.3) from the renders of test/family/family_tree_views_test.dart.

    RENDER_DIR=/tmp/render flutter test test/family/family_tree_views_test.dart
    uv run --no-project python design/figcraft/family_frames.py /tmp/render

Writes design/figcraft/specs/w64_family_*_{light,dark}.json and adds the toolbar row to
w64_family_tree_board(_zoom). Cards and connectors are placed where the test drew them (canvas
coordinates); the filter and path frames leave names out, their cards are too small behind the sheet. Made-up family only.
"""

import json
import sys
from pathlib import Path

SPECS = Path(__file__).parent / "specs"
SOURCE = "lib/widgets/whiteboard.dart + packages/anthorum_family_tree/lib/src/family_tree_view.dart + packages/anthorum_core/lib/src/diagram/family_view.dart"
CANVAS_H = 664  # 800 - status bar 24 - app bar 64 - toolbar 48
CARD_W, CARD_H = 180, 80

APPBAR = {
    "t": "appbar",
    "leading": "arrow_back",
    "v": "Reed Ann family tree",
    "actions": ["add", "more_vert"],
}


def iconbtn(icon, selected=False):
    node = {"t": "iconbtn", "v": icon}
    if selected:
        node["color"] = "primary"
    return node


def chip(label, icon, close=True):
    c = [{"t": "icon", "v": icon, "size": "dense", "color": "onSurfaceVariant"},
         {"t": "text", "v": label, "style": "labelLarge", "color": "onSurfaceVariant", "w": "hug", "name": "Label"}]
    if close:
        c.append({"t": "icon", "v": "close", "size": "dense", "color": "onSurfaceVariant"})
    return {"t": "row", "name": "Chip", "h": 32, "radius": "small", "pad": [0, "s8"], "gap": "s4",
            "cross": "center", "border": "outlineVariant", "c": c}


def stepper(icon, value):
    return {"t": "row", "name": "Stepper", "h": "tap", "pad": [0, "s4"], "cross": "center", "gap": 0,
            "c": [{"t": "icon", "v": icon, "size": "small", "color": "onSurfaceVariant"},
                  {"t": "text", "v": str(value), "style": "bodyMedium", "color": "onSurface", "w": "hug"}]}


def toolbar(right=False, lines=False, focus=None, up=3, down=2, home=True, back=False, path=None, filters=0):
    """The family tree's one control row (FamilyToolbar)."""
    c = [iconbtn("view_timeline" if lines else "east" if right else "south")]
    if focus:
        c += [chip(focus, "center_focus_strong"), stepper("north", up), stepper("south", down)]
    if home:
        c.append(iconbtn("home"))
    if back:
        c.append(iconbtn("undo"))
    if path:
        c.append(chip(path, "route"))
    c += [{"t": "spacer"}, iconbtn("table_chart")]
    if filters:
        c.append({"t": "row", "name": "Filters", "w": "tap", "h": "tap", "main": "center", "cross": "center",
                  "c": [iconbtn("filter_list", True), {"t": "box", "name": "Badge", "w": 16, "h": 16, "circle": True,
                                                       "bg": "error", "abs": [26, 6]}]})
    else:
        c.append(iconbtn("filter_list"))
    return {"t": "row", "name": "Family toolbar", "h": "tap", "w": "fill", "cross": "center", "gap": 0,
            "pad": [0, "s8"], "c": c}


def canvas(render, names=True):
    """Connectors, cards and year labels where the test drew them."""
    board, z = render["board"], render["zoom"]
    left, top, width, _ = render["canvas"]
    tx, ty = render["tx"] - left, render["ty"] - top
    cards = {c["id"]: c for c in board["cards"]}

    def at(x, y):
        return tx + x * z, ty + y * z

    nodes, texts = [], []
    for e in board["edges"]:
        a, b = cards.get(e["from"]), cards.get(e["to"])
        if a is None or b is None:
            continue
        ax, ay = at(a["x"] + a.get("w", 0) / 2, a["y"] + a.get("h", 0) / 2)
        bx, by = at(b["x"] + b.get("w", 0) / 2, b["y"] + b.get("h", 0) / 2)
        x0, x1, y0, y1 = min(ax, bx), max(ax, bx), min(ay, by), max(ay, by)
        if x1 - x0 < 1 and y1 - y0 < 1:
            continue
        nodes.append({"t": "box", "name": "Connector", "w": max(1, round(x1 - x0)), "h": max(1, round(y1 - y0)),
                      "bg": "outline", "abs": [round(x0), round(y0)]})
    roomy = CARD_W * z >= 110
    pad, font = 10 * z, max(8, round(14 * z, 1))  # the app scales titleSmall; 8 px keeps names readable
    for c in board["cards"]:
        x, y = at(c["x"], c["y"])
        w, h = c.get("w", 240) * z, c.get("h", 120) * z
        if x + w < 0 or x > width or y + h < 0 or y > CANVAS_H:
            continue
        if c.get("role") == "year":  # BoardCard.toJson writes extra keys on the card itself
            if 0 <= x < width - 32 and int(c["text"]) % 20 == 0:  # the step of the ruler at this zoom
                nodes.insert(0, {"t": "box", "name": "Year line", "w": 1, "h": CANVAS_H - 24, "bg": "outlineVariant",
                                 "abs": [round(x), 24]})
                texts.append((-1, x, {"t": "text", "v": c["text"], "style": "labelSmall", "color": "onSurfaceVariant",
                                      "abs": [round(x) + 4, 4]}))
            continue
        if c["type"] != "person":
            continue
        box = {"t": "box", "name": f"Card {render['titles'].get(c['id'], c['id'])}", "w": round(w), "h": round(h),
               "bg": "surfaceContainerLow", "border": "primary" if c.get("focus") else "outlineVariant",
               "radius": "medium" if roomy else "small", "abs": [round(x), round(y)]}
        if c.get("focus"):
            box["borderW"] = 2
        if c.get("faded"):
            box["opacity"] = 0.3
        nodes.append(box)
        if names:
            name = {"t": "text", "v": render["titles"][c["id"]], "style": "titleSmall", "color": "onSurface",
                    "fontSize": font, "w": round(w - 2 * pad), "maxLines": 1, "abs": [round(x + pad), round(y + pad)]}
            if c.get("faded"):
                name["opacity"] = 0.3
            texts.append((y + pad, x + pad, name))
            for i, line in enumerate(c.get("lines", [])):
                ly = y + pad + (20 + 16 * i) * z
                text = {"t": "text", "v": line, "style": "bodySmall", "color": "onSurfaceVariant",
                        "fontSize": max(8, round(12 * z, 1)), "w": round(w - 2 * pad), "maxLines": 1,
                        "abs": [round(x + pad), round(ly)]}
                if c.get("faded"):
                    text["opacity"] = 0.3
                texts.append((ly, x + pad, text))
    texts.sort(key=lambda t: (round(t[0]), t[1]))
    return {"t": "col", "name": "Canvas", "bg": "surface", "h": CANVAS_H, "clip": True,
            "c": nodes + [t[2] for t in texts]}


def life_lines(parts):
    """The bars of FamilyLifeLinesView where the test drew them, its names, ruler and today line."""
    top, tokens = 112, ["primaryContainer", "secondaryContainer", "tertiaryContainer", "surfaceContainerHighest"]
    first = parts[0]["rect"]
    year = (parts[1]["rect"][0] - first[0]) / (1956 - 1931)  # May and Rose of the test's family
    at = lambda y: first[0] + (y - 1931) * year  # noqa: E731
    # The surnames take the colours in the order they appear, as in the app.
    colours = list(dict.fromkeys(p["color"] for p in parts))
    today = max(p["rect"][0] + p["rect"][2] for p in parts)
    nodes = [{"t": "text", "v": "Fit", "style": "labelLarge", "color": "primary", "w": 40, "maxLines": 1,
              "abs": [304, 14]}]
    for y in (1950, 2000):
        nodes.append({"t": "text", "v": str(y), "style": "labelSmall", "color": "onSurfaceVariant",
                      "abs": [round(at(y)) + 4, 56]})
        nodes.append({"t": "box", "name": "Year line", "w": 1, "h": CANVAS_H - 72, "bg": "outlineVariant",
                      "abs": [round(at(y)), 72]})
    named = set()
    for p in parts:
        x, y, w, h = p["rect"]
        y -= top
        if y > CANVAS_H - 32:
            continue
        if p["name"] not in named:
            named.add(p["name"])
            nodes.append({"t": "text", "v": p["name"], "style": "bodyMedium", "color": "onSurface",
                          "w": 106, "maxLines": 1, "abs": [16, round(y) + 6]})
        nodes.append({"t": "box", "name": f"Life {p['name']}", "w": round(w), "h": round(h), "radius": "small",
                      "bg": tokens[colours.index(p["color"]) % 4], "abs": [round(x), round(y)]})
        if "text" in p:
            i = colours.index(p["color"]) % 4
            nodes.append({"t": "text", "v": p["text"], "style": "labelMedium",
                          "color": "onSurface" if i == 3 else "on" + tokens[i][0].upper() + tokens[i][1:],
                          "w": round(w) - 16, "maxLines": 1, "abs": [round(x) + 8, round(y) + 8]})
    nodes.append({"t": "box", "name": "Today", "w": 2, "h": CANVAS_H - 72, "bg": "primary", "abs": [round(today), 72]})
    return {"t": "col", "name": "Life lines", "bg": "surface", "h": CANVAS_H, "clip": True, "c": nodes}


def scrim():
    return {"x": 0, "y": 0, "node": {"t": "box", "bg": "scrim", "w": 360, "h": 800, "opacity": 0.32, "name": "Scrim"}}


def sheet(node):
    return {"x": 0, "y": 0, "node": {"t": "col", "name": "Modal layer", "w": 360, "h": 800, "bg": "none",
                                     "main": "max", "pad": 0, "c": [node]}}


def filters_sheet():
    def chips(items):
        return {"t": "row", "wrap": True, "gap": "s8", "crossGap": "s8", "w": "fill",
                "c": [{"t": "chip", "v": v, **({} if n is None else {"count": n}), **({"sel": True} if sel else {})} for v, n, sel in items]}

    def section(v):
        return {"t": "col", "pad": ["s8", 0, 0, 0], "c": [{"t": "text", "v": v, "style": "titleSmall", "color": "onSurface"}]}

    return {"t": "sheet", "title": "Filters", "sub": "Others fade but keep their place.", "trailing": {"t": "button", "kind": "text", "v": "Reset"}, "gap": "s8",
            "c": [section("Side"), chips([("Hart Rose", 9, False), ("Hart Bob", 4, False)]),
                  section("Surname"), chips([("Hart", 7, True), ("Reed", 4, False), ("Park", 3, False), ("Moss", 2, False)]),
                  section("Unsure"), chips([("Show unsure people", 1, True)]),
                  section("Born"), {"t": "text", "v": "1931 – 2019", "style": "bodyMedium"},
                  {"t": "row", "name": "Range slider", "h": "tap", "w": "fill", "cross": "center", "pad": [0, "s12"],
                   "c": [{"t": "box", "w": 20, "h": 20, "circle": True, "bg": "primary"},
                         {"t": "box", "w": "fill", "h": 4, "bg": "primary", "radius": "full"},
                         {"t": "box", "w": 20, "h": 20, "circle": True, "bg": "primary"}]},
                  {"t": "text", "v": "People without a birth year stay visible.", "style": "bodySmall",
                   "color": "onSurfaceVariant"},
                  section("On the cards"), chips([("Dates", None, True), ("Birth name", None, True),
                                                  ("Symbols", None, True)])]}


def path_sheet():
    rows = [("person_outline", "Reed Ann", None), ("subdirectory_arrow_right", "Reed Tom", "Partner of Reed Ann"),
            ("subdirectory_arrow_right", "Reed Jane", "Parent of Reed Tom"),
            ("subdirectory_arrow_right", "Park Kate", "Child of Reed Jane")]
    return {"t": "sheet", "title": "How are we related?", "sub": "Reed Ann to Park Kate: 3 steps", "gap": 0,
            "c": [{"t": "tile", "lead": lead, "title": title, **({"sub": sub} if sub else {}), "name": f"Step/{title}"}
                  for lead, title, sub in rows]}


def menu(x, y):
    return {"x": x, "y": y, "node": {"t": "col", "name": "Menu", "w": 260, "gap": 0, "pad": ["s8", 0],
                                     "bg": "surfaceContainer", "border": "outlineVariant", "radius": "medium",
                                     "c": [{"t": "tile", "title": "Focus here", "pad": ["s8", "s16"], "bg": "none"},
                                           {"t": "tile", "title": "How are we related to Reed Ann?",
                                            "pad": ["s8", "s16"], "bg": "none"},
                                           {"t": "tile", "title": "Add picture", "pad": ["s8", "s16"], "bg": "none"}]}}


FRAMES = {
    # frame: (render, page, slot, title, toolbar, names, overlay)
    "w64_family_tree_right": ("family_tree_right", "Main pages", 76, "Family tree oldest on the left",
                              dict(right=True), True, None),
    "w64_family_tree_years": ("family_tree_years", "Main pages", 78, "Family tree by birth year",
                              dict(right=True), True, None),
    "w64_family_tree_focus": ("family_tree_focus", "Main pages", 80, "Family tree focus",
                              dict(focus="Reed Ann", up=3, down=2, home=False), True, None),
    "w64_family_filters": ("family_filters", "Sheets & Dialogs", 68, "Family tree filters",
                           dict(filters=1), False, lambda: [scrim(), sheet(filters_sheet())]),
    "w64_family_card_menu": ("family_card_menu", "Sheets & Dialogs", 70, "Family tree card menu",
                             dict(), True, lambda: [menu(64, 240)]),
    "w64_family_path": ("family_path", "Sheets & Dialogs", 72, "Family tree relationship path",
                        dict(path="3 steps"), False, lambda: [scrim(), sheet(path_sheet())]),
}


def main(render_dir):
    render_dir = Path(render_dir)
    for frame, (render, page, slot, title, bar, names, overlay) in FRAMES.items():
        for i, mode in enumerate(["light", "dark"]):
            data = json.loads((render_dir / f"{render}_{mode}.json").read_text())
            spec = {"name": f"{title} · {mode.capitalize()}", "page": page, "mode": mode, "source": SOURCE,
                    "slot": slot + i, "top": [APPBAR, toolbar(**bar)], "body": [canvas(data, names)]}
            if overlay:
                spec["overlay"] = overlay()
            (SPECS / f"{frame}_{mode}.json").write_text(json.dumps(spec, indent=1, ensure_ascii=False) + "\n")
            print("wrote", frame, mode)
    for i, mode in enumerate(["light", "dark"]):
        parts = json.loads((render_dir / f"family_life_lines_{mode}.json").read_text())
        spec = {"name": f"Family tree life lines · {mode.capitalize()}", "page": "Main pages", "mode": mode,
                "source": "packages/anthorum_family_tree/lib/src/family_life_lines.dart + packages/anthorum_family_tree/lib/src/family_tree_view.dart", "slot": 146 + i,
                "top": [APPBAR, toolbar(lines=True)], "body": [life_lines(parts)]}
        (SPECS / f"w64_family_life_lines_{mode}.json").write_text(json.dumps(spec, indent=1, ensure_ascii=False) + "\n")
        print("wrote w64_family_life_lines", mode)
    # The plain board gains the same toolbar row.
    for frame, slot in [("w64_family_tree_board", 82), ("w64_family_tree_board_zoom", 84)]:
        for i, mode in enumerate(["light", "dark"]):
            path = SPECS / f"{frame}_{mode}.json"
            spec = json.loads(path.read_text())
            spec["top"] = [t for t in spec["top"] if t.get("name") != "Family toolbar"] + [toolbar()]
            spec["slot"] = slot + i
            spec["source"] = "lib/widgets/whiteboard.dart + packages/anthorum_family_tree/lib/src/family_tree_view.dart + packages/anthorum_core/lib/src/diagram/family_layout.dart"
            path.write_text(json.dumps(spec, indent=1, ensure_ascii=False) + "\n")
            print("toolbar", frame, mode)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/tmp/render")
