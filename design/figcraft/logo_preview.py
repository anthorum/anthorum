"""Draw the `logo` nodes of FigCraft specs as SVG, offline, with the same geometry as build.py's m_logo.

  uv run --no-project python design/figcraft/logo_preview.py [--cols N] specs/alternatives/logo_options_light.json [...] > out.svg

Per spec (its mode picks the palette): each big logo (size >= 96) with its small sizes beside it and its
`label` (preview only) below, in rows of N (default: all in one row).
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import build  # noqa: E402  (palette, logo_path, LOGO_GRID)


def hexof(token, mode):
    return "none" if token in (None, "none") else build.PALETTE[token][0 if mode == "light" else 1]


def logo_nodes(node):
    if isinstance(node, list):
        for x in node:
            yield from logo_nodes(x)
    elif isinstance(node, dict):
        if node.get("t") == "logo":
            yield node
        for v in node.values():
            yield from logo_nodes(v)


LOGO_ID = [0]


def logo_svg(n, mode, x, y):
    size = n.get("size", 160)
    k = size / build.LOGO_GRID
    LOGO_ID[0] += 1
    clip, rx = f"logo{LOGO_ID[0]}", size * n.get("corner", .225)
    out = [f'<g transform="translate({x} {y})">',
           f'<clipPath id="{clip}"><rect width="{size}" height="{size}" rx="{rx:g}"/></clipPath>',
           f'<rect width="{size}" height="{size}" rx="{rx:g}" fill="{hexof(n.get("bg", "primary"), mode)}"/>',
           f'<g clip-path="url(#{clip})">']
    for s in n.get("shapes", []):
        a = f'fill="{hexof(s.get("fill"), mode)}"'
        if s.get("stroke"):
            a += (f' stroke="{hexof(s["stroke"], mode)}" stroke-width="{s.get("sw", 6) * k:g}"'
                  ' stroke-linecap="round" stroke-linejoin="round"')
        if "opacity" in s:
            a += f' opacity="{s["opacity"]}"'
        if s["k"] == "circle":
            out.append(f'<circle cx="{s["c"][0] * k:g}" cy="{s["c"][1] * k:g}" r="{s["r"] * k:g}" {a}/>')
        elif s["k"] == "rect":
            out.append(f'<rect x="{s["x"] * k:g}" y="{s["y"] * k:g}" width="{s["w"] * k:g}" height="{s["h"] * k:g}"'
                       f' rx="{s.get("r", 0) * k:g}" {a}/>')
        else:
            out.append(f'<path d="{build.logo_path(s["d"], k)}" {a}/>')
    out.append("</g></g>")
    return "\n".join(out)


def sheet(paths, cols=0):
    rows, width, y = [], 0, 0
    for p in paths:
        with open(p) as f:
            spec = json.load(f)
        mode = spec.get("mode", "light")
        logos = list(logo_nodes(spec))
        bigs = [n for n in logos if n.get("size", 160) >= 96]
        small = [n for n in logos if n.get("size", 160) < 96]
        n_cols = cols or len(bigs)
        for big in [bigs[i:i + n_cols] for i in range(0, len(bigs), n_cols)]:
            y, w = row(rows, big, small, mode, y)
            width = max(width, w)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y}" viewBox="0 0 {width} {y}">\n'
            + "\n".join(rows) + "\n</svg>\n")


def row(rows, big, small, mode, y):
    """One row of big logos with their small sizes; returns the next y and the row's width."""
    h = max(n["size"] for n in big) + 72
    rows.append(f'<rect y="{y}" width="100%" height="{h}" fill="{hexof("surface", mode)}"/>')
    x = 32
    for b in big:
        key = b.get("name", "").split()[:2]
        label = b.get("label", key[1] if len(key) > 1 else "")
        rows.append(logo_svg(b, mode, x, y + 24))
        sx = x + b["size"] + 24
        for s in [n for n in small if n.get("name", "").split()[:2] == key]:
            rows.append(logo_svg(s, mode, sx, y + 24 + b["size"] - s["size"]))
            sx += s["size"] + 16
        rows.append(f'<text x="{x}" y="{y + h - 18}" font-family="sans-serif" font-size="18" font-weight="600"'
                    f' fill="{hexof("onSurface", mode)}">{label}</text>')
        x = sx + 40
    return y + h, x


if __name__ == "__main__":
    args, cols = sys.argv[1:], 0
    if args[:1] == ["--cols"]:
        cols, args = int(args[1]), args[2:]
    sys.stdout.write(sheet([os.path.join(HERE, p) if not os.path.isabs(p) and not os.path.exists(p) else p
                            for p in args], cols))
