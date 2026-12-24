#!/usr/bin/env python3
"""Photographs and measures every menu, sheet, dialog and page that the tests open, at a phone and
a Mac window size, without a device. The picky designer (packages/button_walk/roles/design_picky.yaml)
reviews the pictures; the numbers find the silly ones without a model.

  python3 tool/persona_audit/design_shots.py <out-dir> [--skip shoot] [--sheets]

shoot:   runs the widget tests with DESIGN_SHOTS (test/support/design_shots.dart): about 5 minutes on
         4 cores. Test results are ignored here: pictures use the real font, so some tests differ.
measure: compares measures.jsonl with Material 3 (sizes from m3.material.io, read 2026-12-23) and
         writes <out-dir>/flags.md, worst first.
--sheets: contact sheets of the pictures for a reviewer that sees images (needs Pillow).
"""
import json, os, re, subprocess, sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SHEET_MAX, DIALOG_MAX, MENU_MAX = 640, 560, 280  # dp, Material 3
LOW_FILL = 0.10  # content covers under a tenth of its tile
BIG_TILE = 140  # dp, a tile wider and higher than this is more than a list row or a grid icon


def flags(m):
    """What is wrong with one measured picture, as (weight, words)."""
    out, desktop = [], m["device"] == "mac"
    limit = {"sheet": SHEET_MAX, "dialog": DIALOG_MAX, "menu": MENU_MAX}.get(m["kind"])
    if desktop and limit and m["width"] > limit + 1:
        out.append((m["width"] / limit, f"{m['width']} dp wide, Material 3 allows {limit}"))
    if desktop and m["kind"] == "sheet" and 0 < m["targets"] <= 12 and m["hiddenBelow"] == 0:
        out.append((1, f"{m['targets']} choices in a bottom sheet, Material 3 prefers a menu on a large window"))
    if m["kind"] != "page" and m["covers"] >= 0.5 and desktop:
        out.append((3 * m["covers"], f"covers {round(100 * m['covers'])}% of the window"))
    if "biggest" in m:
        w, h = map(int, m["biggest"].split("x"))
        if min(w, h) >= BIG_TILE and m.get("medianFill", 1) < LOW_FILL:
            out.append((4, f"tiles of {w}x{h} dp, content fills {100 * m['medianFill']:.0f}%"))
    if m["kind"] in ("menu", "sheet") and m["targets"] > 3 and m["hiddenBelow"] > 40:
        out.append((1 + min(m["hiddenBelow"] / 500, 4), f"{m['hiddenBelow']} dp of it hidden below the edge"))
    if "overflow" in m:
        out.append((2, "layout overflows"))
    return out


def report(out):
    rows = [json.loads(line) for line in (out / "measures.jsonl").read_text(encoding="utf-8").splitlines()]
    found = sorted(((sum(w for w, _ in f), m, f) for m in rows if (f := flags(m))), key=lambda r: -r[0])
    count = defaultdict(int)
    for m in rows:
        count[m["kind"], m["device"]] += 1
    lines = ["# Measured design flags", "", "Pictures: " + ", ".join(f"{n} {k} {d}" for (k, d), n in sorted(count.items())), ""]
    lines += [f"- **{m['title'][:70]}** ({m['kind']}, {m['device']}, `{m['shot']}`): " + "; ".join(t for _, t in f)
              for _, m, f in found]
    (out / "flags.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{len(rows)} pictures, {len(found)} with a flag: {out / 'flags.md'}")


def sheets(out, per_row=(7, 3), rows=2):
    from PIL import Image, ImageDraw
    for device, columns, height in (("phone", per_row[0], 760), ("mac", per_row[1], 560)):
        files = sorted(out.glob(f"*.{device}.png"), key=lambda f: f.name)
        step = columns * rows
        for n in range(0, len(files), step):
            pics = []
            for f in files[n:n + step]:
                im = Image.open(f).convert("RGB")
                pics.append((f.name, im.resize((round(im.width * height / im.height), height), Image.LANCZOS)))
            width = pics[0][1].width + 12
            page = Image.new("RGB", (width * columns, (height + 24) * rows), "#cc3333")
            draw = ImageDraw.Draw(page)
            for i, (name, im) in enumerate(pics):
                x, y = i % columns * width, i // columns * (height + 24)
                draw.text((x + 3, y + 5), f"{n + i + 1}. {name[:-len(device) - 5]}"[:width // 6], fill="white")
                page.paste(im, (x, y + 22))
            page.save(out / f"_{device}-{n // step + 1:02}.jpg", quality=82)


if __name__ == "__main__":
    folder = Path(next(a for a in sys.argv[1:] if not a.startswith("--") and a != "shoot")).resolve()
    if "--skip" not in sys.argv:
        tests = [str(p.relative_to(ROOT)) for p in sorted((ROOT / "test").rglob("*_test.dart"))
                 if "testWidgets(" in p.read_text(encoding="utf-8") and "golden" not in p.parts]
        folder.mkdir(parents=True, exist_ok=True)
        with open(folder / "test.log", "w") as log:
            subprocess.run(["flutter", "test", "--timeout", "90s", *tests], cwd=ROOT, stdout=log, stderr=log,
                           env=dict(os.environ, DESIGN_SHOTS=str(folder)))
    report(folder)
    if "--sheets" in sys.argv:
        sheets(folder)
