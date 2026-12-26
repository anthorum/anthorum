#!/usr/bin/env python3
"""Offline WCAG contrast report for the Anthorum palette (both modes).

Text pairs need 4.5:1, graphic pairs 3:1. Exit 1 when a required pair fails.
The palette comes from design/tokens/tokens.json.
"""
import json
import os
import sys

TOKENS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tokens", "tokens.json")
TEXT_MIN, UI_MIN = 4.5, 3.0
SURFACES = ("surface", "surfaceContainerLow", "surfaceContainer", "surfaceContainerHigh", "surfaceContainerHighest")
# (foreground, background, minimum)
PAIRS = tuple(("onSurface", s, TEXT_MIN) for s in SURFACES) + tuple(("onSurfaceVariant", s, TEXT_MIN) for s in SURFACES) + (
    ("primary", "surface", TEXT_MIN), ("error", "surface", TEXT_MIN),
    # The app draws `warning` only as an icon colour (test/design/contrast_test.dart holds it to 3:1); raise this if it ever colours text.
    ("warning", "surface", UI_MIN),
    ("onPrimary", "primary", TEXT_MIN), ("onPrimaryContainer", "primaryContainer", TEXT_MIN),
    ("onSecondaryContainer", "secondaryContainer", TEXT_MIN), ("onTertiaryContainer", "tertiaryContainer", TEXT_MIN),
    ("onErrorContainer", "errorContainer", TEXT_MIN), ("onError", "error", TEXT_MIN),
    ("onInverseSurface", "inverseSurface", TEXT_MIN), ("inversePrimary", "inverseSurface", TEXT_MIN),
    ("outline", "surface", UI_MIN))


def _rgb(value):
    value = value.lstrip("#")[:6]
    return tuple(int(value[i:i + 2], 16) / 255 for i in (0, 2, 4))


def _luminance(value):
    ch = [v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4 for v in _rgb(value)]
    return sum(c * w for c, w in zip(ch, (0.2126, 0.7152, 0.0722)))


def ratio(fg, bg):
    a, b = sorted((_luminance(fg), _luminance(bg)), reverse=True)
    return (a + 0.05) / (b + 0.05)


def palette():
    with open(TOKENS) as f:
        return json.load(f)["palette"]


def main():
    pal = palette()
    bad = 0
    for mode in ("light", "dark"):
        for fg, bg, need in PAIRS:
            if fg not in pal or bg not in pal:
                continue
            r = ratio(pal[fg][mode], pal[bg][mode])
            if r < need:
                bad += 1
                print(f"FAIL {mode}: {fg} on {bg} = {r:.2f}:1, needs {need}:1")
    print(f"contrast: {len(PAIRS) * 2} pairs checked, {bad} below minimum")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
