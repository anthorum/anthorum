#!/usr/bin/env python3
"""Chaos monkey and cold start on the Windows desktop app (test/personas/team/chaos_monkey.yaml and
performance.yaml, the same roles as on the phone). A test copy of the app (tool/app_audit/desktop.py:
own lock, keychain prefix, app folder and a fresh copy of the made-up seed vault) gets three timed
cold starts, then --events random inputs: clicks, right-clicks, double-clicks and keys (letters,
Enter, Tab, Escape, arrows, Backspace, Ctrl+Z). A crash is the copy's process ending; it is started
again and the run goes on.

  uv run --no-project --with pywinauto --with pillow python tool/persona_audit/desktop_monkey.py \
      <Anthorum.exe> <out-dir> [--events 1500] [--seed 1000]

Writes <out-dir>/r1-monkey.json and r1-perf.json (read by triage.py) and monkey/monkey.md.
Inputs go only to the test copy's window: every one first checks it is in front.
"""
import json, random, shutil, statistics, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tool/app_audit"))
import desktop  # noqa: E402
from extensions import app_extensions  # noqa: E402

exe, out = sys.argv[1], Path(sys.argv[2]).resolve()
opt = lambda n, d: sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d  # noqa: E731
events, seed = int(opt("--events", "1500")), int(opt("--seed", "1000"))
work = out / "monkey"
EXTENSIONS = app_extensions()
KEYS = ["a", "b", "x", " ", "{ENTER}", "{TAB}", "{ESC}", "{BACKSPACE}", "{UP}", "{DOWN}", "{LEFT}",
        "{RIGHT}", "^z", "ä", "Ж"]

shutil.rmtree(work, ignore_errors=True)
(work / "home").mkdir(parents=True)
shutil.copytree(ROOT / "test/personas/seed", work / "vault")
(work / "vault/_system/settings").mkdir(parents=True, exist_ok=True)
(work / "vault/_system/settings/extensions.json").write_text(
    json.dumps({"enabled": {e: True for e in EXTENSIONS}, "inferred": 1}), encoding="utf-8")
copy = desktop.TestCopy(exe, str(work / "home"), str(work / "vault"), size=(1280, 800), instance="monkey")


def ready():
    """Seconds from start until the vault is open ("Opening your notes..." gone and something pressable)."""
    t = time.time()
    copy.launch()
    while time.time() - t < 60:
        try:
            labels = copy.labels()
        except SystemExit:
            labels = []
        said = " ".join(l for l, *_ in labels)
        if labels and "Opening your notes" not in said and any(c for *_, c, _ in labels):
            return time.time() - t
        time.sleep(0.2)
    return None


# performance: three cold starts
starts = []
for _ in range(3):
    s = ready()
    if s is not None:
        starts.append(round(s * 1000))
    copy.stop()
    time.sleep(2)
median = statistics.median(starts) if starts else None
(out / "r1-perf.json").write_text(json.dumps({
    "ms": starts, "median_ms": median,
    "summary": f"desktop cold start median {median} ms" + (" (P-COLD)" if median and median > 2500 else "")
    if median else "desktop cold start: vault never opened in 60 s"}), encoding="utf-8")

# chaos monkey
rng = random.Random(seed)
crashes, refused, done = [], 0, 0
ready()
w, h = copy.size
for i in range(events):
    try:
        kind = rng.random()
        x, y = rng.randrange(10, w - 10), rng.randrange(40, h - 10)
        if kind < 0.55:
            copy.tap(x, y)
        elif kind < 0.65:
            copy.right_click(x, y)
        elif kind < 0.70:
            copy.double_click(x, y)
        else:
            copy.key(rng.choice(KEYS))
        done += 1
        time.sleep(0.15)
        if copy.front() == "native-dialog" or (copy.front() != desktop.PKG and copy.window()):
            copy.back()  # a file picker, or a link opened the browser: back to the test copy
    except SystemExit:  # not in front or no window: counted, then checked for a crash below
        refused += 1
        copy.back()
    lines = copy.crash_lines()
    if lines:
        crashes.append({"event": i, "log": lines})
        ready()
alive = not copy.crash_lines() and bool(copy.window())
copy.stop()
(out / "r1-monkey.json").write_text(json.dumps({
    "seed": seed, "events": done, "refused": refused, "crashes": crashes, "alive": alive,
    "summary": f"desktop seed {seed}: {done} inputs, {len(crashes)} crashes, app {'alive' if alive else 'gone'}"}),
    encoding="utf-8")
(work / "monkey.md").write_text(
    f"# Desktop chaos monkey and cold start\n\nCold starts (ms): {starts}, median {median}.\n\n"
    f"Seed {seed}: {done} inputs sent, {refused} skipped (test copy not in front), {len(crashes)} crashes, "
    f"app {'alive' if alive else 'gone'} at the end.\n" +
    "".join(f"- event {c['event']}: {c['log'][0]}\n" for c in crashes), encoding="utf-8")
print(f"monkey: {done} inputs, {len(crashes)} crashes; cold start median {median} ms")
