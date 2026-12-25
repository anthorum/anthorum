"""Render every shipped app icon from the "App icon" node of specs/alternatives/app_icon_light.json.

  uv run --no-project --with pillow python design/figcraft/app_icon.py

The node is drawn with the same geometry as FigCraft (logo_preview.logo_svg), rasterised at 1024 px
(rsvg-convert if installed, else Chromium through Node's playwright) and resized with Pillow into:
  docs/brand/                anthorum-app-icon.png (rounded), -square.png (full bleed, opaque: iOS and legacy
                             Android mask it themselves), -macos.png (824 px tile on a 1024 canvas, Apple's
                             margin), anthorum-symbol-foreground.png (glyph only at FG_SCALE, inside the
                             adaptive Android safe zone)
  ios/, macos/, android/ (mipmaps, foregrounds, themed monochrome), windows/runner/resources/app_icon.ico,
  browser/ (add-on icons 16, 32, 128, with the macOS margin),
  site/static/ (favicon 64, apple-touch-icon 180 opaque, images/icon.png 256)
  macos/Runner/Assets.xcassets/MenuBarIcon.imageset/ (glyph only, black on transparent, cropped to its
                             outline: macOS draws it as a template image, white or black like the other
                             menu bar icons)
  android/.../drawable-*/ic_stat_anthorum.png (same mark in white + alpha, 24 dp: the status bar and
                             notification small icon, which Android draws from the alpha channel only)
The Android adaptive background colour is the tile's colour (values/colors.xml ic_launcher_background).
"""
import copy, io, json, os, re, shutil, subprocess, sys, tempfile
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
import logo_preview as lp  # noqa: E402

SPEC = os.path.join(HERE, "specs", "alternatives", "app_icon_light.json")
FULL = 1024
FG_SCALE = .68  # adaptive foreground: the launcher shows only the middle 66 of 108 dp, so the glyph shrinks to fit


def icon_node():
    with open(SPEC) as f:
        spec = json.load(f)
    return next(n for n in lp.logo_nodes(spec) if n.get("name") == "App icon")


def svg(node, canvas=FULL, tile=FULL, corner=None, bg=True, mono=False):
    n = copy.deepcopy(node)
    n["size"] = tile
    if corner is not None:
        n["corner"] = corner
    if not bg:
        n["bg"] = "none"
    body = lp.logo_svg(n, "light", (canvas - tile) / 2, (canvas - tile) / 2)
    if mono:
        colour = "#000000" if mono == "black" else "#FFFFFF"
        body = re.sub(r'(fill|stroke)="#[0-9A-Fa-f]{6}"', rf'\1="{colour}"', body)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{canvas}" height="{canvas}" '
            f'viewBox="0 0 {canvas} {canvas}">{body}</svg>')


NODE_JS = """const { chromium } = require('playwright');
(async () => { const [inp, out, size] = process.argv.slice(2); const b = await chromium.launch();
 const p = await b.newPage({viewport: {width: +size, height: +size}});
 await p.setContent('<html><body style="margin:0;background:transparent">' + require('fs').readFileSync(inp, 'utf8') + '</body></html>');
 await p.screenshot({path: out, omitBackground: true}); await b.close(); })();"""


def raster(svg_text, size=FULL):
    with tempfile.TemporaryDirectory() as tmp:
        src, out = os.path.join(tmp, "in.svg"), os.path.join(tmp, "out.png")
        with open(src, "w") as f:
            f.write(svg_text)
        if shutil.which("rsvg-convert"):
            subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), "-o", out, src], check=True)
        else:
            js = os.path.join(tmp, "shot.js")
            with open(js, "w") as f:
                f.write(NODE_JS)
            root = subprocess.run(["npm", "root", "-g"], capture_output=True, text=True).stdout.strip()
            subprocess.run(["node", js, src, out, str(size)], check=True, env={**os.environ, "NODE_PATH": root})
        return Image.open(out).convert("RGBA")


def save(img, rel, size=None, opaque=False):
    path = os.path.join(ROOT, rel)
    im = img.resize((size, size), Image.LANCZOS) if size and size != img.width else img
    if opaque:
        im = im.convert("RGB")
    im.save(path, optimize=True)
    return rel


MENU_BAR_PT = 18  # Apple's menu bar template height; the glyph sits square inside it


def mark(node, colour, glyph_part):
    """Glyph only in one colour + alpha, trimmed and centred on a square canvas it fills to glyph_part."""
    glyph = raster(svg(node, bg=False, mono=colour))
    glyph = glyph.crop(glyph.getchannel("A").getbbox())
    side = round(max(glyph.size) / glyph_part)
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    canvas.paste(glyph, ((side - glyph.width) // 2, (side - glyph.height) // 2))
    return canvas


def status_bar_icon(node):
    """Android status bar / notification small icon: white + alpha, 24 dp with Material's 2 dp margin."""
    canvas = mark(node, True, 20 / 24)
    res = "android/app/src/main/res"
    out = []
    for dpi, k in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
        out.append(save(canvas, f"{res}/drawable-{dpi}/ic_stat_anthorum.png", round(24 * k)))
    return out


def menu_bar_icon(node):
    """The macOS status item: glyph only, black + alpha (a template image)."""
    canvas = mark(node, "black", 16 / MENU_BAR_PT)  # 16 pt glyph + 1 pt air each side, like SF Symbols
    out = []
    folder = "macos/Runner/Assets.xcassets/MenuBarIcon.imageset"
    os.makedirs(os.path.join(ROOT, folder), exist_ok=True)
    for scale in (1, 2):
        out.append(save(canvas, f"{folder}/menu_bar_icon@{scale}x.png", MENU_BAR_PT * scale))
    return out


def main():
    node = icon_node()
    tile_hex = lp.hexof(node.get("bg", "primary"), "light")
    square = raster(svg(node, corner=0))
    rounded = raster(svg(node))
    macos = raster(svg(node, tile=824))
    fg_tile = round(FULL * FG_SCALE)
    fg = raster(svg(node, tile=fg_tile, bg=False))
    mono = raster(svg(node, tile=fg_tile, bg=False, mono=True))
    out = [save(rounded, "docs/brand/anthorum-app-icon.png"), save(square, "docs/brand/anthorum-app-icon-square.png", opaque=True),
           save(macos, "docs/brand/anthorum-app-icon-macos.png"), save(fg, "docs/brand/anthorum-symbol-foreground.png")]
    ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    with open(os.path.join(ROOT, ios, "Contents.json")) as f:
        for im in json.load(f)["images"]:
            px = round(float(im["size"].split("x")[0]) * int(im["scale"][0]))
            out.append(save(square, f"{ios}/{im['filename']}", px, opaque=True))
    mac = "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    for px in (16, 32, 64, 128, 256, 512, 1024):
        out.append(save(macos, f"{mac}/app_icon_{px}.png", px))
    res = "android/app/src/main/res"
    for dpi, k in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
        out.append(save(square, f"{res}/mipmap-{dpi}/ic_launcher.png", round(48 * k), opaque=True))
        out.append(save(fg, f"{res}/drawable-{dpi}/ic_launcher_foreground.png", round(108 * k)))
    out.append(save(mono, f"{res}/drawable/ic_launcher_monochrome.png", 432))
    colors = os.path.join(ROOT, res, "values", "colors.xml")
    with open(colors) as f:
        xml = f.read()
    with open(colors, "w") as f:
        f.write(re.sub(r'(<color name="ic_launcher_background">)#[0-9A-Fa-f]{6}', rf"\g<1>{tile_hex}", xml))
    for rel, px in (("site/static/favicon.png", 64), ("site/static/apple-touch-icon.png", 180),
                    ("site/static/images/icon.png", 256)):
        out.append(save(rounded if px != 180 else square, rel, px, opaque=px == 180))
    for px in (16, 32, 128):
        out.append(save(macos, f"browser/icon{px}.png", px))
    ico = os.path.join(ROOT, "windows/runner/resources/app_icon.ico")
    rounded.save(ico, sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
    out += menu_bar_icon(node) + status_bar_icon(node)
    print("\n".join(out + ["windows/runner/resources/app_icon.ico", f"{res}/values/colors.xml ({tile_hex})"]))


if __name__ == "__main__":
    main()
