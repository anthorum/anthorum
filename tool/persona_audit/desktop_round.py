#!/usr/bin/env python3
"""The test fleet on the Windows desktop app (owner, 2026-12-17: "perform new tests on PC as
desktop app with current and new fleet roles"). One round:

  1. the explorer presses every button of a TEST COPY of the desktop app (own lock, keychain
     prefix, app folder and made-up seed vault, every extension on; tool/app_audit/desktop.py);
  2. the two-device sync tester pairs two more test copies and times a note's trip (sync_pair.py);
     the chaos monkey clicks and types at random and the performance role times three cold starts
     (desktop_monkey.py);
  3. Qwen 4 (local_review.py) reviews every state the explorer reached with the accessibility and
     design-system lenses and as every lens role (team/*.yaml run: lens,
     every check that applies on the desktop: `only: phone` checks are left out), a few roles per request;
  4. the product owner (triage.py) writes triage.md.

  uv run --no-project --with pywinauto --with pillow --with pyyaml python \
      tool/persona_audit/desktop_round.py <Anthorum.exe> <out-dir> [--explore-minutes 30] \
      [--skip explore,sync,monkey,review] [--fresh] [--size 1280x800] [--redo-review]

<Anthorum.exe>: the installed app's exe (run directly, not through the launcher, so the copy never
self-updates) or a local `flutter build windows` one. The real app can stay open and syncing: the
copy never clicks it, but the mouse and keyboard are busy while the explorer and the sync tester
run. Coverage carries over between rounds in <out-dir>/explore unless --fresh.
"""
import ctypes, json, os, shutil, subprocess, sys
from pathlib import Path

import yaml

import role_files
from extensions import app_extensions

ROOT = Path(__file__).resolve().parents[2]
exe, out = sys.argv[1], Path(sys.argv[2]).resolve()
opt = lambda n, d: sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d  # noqa: E731
minutes = opt("--explore-minutes", "30")
skip = set(opt("--skip", "").split(","))
EXTENSIONS = app_extensions()
py = [sys.executable]
ex = out / "explore"


def run(cmd, **kw):
    print("+", " ".join(map(str, cmd)), flush=True)
    return subprocess.run(cmd, cwd=ROOT, **kw)


if not Path(exe).is_file():
    sys.exit(f"no app at {exe}")
if "--fresh" in sys.argv:
    shutil.rmtree(ex, ignore_errors=True)
ex.mkdir(parents=True, exist_ok=True)

# 1. explorer on a fresh copy of the seed vault (it edits and deletes whatever it finds)
if "explore" not in skip:
    home, vault = ex / "home", ex / "vault"
    shutil.rmtree(home, ignore_errors=True)
    shutil.rmtree(vault, ignore_errors=True)
    home.mkdir()
    shutil.copytree(ROOT / "test/personas/seed", vault)
    (vault / ".test-copy").touch()  # explorer.py empties only a folder with this mark
    (vault / "_system/settings").mkdir(parents=True, exist_ok=True)
    (vault / "_system/settings/extensions.json").write_text(
        json.dumps({"enabled": {e: True for e in EXTENSIONS}, "inferred": 1}), encoding="utf-8")
    run(py + [str(ROOT / "tool/persona_audit/explorer.py"), "desktop", str(ex), "--exe", exe,
              "--home", str(home), "--vault", str(vault), "--minutes", minutes,
              "--size", opt("--size", "1280x800")])

# 2. two-device sync tester
if "sync" not in skip:
    run(py + [str(ROOT / "tool/persona_audit/sync_pair.py"), exe, str(out)])

# chaos monkey and cold start, the same roles as on the phone
if "monkey" not in skip:
    run(py + [str(ROOT / "tool/persona_audit/desktop_monkey.py"), exe, str(out)])

# 3. Qwen 4 reviews the explorer's states
if "review" not in skip:
    if "--redo-review" in sys.argv:  # review the same screens again (a better prompt), not only new ones
        for old in list(ex.glob(".partial-*.jsonl")) + [f for f in ex.glob("findings-*.json")
                                                        if f.name != "findings-team-sync_tester.json"]:
            old.unlink()
    (ex / "hierarchy").mkdir(exist_ok=True)
    names = sorted(s.stem for s in (ex / "states").glob("*.json") if (ex / "states" / f"{s.stem}.png").is_file())
    for n in names:
        shutil.copyfile(ex / "states" / f"{n}.json", ex / "hierarchy" / f"{n}.json")
    (ex / "audit_set.txt").write_text("".join(f"states/{n}.png\n" for n in names), encoding="utf-8")
    try:  # the screenshots are in physical pixels: dp = pixels / Windows scale
        scale = ctypes.windll.user32.GetDpiForSystem() / 96
    except (AttributeError, OSError):
        scale = 1.0
    w, h = (int(v) for v in opt("--size", "1280x800").split("x"))
    env = dict(os.environ, DP_SCALE=f"{scale:g}", ANTHORUM_REVIEW_PLATFORM="desktop", ANTHORUM_REVIEW_DEVICE=(
        f"the Anthorum desktop app on Windows, a {w / scale:.0f}x{h / scale:.0f} dp window used with mouse "
        "and keyboard (the title bar, its System menu and window buttons belong to Windows, not the app; "
        "the window title names the test copy)"))
    roles = [yaml.safe_load(f.read_text(encoding="utf-8")) for f in role_files.files()]
    lens_roles = [f"team/{r['id']}" for r in roles if r["run"] == "lens" and "desktop" in r["runs_on"]]
    # a few roles per request: one request per screen for all 12 makes replies long enough to be cut off
    batches = ["+".join(lens_roles[i:i + 4]) for i in range(0, len(lens_roles), 4)]
    for lens in ["accessibility", "design-system"] + batches:
        run(py + [str(ROOT / "tool/persona_audit/local_review.py"), str(ex), lens, "--keep"], env=env)

# feature-map flows: which expected labels (test/features) the explorer saw on real screens
if (ex / "states").is_dir():
    run(py + [str(ROOT / "tool/persona_audit/flows.py"), str(ex)])

# 4. product owner
run(py + [str(ROOT / "tool/persona_audit/triage.py"), str(out)])
print(f"desktop round: {out / 'triage.md'}; explorer {ex / 'explore.md'}; sync {out / 'sync/sync.md'}")
