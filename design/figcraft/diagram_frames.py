"""UML diagram frames (UD.3) from board geometry.

    uv run --no-project python design/figcraft/diagram_frames.py diagram_class /tmp/class_study.json 48 "Class diagram board" "The study"

The JSON holds what the board draws: `cards` (t, type, x, y, w, h, rows, sections, color), `frames` (t, x, y, w, h) and
`edges` (l label, r route points, m label middle, s style). Writes specs/<frame>_{light,dark}.json at phone size,
scaled to the width like the app does when a board opens. A slanted line is drawn as an elbow.
"""

import json
import sys
from pathlib import Path

SPECS = Path(__file__).parent / "specs"
NOTE = {"light": "#FFF8DC", "dark": "#3F3A24"}


def text(v, x, y, color="onSurface", style="labelSmall"):
    return {"x": x, "y": y, "node": {"t": "text", "v": v, "style": style, "color": color, "w": "hug"}}


def build(board, mode, slot, name, title):
    shown = [c for c in board["cards"] if c["type"] != "point"]
    boxes = shown + board["frames"]
    left, top = min(b["x"] for b in boxes), min(b["y"] for b in boxes)
    scale = min(1, 340 / (max(b["x"] + b["w"] for b in boxes) - left))
    px = lambda x: round(10 + (x - left) * scale)
    py = lambda y: round(60 + (y - top) * scale)
    size = lambda v: max(2, round(v * scale))
    over = []

    def box(x, y, w, h, bg="outline"):
        over.append({"x": x, "y": y, "node": {"t": "box", "w": max(w, 2), "h": max(h, 2), "bg": bg}})

    for f in board["frames"]:
        over.append({"x": px(f["x"]), "y": py(f["y"]), "node": {
            "t": "col", "name": f"Section {f['t']}", "w": size(f["w"]), "h": size(f["h"]),
            "bg": "surfaceContainer", "border": "outlineVariant", "radius": "small", "c": []}})
        over.append(text(f["t"], px(f["x"]) + 4, py(f["y"]) + 2, "onSurfaceVariant"))
    for e in board["edges"]:
        points = [(px(x), py(y)) for x, y in e["r"]]
        for (x1, y1), (x2, y2) in zip(points, points[1:]):
            if abs(x1 - x2) > 2:
                box(min(x1, x2), y1, abs(x1 - x2), 2)
            if abs(y1 - y2) > 2:
                box(x2, min(y1, y2), 2, abs(y1 - y2))
    for e in board["edges"]:
        if e["l"]:
            mx, my = px(e["m"][0]), py(e["m"][1])
            over.append({"x": mx - 3 * len(e["l"]), "y": my - 8, "node": {
                "t": "col", "name": f"Label {e['l']}", "bg": "surfaceContainerLowest", "w": "hug",
                "c": [text(e["l"], 0, 0)["node"]]}})
    for c in shown:
        x, y, w, h = px(c["x"]), py(c["y"]), size(c["w"]), size(c["h"])
        note = c["type"] != "record"
        over.append({"x": x, "y": y, "node": {
            "t": "raw", "type": "rectangle", "name": f"Tint {c['t']}", "width": w, "height": h, "props": {
                "fill": NOTE[mode] if note else "surfaceContainerLow",
                "stroke": "outline", "strokeWeight": 1, "cornerRadius": 8}}})
        lines = [{"t": "text", "v": c["t"], "style": "labelSmall", "color": "onSurface"}]
        for i, row in enumerate(c["rows"] or []):
            if i in (c["sections"] or []):
                lines.append({"t": "divider"})
            lines.append({"t": "text", "v": row, "style": "labelSmall", "color": "onSurfaceVariant"})
        over.append({"x": x, "y": y, "node": {
            "t": "col", "name": f"Card {c['t']}", "w": w, "h": h, "pad": [0, "s8"], "c": lines}})
    return {
        "name": f"{name} · {mode.title()}", "page": "Main pages", "mode": mode, "slot": slot,
        "source": "lib/widgets/whiteboard.dart",
        "top": [{"t": "appbar", "leading": "arrow_back", "v": title,
                 "actions": ["add", "crop_square", "link", "print", "more_vert"]}],
        "body": [{"t": "col", "bg": "surfaceContainerLowest", "h": 720, "c": []}],
        "overlay": over,
    }


if __name__ == "__main__":
    frame, source, slot, name, title = sys.argv[1:]
    board = json.loads(Path(source).read_text())
    for mode in ("light", "dark"):
        spec = build(board, mode, int(slot), name, title)
        (SPECS / f"{frame}_{mode}.json").write_text(json.dumps(spec, ensure_ascii=False, indent=1) + "\n")
